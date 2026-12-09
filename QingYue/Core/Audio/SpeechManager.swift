import AVFoundation
import Combine
import MediaPlayer
import UIKit

/// 原生后台锁屏听书引擎（AVSpeechSynthesizer + AVAudioSession(.playback) + MPNowPlayingInfoCenter）
/// - 按转换后的简体文本逐段朗读并回调高亮段落索引
/// - 支持锁屏与控制中心的播放、暂停、上一章、下一章控制
/// - 章节读完时申请短暂后台任务窗口，确保锁屏状态也能顺利衔接下一章
@MainActor
public final class SpeechManager: NSObject, ObservableObject {
    public static let shared = SpeechManager()

    @Published public private(set) var isPlaying: Bool = false
    @Published public private(set) var isPaused: Bool = false
    @Published public private(set) var currentParagraphIndex: Int = -1
    @Published public private(set) var currentChapterURL: String = ""

    public var isActive: Bool { isPlaying || isPaused }

    public var onParagraphChanged: ((String, Int) -> Void)?
    public var onChapterFinished: (() async -> Void)?
    public var onNextChapterCommand: (() async -> Void)?
    public var onPrevChapterCommand: (() async -> Void)?

    private let synthesizer = AVSpeechSynthesizer()
    private var paragraphs: [String] = []
    private var bookTitle: String = ""
    private var chapterTitle: String = ""
    private var userRate: Double = 1.15
    private var preferredVoiceID: String = ""
    private var activeUtteranceID: ObjectIdentifier?
    private var remoteCommandsConfigured = false
    private var interruptionObserver: NSObjectProtocol?
    private var routeChangeObserver: NSObjectProtocol?

    private override init() {
        super.init()
        synthesizer.delegate = self
        setupNotifications()
    }

    /// 列出设备上可用的中文语音（普通话优先，Enhanced/Premium 高品质靠前）
    public static func availableChineseVoices() -> [AVSpeechSynthesisVoice] {
        let voices = AVSpeechSynthesisVoice.speechVoices().filter {
            $0.language.lowercased().hasPrefix("zh")
        }
        return voices.sorted { lhs, rhs in
            let lCN = lhs.language.lowercased().hasPrefix("zh-cn") ? 1 : 0
            let rCN = rhs.language.lowercased().hasPrefix("zh-cn") ? 1 : 0
            if lCN != rCN { return lCN > rCN }
            if lhs.quality.rawValue != rhs.quality.rawValue {
                return lhs.quality.rawValue > rhs.quality.rawValue
            }
            return lhs.name < rhs.name
        }
    }

    /// 将用户可读倍速（0.70x ~ 2.00x）映射到自然舒适的 iOS AVSpeechUtterance 语速区间
    public static func mapToAVSpeechRate(_ userRate: Double) -> Float {
        let clamped = max(0.7, min(2.0, userRate))
        let mapped: Float
        if clamped <= 1.0 {
            let t = Float((clamped - 0.7) / 0.3)
            mapped = 0.38 + t * (AVSpeechUtteranceDefaultSpeechRate - 0.38)
        } else {
            let t = Float((clamped - 1.0) / 1.0)
            mapped = AVSpeechUtteranceDefaultSpeechRate + t * (0.68 - AVSpeechUtteranceDefaultSpeechRate)
        }
        return max(AVSpeechUtteranceMinimumSpeechRate, min(AVSpeechUtteranceMaximumSpeechRate, mapped))
    }

    public func start(
        chapterURL: String,
        bookTitle: String,
        chapterTitle: String,
        paragraphs: [String],
        startIndex: Int = 0,
        rate: Double,
        voiceIdentifier: String = ""
    ) {
        let cleaned = paragraphs.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard cleaned.contains(where: { !$0.isEmpty }) else {
            stop()
            return
        }

        configureAudioSession()
        configureRemoteCommandsIfNeeded()

        activeUtteranceID = nil
        synthesizer.stopSpeaking(at: .immediate)

        self.currentChapterURL = chapterURL
        self.bookTitle = bookTitle
        self.chapterTitle = chapterTitle
        self.paragraphs = cleaned
        self.userRate = rate
        self.preferredVoiceID = voiceIdentifier
        self.currentParagraphIndex = nextNonEmptyIndex(from: max(0, startIndex)) ?? 0
        self.isPlaying = true
        self.isPaused = false

        speakCurrentParagraph()
    }

