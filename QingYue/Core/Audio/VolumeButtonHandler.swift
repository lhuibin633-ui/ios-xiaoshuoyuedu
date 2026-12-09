import AVFoundation
import MediaPlayer
import UIKit

/// 监听 iPhone 实体音量键实现上下翻页（音量+ 上一页，音量- 下一页）
/// 仅在阅读器处于前台、用户开启该选项且未在听书时激活。
@MainActor
public final class VolumeButtonHandler {
    public var onVolumeUp: (() -> Void)?
    public var onVolumeDown: (() -> Void)?

    private var isObserving = false
    private var observation: NSKeyValueObservation?
    private var hiddenVolumeView: MPVolumeView?
    private var anchorVolume: Float = 0.5
    private var suppressUntil: CFTimeInterval = 0

    public init() {}

    public func setActive(_ active: Bool) {
        if active {
            start()
        } else {
            stop()
        }
    }

    public func start() {
        guard !isObserving else { return }
        isObserving = true

        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.ambient, options: .mixWithOthers)
        try? session.setActive(true)

        installHiddenVolumeView()

        let current = session.outputVolume
        if current <= 0.02 {
            anchorVolume = 0.0625
            applySliderVolume(anchorVolume)
        } else if current >= 0.98 {
            anchorVolume = 0.9375
            applySliderVolume(anchorVolume)
        } else {
            anchorVolume = current
        }

        observation = session.observe(\.outputVolume, options: [.new]) { [weak self] _, change in
            guard let newValue = change.newValue else { return }
            Task { @MainActor [weak self] in
                self?.handleVolumeChange(newValue)
            }
        }
    }

    public func stop() {
        guard isObserving else { return }
        isObserving = false
        observation?.invalidate()
        observation = nil
        hiddenVolumeView?.removeFromSuperview()
        hiddenVolumeView = nil
    }

    private func handleVolumeChange(_ newVolume: Float) {
        guard isObserving else { return }
        let now = CACurrentMediaTime()
        if now < suppressUntil { return }

        let delta = newVolume - anchorVolume
        guard abs(delta) >= 0.005 else { return }

        if delta > 0 {
            onVolumeUp?()
        } else {
            onVolumeDown?()
        }
        applySliderVolume(anchorVolume)
    }

    private func installHiddenVolumeView() {
        guard hiddenVolumeView == nil else { return }
        guard let windowScene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive }),
              let window = windowScene.windows.first(where: { $0.isKeyWindow }) ?? windowScene.windows.first else {
            return
        }
        let volumeView = MPVolumeView(frame: CGRect(x: -1000, y: -1000, width: 1, height: 1))
        volumeView.alpha = 0.01
        volumeView.isUserInteractionEnabled = false
        window.addSubview(volumeView)
        hiddenVolumeView = volumeView
    }

    private func applySliderVolume(_ value: Float) {
        suppressUntil = CACurrentMediaTime() + 0.18
        guard let slider = hiddenVolumeView?.subviews.compactMap({ $0 as? UISlider }).first else {
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) {
            slider.value = value
        }
    }
}
