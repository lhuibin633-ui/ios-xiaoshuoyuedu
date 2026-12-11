import Combine
import SwiftUI
import UIKit

struct ReaderContainerView: View {
    @EnvironmentObject private var settingsStore: SettingsStore
    @EnvironmentObject private var cacheService: OfflineCacheService
    @EnvironmentObject private var speechManager: SpeechManager

    @StateObject private var viewModel: ReaderViewModel
    @StateObject private var batteryMonitor = BatteryMonitor()
    let systemIsDark: Bool
    let onExit: (NovelChapter?) -> Void
    let onOpenSourceURL: (String) -> Void

    init(
        payload: ReaderLaunchPayload,
        systemIsDark: Bool,
        onExit: @escaping (NovelChapter?) -> Void,
        onOpenSourceURL: @escaping (String) -> Void
    ) {
        _viewModel = StateObject(wrappedValue: ReaderViewModel(payload: payload))
        self.systemIsDark = systemIsDark
        self.onExit = onExit
        self.onOpenSourceURL = onOpenSourceURL
    }

    private var theme: ReaderTheme {
        settingsStore.settings.resolvedTheme(systemIsDark: systemIsDark)
    }

    var body: some View {
        ZStack {
            theme.backgroundColor
                .ignoresSafeArea()

            // 主阅读区域：顶端状态栏与正文严格分栏布局，杜绝任何内容重叠
            VStack(spacing: 0) {
                if settingsStore.settings.showStatusBar && !viewModel.isInitialLoading && viewModel.activeChapter != nil {
                    topStatusBar
                }

                Group {
                    if viewModel.isInitialLoading {
                        VStack(spacing: 14) {
                            ProgressView()
                                .tint(theme.accentColor)
                                .scaleEffect(1.1)
                            Text("正在解析正文并转为\(settingsStore.settings.convertMode.shortLabel)…")
                                .font(.subheadline)
                                .foregroundStyle(theme.mutedColor)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if let error = viewModel.errorMessage, viewModel.chapters.isEmpty {
                        VStack(spacing: 14) {
                            Image(systemName: "wifi.exclamationmark")
                                .font(.largeTitle)
                                .foregroundStyle(theme.mutedColor)
                            Text("章节加载失败")
                                .font(.headline)
                                .foregroundStyle(theme.titleColor)
                            Text(error)
                                .font(.footnote)
                                .foregroundStyle(theme.mutedColor)
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 32)
                            HStack(spacing: 12) {
                                Button("重试") {
                                    viewModel.retryInitialLoad()
                                }
                                .padding(.horizontal, 20)
                                .padding(.vertical, 9)
                                .background(theme.accentColor, in: Capsule())
                                .foregroundStyle(.white)

                                Button("返回") {
                                    let cur = viewModel.activeChapter
                                    UIApplication.shared.isIdleTimerDisabled = false
                                    viewModel.cleanupOnExit()
                                    onExit(cur)
                                }
                                .padding(.horizontal, 20)
                                .padding(.vertical, 9)
                                .background(theme.cardColor, in: Capsule())
                                .foregroundStyle(theme.titleColor)
                            }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if settingsStore.settings.pageMode == .paged, let active = viewModel.activeChapter {
                        PagedReaderView(
                            chapter: active,
                            settings: settingsStore.settings,
                            theme: theme,
                            isHUDOpen: viewModel.isHUDOpen,
                            commandToken: viewModel.pagedCommandToken,
                            requestedPageIndex: viewModel.pagedPageIndex,
                            animateCommand: viewModel.pagedAnimateNextCommand,
                            contentRevision: viewModel.contentRevision,
                            ttsHighlightBlockIndex: NovelExtractor.isSameURL(viewModel.ttsHighlightChapterURL, active.url)
                                ? viewModel.ttsHighlightBlockIndex : -1,
                            consumeTargetRatio: { viewModel.consumePagedTargetRatio() },
                            onPageStateChanged: { idx, count in
                                viewModel.updatePagedState(pageIndex: idx, pageCount: count)
                            },
                            onTapCenter: { viewModel.toggleHUD() },
                            onDismissHUD: { viewModel.dismissHUDAndPanels() },
                            onRequestNextChapter: { Task { await viewModel.goNextChapter() } },
                            onRequestPrevChapter: { Task { await viewModel.goPrevChapter(toLastPage: true) } },
                            onLongPressParagraph: { blockIdx, text in
                                viewModel.presentParagraphActions(chapterURL: active.url, blockIndex: blockIdx, text: text)
                            },
                            onBrightnessSlide: { delta in
                                viewModel.adjustBrightnessByDrag(delta: delta)
                            }
                        )
                        .ignoresSafeArea(edges: .bottom)
                    } else {
                        ScrollReaderView(
                            chapters: viewModel.chapters,
                            settings: settingsStore.settings,
                            theme: theme,
                            hasNextChapter: viewModel.hasNextChapterForLast,
                            nextLoadFailed: viewModel.nextChapterLoadFailed,
                            isLoadingPrev: viewModel.isLoadingPrev,
                            isLoadingNext: viewModel.isLoadingNext,
                            isAutoScrolling: viewModel.isAutoScrolling,
                            resetToken: viewModel.scrollResetToken,
                            pendingScrollRatio: viewModel.pendingScrollRatio,
                            contentRevision: viewModel.contentRevision,
                            ttsHighlightChapterURL: viewModel.ttsHighlightChapterURL,
                            ttsHighlightBlockIndex: viewModel.ttsHighlightBlockIndex,
                            onTapCanvas: { viewModel.toggleHUD() },
                            onUserBeginDrag: {
                                if viewModel.isHUDOpen {
                                    viewModel.dismissHUDAndPanels()
                                }
                            },
                            onScrollSpy: { url, ratio in
                                viewModel.handleScrollSpy(chapterURL: url, ratio: ratio)
                            },
                            onClearPendingRatio: { viewModel.clearPendingScrollRatio() },
                            onNeedAppendNext: { Task { await viewModel.appendNextChapterInScroll(userTriggeredRetry: false) } },
                            onRetryAppendNext: { Task { await viewModel.appendNextChapterInScroll(userTriggeredRetry: true) } },
                            onRequestLoadPrev: { Task { await viewModel.prependPrevChapterInScroll() } },
                            onOpenToc: {
                                viewModel.isHUDOpen = true
                                viewModel.openPanel(.toc)
                            },
                            onLongPressParagraph: { chapURL, blockIdx, text in
                                viewModel.presentParagraphActions(chapterURL: chapURL, blockIndex: blockIdx, text: text)
                            }
                        )
                        .ignoresSafeArea(edges: .bottom)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
            }

            // 自动滚屏 / 听书浮动胶囊控制条
            if (viewModel.isAutoScrolling || speechManager.isActive) && !viewModel.isHUDOpen {
                VStack {
                    Spacer()
                    floatingControlPill
                        .padding(.bottom, 28)
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            // 顶部与底部 HUD 栏
            ReaderHUDOverlay(
                viewModel: viewModel,
                theme: theme,
                onExit: {
                    let cur = viewModel.activeChapter
                    UIApplication.shared.isIdleTimerDisabled = false
                    viewModel.cleanupOnExit()
                    onExit(cur)
                },
                onOpenSource: {
                    guard let url = viewModel.activeChapter?.url else { return }
                    UIApplication.shared.isIdleTimerDisabled = false
                    viewModel.cleanupOnExit()
                    onOpenSourceURL(url)
                }
            )

            // 弹出抽屉与面板遮罩
            if viewModel.activePanel != nil {
                Color.black.opacity(0.38)
                    .ignoresSafeArea()
                    .onTapGesture {
                        viewModel.activePanel = nil
                    }
                    .transition(.opacity)
            }

            // 左侧目录抽屉
            if viewModel.activePanel == .toc {
                HStack(spacing: 0) {
                    TocDrawerView(viewModel: viewModel, theme: theme) {
                        viewModel.activePanel = nil
                    }
                    .frame(width: min(UIScreen.main.bounds.width * 0.85, 370))
                    Spacer(minLength: 0)
                }
                .transition(.move(edge: .leading))
            }

            // 底部面板 Sheet（外观 / 设置 / 听书滚屏 / 离线缓存）
            if let panel = viewModel.activePanel, panel != .toc {
                VStack {
                    Spacer()
                    bottomPanelContent(for: panel)
                        .frame(maxWidth: .infinity)
                        .background(
                            theme.surfaceColor
                                .clipShape(TopRoundedShape(radius: 22))
                                .ignoresSafeArea(edges: .bottom)
                                .shadow(color: .black.opacity(theme.isDark ? 0.55 : 0.18), radius: 22, y: -4)
                        )
                }
                .transition(.move(edge: .bottom))
            }

            // 左侧滑动亮度实时提示胶囊
            if let brightText = viewModel.brightnessOverlayText {
                HStack(spacing: 8) {
                    Image(systemName: "sun.max.fill")
                        .font(.subheadline)
                        .foregroundStyle(theme.accentColor)
                    Text(brightText)
                        .font(.subheadline.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.white)
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 10)
                .background(Color.black.opacity(0.82), in: Capsule())
                .allowsHitTesting(false)
                .transition(.opacity.combined(with: .scale(scale: 0.94)))
            }

            // 顶部轻提示 Toast
            if let toast = viewModel.toastMessage {
                VStack {
                    Text(toast)
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 9)
                        .background(Color.black.opacity(0.86), in: Capsule())
                        .padding(.top, 52)
                    Spacer()
                }
                .allowsHitTesting(false)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }

            // 深夜低亮度柔光护眼遮罩（覆盖灵动岛与底部安全区且完全透传手势）
            if settingsStore.settings.dimmerOpacity > 0.005 {
                Color.black
                    .opacity(settingsStore.settings.dimmerOpacity)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
            }
        }
        .animation(.spring(response: 0.28, dampingFraction: 0.88), value: viewModel.activePanel)
        .animation(.easeInOut(duration: 0.2), value: viewModel.toastMessage)
        .preferredColorScheme(theme.colorScheme)
        .statusBarHidden(!viewModel.isHUDOpen && viewModel.activePanel == nil)
        .task {
            updateIdleTimer()
            await viewModel.start()
            updateIdleTimer()
        }
        .onAppear {
            batteryMonitor.start()
            updateIdleTimer()
        }
        .onDisappear {
            batteryMonitor.stop()
            UIApplication.shared.isIdleTimerDisabled = false
        }
        .onChange(of: settingsStore.settings.keepScreenOn) { _ in
            updateIdleTimer()
        }
        .onChange(of: viewModel.isAutoScrolling) { _ in
            updateIdleTimer()
        }
        .onChange(of: speechManager.isActive) { _ in
            viewModel.updateVolumeKeyActivation()
        }
        .sheet(item: $viewModel.pendingVerification, onDismiss: {
            viewModel.handleVerificationSheetDismissed()
        }) { request in
            VerificationWebSheet(
                request: request,
                customFilters: settingsStore.settings.customFilters,
                onCompleted: { chapter in
                    viewModel.handleVerificationCompleted(chapter: chapter, for: request)
                },
                onCancel: {
                    viewModel.handleVerificationCancelled()
                }
            )
            .interactiveDismissDisabled(false)
        }
        .confirmationDialog(
            "选中段落操作",
            isPresented: Binding(
                get: { viewModel.selectedParagraph != nil },
                set: { if !$0 { viewModel.selectedParagraph = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("从本段开始听书") {
                viewModel.startTTSFromSelectedParagraph()
            }
            Button("复制本段文字") {
                viewModel.copySelectedParagraph()
            }
            Button("一键屏蔽此段（加入净化规则）", role: .destructive) {
                Task { await viewModel.blockSelectedParagraph() }
            }
            Button("取消", role: .cancel) {
                viewModel.selectedParagraph = nil
            }
        } message: {
            if let text = viewModel.selectedParagraph?.text {
                Text(text.count > 60 ? "\(text.prefix(60))…" : text)
            }
        }
    }

    private func updateIdleTimer() {
        UIApplication.shared.isIdleTimerDisabled = settingsStore.settings.keepScreenOn || viewModel.isAutoScrolling
    }

    /// 顶端极简状态栏：仅展示当前章节名与设备电量，独立占位不与小说正文重叠
    private var topStatusBar: some View {
        HStack(spacing: 10) {
            Text(viewModel.displayChapterTitle)
                .font(.system(size: 11.5, weight: .regular))
                .foregroundStyle(theme.mutedColor)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 8)
            HStack(spacing: 4) {
                Image(systemName: batteryMonitor.symbolName)
                    .font(.system(size: 12))
                Text(batteryMonitor.levelText)
                    .font(.system(size: 11.5))
                    .monospacedDigit()
            }
            .foregroundStyle(batteryMonitor.isLow ? Color.red.opacity(0.85) : theme.mutedColor)
        }
        .padding(.horizontal, CGFloat(settingsStore.settings.paddingX))
        .padding(.top, 4)
        .padding(.bottom, 6)
        .frame(maxWidth: .infinity)
        .background(theme.backgroundColor)
        .allowsHitTesting(false)
    }

    @ViewBuilder
    private func bottomPanelContent(for panel: ReaderPanel) -> some View {
        switch panel {
        case .theme:
            ThemeSheetView(theme: theme) {
                viewModel.activePanel = nil
            }
        case .settings:
            ReaderSettingsSheetView(viewModel: viewModel, theme: theme) {
                viewModel.activePanel = nil
            }
        case .autoTTS:
            AutoReadTTSSheetView(viewModel: viewModel, theme: theme) {
                viewModel.activePanel = nil
            }
        case .cache:
            OfflineDownloadSheetView(viewModel: viewModel, theme: theme) {
                viewModel.activePanel = nil
            }
        case .aiProofread:
            AIProofreadSheetView(viewModel: viewModel, theme: theme) {
                viewModel.activePanel = nil
            }
        case .toc:
            EmptyView()
        }
    }

    private var floatingControlPill: some View {
        HStack(spacing: 10) {
            if viewModel.isAutoScrolling {
                Text("自动滚屏")
                    .font(.caption.weight(.medium))
                pillMiniButton("慢") { viewModel.adjustAutoScrollSpeed(delta: -10) }
                Text("\(Int(settingsStore.settings.autoScrollSpeed))")
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .frame(minWidth: 26)
                pillMiniButton("快") { viewModel.adjustAutoScrollSpeed(delta: 10) }
                if let badge = viewModel.sleepTimerBadgeText {
                    Text(badge)
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(theme.accentColor)
                }
                pillMiniButton("暂停", accent: true) { viewModel.toggleAutoScroll() }
            } else if speechManager.isActive {
                Image(systemName: speechManager.isPlaying ? "speaker.wave.2.fill" : "speaker.slash.fill")
                    .font(.caption)
                    .foregroundStyle(theme.accentColor)
                Text(String(format: "%.2fx", settingsStore.settings.ttsRate))
                    .font(.caption.weight(.semibold).monospacedDigit())
                if let badge = viewModel.sleepTimerBadgeText {
                    Text(badge)
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(theme.accentColor)
                }
                pillMiniButton(speechManager.isPlaying ? "暂停" : "继续", accent: true) {
                    speechManager.togglePlayPause()
                }
                pillMiniButton("停止") {
                    viewModel.stopTTS()
                }
            }
        }
        .foregroundStyle(theme.titleColor)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(theme.surfaceColor.opacity(0.95), in: Capsule())
        .overlay(Capsule().stroke(theme.borderColor, lineWidth: 0.8))
        .shadow(color: .black.opacity(theme.isDark ? 0.5 : 0.16), radius: 14, y: 4)
    }

    private func pillMiniButton(_ title: String, accent: Bool = false, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .font(.caption.weight(.semibold))
            .foregroundStyle(accent ? theme.accentColor : theme.mutedColor)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(accent ? theme.accentSoftColor : theme.cardColor, in: Capsule())
    }
}

/// 实时监听 iPhone 电量与充电状态
@MainActor
private final class BatteryMonitor: ObservableObject {
    @Published private(set) var level: Float = -1
    @Published private(set) var state: UIDevice.BatteryState = .unknown

    private var levelObserver: NSObjectProtocol?
    private var stateObserver: NSObjectProtocol?

    func start() {
        UIDevice.current.isBatteryMonitoringEnabled = true
        refresh()
        levelObserver = NotificationCenter.default.addObserver(
            forName: UIDevice.batteryLevelDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        stateObserver = NotificationCenter.default.addObserver(
            forName: UIDevice.batteryStateDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    func stop() {
        if let levelObserver { NotificationCenter.default.removeObserver(levelObserver) }
        if let stateObserver { NotificationCenter.default.removeObserver(stateObserver) }
        levelObserver = nil
        stateObserver = nil
    }

    private func refresh() {
        level = UIDevice.current.batteryLevel
        state = UIDevice.current.batteryState
    }

    var percent: Int? {
        guard level >= 0 else { return nil }
        return max(0, min(100, Int((level * 100).rounded())))
    }

    var isCharging: Bool {
        state == .charging || state == .full
    }

    var isLow: Bool {
        guard let p = percent else { return false }
        return !isCharging && p <= 20
    }

    var levelText: String {
        if let p = percent {
            return "\(p)%"
        }
        return "--%"
    }

    var symbolName: String {
        if isCharging {
            return "battery.100.bolt"
        }
        guard let p = percent else { return "battery.100" }
        switch p {
        case 88...100: return "battery.100"
        case 63..<88: return "battery.75"
        case 38..<63: return "battery.50"
        case 13..<38: return "battery.25"
        default: return "battery.0"
        }
    }
}

private struct TopRoundedShape: Shape {
    let radius: CGFloat
    func path(in rect: CGRect) -> Path {
        let bezier = UIBezierPath(
            roundedRect: rect,
            byRoundingCorners: [.topLeft, .topRight],
            cornerRadii: CGSize(width: radius, height: radius)
        )
        return Path(bezier.cgPath)
    }
}