    public func pause() {
        guard isPlaying else { return }
        isPlaying = false
        isPaused = true
        synthesizer.pauseSpeaking(at: .word)
        updateNowPlayingInfo()
    }

    public func resume() {
        guard isPaused else { return }
        configureAudioSession()
        isPaused = false
        isPlaying = true
        if !synthesizer.continueSpeaking() {
            speakCurrentParagraph()
        }
        updateNowPlayingInfo()
    }

    public func togglePlayPause() {
        if isPlaying {
            pause()
        } else if isPaused {
            resume()
        }
    }

    public func setRate(_ rate: Double) {
        userRate = max(0.7, min(2.0, rate))
        if isPlaying {
            activeUtteranceID = nil
            synthesizer.stopSpeaking(at: .immediate)
            speakCurrentParagraph()
        } else if isPaused {
            updateNowPlayingInfo()
        }
    }

    public func setVoice(identifier: String) {
        preferredVoiceID = identifier
        if isPlaying {
            activeUtteranceID = nil
            synthesizer.stopSpeaking(at: .immediate)
            speakCurrentParagraph()
        }
    }

    public func stop(deactivateSession: Bool = true) {
        activeUtteranceID = nil
        synthesizer.stopSpeaking(at: .immediate)
        isPlaying = false
        isPaused = false
        let oldURL = currentChapterURL
        currentParagraphIndex = -1
        currentChapterURL = ""
        paragraphs = []
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        MPNowPlayingInfoCenter.default().playbackState = .stopped
        if !oldURL.isEmpty {
            onParagraphChanged?(oldURL, -1)
        }
        if deactivateSession {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    private func nextNonEmptyIndex(from start: Int) -> Int? {
        guard start < paragraphs.count else { return nil }
        for idx in start..<paragraphs.count {
            if !paragraphs[idx].isEmpty {
                return idx
            }
        }
        return nil
    }

    private func resolveVoice() -> AVSpeechSynthesisVoice? {
        if !preferredVoiceID.isEmpty, let exact = AVSpeechSynthesisVoice(identifier: preferredVoiceID) {
            return exact
        }
        let voices = Self.availableChineseVoices()
        if let preferred = voices.first(where: {
            $0.language.lowercased().hasPrefix("zh-cn") && $0.quality != .default
        }) {
            return preferred
        }
        if let tingting = voices.first(where: {
            $0.language.lowercased().hasPrefix("zh-cn") && $0.name.localizedCaseInsensitiveContains("ting")
        }) {
            return tingting
        }
        return voices.first ?? AVSpeechSynthesisVoice(language: "zh-CN")
    }

    private func speakCurrentParagraph() {
        guard isPlaying else { return }
        guard let nextIdx = nextNonEmptyIndex(from: currentParagraphIndex) else {
            triggerChapterFinished()
            return
        }

        currentParagraphIndex = nextIdx
        let text = paragraphs[nextIdx]
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = resolveVoice()
        utterance.rate = Self.mapToAVSpeechRate(userRate)
        utterance.pitchMultiplier = 1.0
        utterance.postUtteranceDelay = 0.16
        activeUtteranceID = ObjectIdentifier(utterance)

        onParagraphChanged?(currentChapterURL, nextIdx)
        updateNowPlayingInfo()
        synthesizer.speak(utterance)
    }

    private func handleUtteranceFinished(utteranceID: ObjectIdentifier) {
        guard utteranceID == activeUtteranceID, isPlaying else { return }
        activeUtteranceID = nil
        currentParagraphIndex += 1
        speakCurrentParagraph()
    }

    private func triggerChapterFinished() {
        isPlaying = false
        isPaused = false
        updateNowPlayingInfo()

        guard let callback = onChapterFinished else {
            stop()
            return
        }

        var bgTaskID = UIBackgroundTaskIdentifier.invalid
        bgTaskID = UIApplication.shared.beginBackgroundTask(withName: "QingYueNextChapterTTS") {
            if bgTaskID != .invalid {
                UIApplication.shared.endBackgroundTask(bgTaskID)
                bgTaskID = .invalid
            }
        }

        Task { @MainActor in
            defer {
                if bgTaskID != .invalid {
                    UIApplication.shared.endBackgroundTask(bgTaskID)
                    bgTaskID = .invalid
                }
            }
            await callback()
        }
    }

    private func configureAudioSession() {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .spokenAudio, options: [.allowBluetoothA2DP, .allowAirPlay])
            try session.setActive(true)
        } catch {
            // 模拟器或音频资源临时不可用时静默降级
        }
    }

    private func updateNowPlayingInfo() {
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: chapterTitle.isEmpty ? "清阅听书" : chapterTitle,
            MPMediaItemPropertyAlbumTitle: bookTitle.isEmpty ? "清阅" : bookTitle,
            MPMediaItemPropertyArtist: "清阅语音朗读",
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? userRate : 0.0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: userRate,
            MPMediaItemPropertyPlaybackDuration: Double(max(1, paragraphs.count)),
            MPNowPlayingInfoPropertyElapsedPlaybackTime: Double(max(0, currentParagraphIndex)),
        ]
        if let appIcon = UIImage(named: "AppIcon") {
            let artwork = MPMediaItemArtwork(boundsSize: appIcon.size) { _ in appIcon }
            info[MPMediaItemPropertyArtwork] = artwork
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        MPNowPlayingInfoCenter.default().playbackState = isPlaying ? .playing : (isPaused ? .paused : .stopped)
    }

    private func configureRemoteCommandsIfNeeded() {
        guard !remoteCommandsConfigured else { return }
        remoteCommandsConfigured = true
        UIApplication.shared.beginReceivingRemoteControlEvents()

        let center = MPRemoteCommandCenter.shared()
        center.playCommand.isEnabled = true
        center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.resume() }
            return .success
        }

        center.pauseCommand.isEnabled = true
        center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.pause() }
            return .success
        }

        center.togglePlayPauseCommand.isEnabled = true
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.togglePlayPause() }
            return .success
        }

        center.stopCommand.isEnabled = true
        center.stopCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.stop() }
            return .success
        }

        center.nextTrackCommand.isEnabled = true
        center.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in await self?.onNextChapterCommand?() }
            return .success
        }

        center.previousTrackCommand.isEnabled = true
        center.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in await self?.onPrevChapterCommand?() }
            return .success
        }
    }

    private func setupNotifications() {
        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let info = notification.userInfo,
                  let rawType = info[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: rawType) else { return }
            let rawOptions = info[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            let options = AVAudioSession.InterruptionOptions(rawValue: rawOptions)
            Task { @MainActor [weak self] in
                guard let self else { return }
                switch type {
                case .began:
                    if self.isPlaying { self.pause() }
                case .ended:
                    if options.contains(.shouldResume) && self.isPaused {
                        self.resume()
                    }
                @unknown default:
                    break
                }
            }
        }

        routeChangeObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let info = notification.userInfo,
                  let rawReason = info[AVAudioSessionRouteChangeReasonKey] as? UInt,
                  let reason = AVAudioSession.RouteChangeReason(rawValue: rawReason),
                  reason == .oldDeviceUnavailable else { return }
            Task { @MainActor [weak self] in
                if self?.isPlaying == true {
                    self?.pause()
                }
            }
        }
    }
}

extension SpeechManager: AVSpeechSynthesizerDelegate {
    nonisolated public func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let finishedID = ObjectIdentifier(utterance)
        Task { @MainActor [weak self] in
            self?.handleUtteranceFinished(utteranceID: finishedID)
        }
    }
}
