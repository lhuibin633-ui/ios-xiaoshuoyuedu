import QuartzCore
import SwiftUI
import UIKit

/// 原生 UIKit UIScrollView 承载的上下无缝滚屏阅读器：
/// - 顶部无缝插入上一章并补偿 contentOffset，不跳屏
/// - 触底提前 900pt 无缝衔接下一章
/// - Scroll-Spy 精确上报当前章与滚动比例
/// - CADisplayLink 驱动 60/120Hz 平滑自动滚屏
/// - 支持听书朗读段落实时高亮并滚动居中
struct ScrollReaderView: UIViewRepresentable {
    let chapters: [NovelChapter]
    let settings: ReaderSettings
    let theme: ReaderTheme
    let hasNextChapter: Bool
    let nextLoadFailed: Bool
    let isLoadingPrev: Bool
    let isLoadingNext: Bool
    let isAutoScrolling: Bool
    let resetToken: Int
    let pendingScrollRatio: Double?
    let contentRevision: Int
    let ttsHighlightChapterURL: String
    let ttsHighlightBlockIndex: Int

    let onTapCanvas: () -> Void
    let onUserBeginDrag: () -> Void
    let onScrollSpy: (String, Double) -> Void
    let onClearPendingRatio: () -> Void
    let onNeedAppendNext: () -> Void
    let onRetryAppendNext: () -> Void
    let onRequestLoadPrev: () -> Void
    let onOpenToc: () -> Void
    let onLongPressParagraph: (String, Int, String) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> UIScrollView {
        let scrollView = SafeAreaNotifyingScrollView()
        scrollView.onSafeAreaChanged = { [weak coordinator = context.coordinator] in
            guard let coordinator else { return }
            coordinator.sync(with: coordinator.parent)
        }
        scrollView.backgroundColor = theme.uiBackgroundColor
        scrollView.alwaysBounceVertical = true
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.delegate = context.coordinator

        let stack = UIStackView()
        stack.axis = .vertical
        stack.alignment = .fill
        stack.spacing = 0
        stack.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(stack)

        let widthConstraint = stack.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor)
        widthConstraint.priority = UILayoutPriority(999)
        let maxViewportWidthConstraint = stack.widthAnchor.constraint(lessThanOrEqualTo: scrollView.frameLayoutGuide.widthAnchor)
        let maxReadableWidthConstraint = stack.widthAnchor.constraint(lessThanOrEqualToConstant: 740)
        let contentWidthConstraint = scrollView.contentLayoutGuide.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor)

        NSLayoutConstraint.activate([
            contentWidthConstraint,
            stack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            stack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor),
            stack.centerXAnchor.constraint(equalTo: scrollView.contentLayoutGuide.centerXAnchor),
            widthConstraint,
            maxViewportWidthConstraint,
            maxReadableWidthConstraint,
        ])

        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTap))
        tap.delegate = context.coordinator
        scrollView.addGestureRecognizer(tap)

        context.coordinator.scrollView = scrollView
        context.coordinator.stackView = stack
        context.coordinator.sync(with: self)
        return scrollView
    }

    func updateUIView(_ scrollView: UIScrollView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.sync(with: self)
    }

    static func dismantleUIView(_ uiView: UIScrollView, coordinator: Coordinator) {
        coordinator.stopDisplayLink()
    }

    private struct StyleKey: Equatable {
        let themeID: ReaderThemeID
        let isDark: Bool
        let convertMode: ConvertMode
        let convertQuotes: Bool
        let fontFamily: ReaderFontFamily
        let fontSize: Double
        let fontBold: Bool
        let letterSpacing: Double
        let lineHeight: Double
        let paragraphSpacing: Double
        let paddingX: Double
        let textIndent: Bool
        let showStatusBar: Bool
        let revision: Int
    }

    final class Coordinator: NSObject, UIScrollViewDelegate, UIGestureRecognizerDelegate {
        var parent: ScrollReaderView
        weak var scrollView: UIScrollView?
        weak var stackView: UIStackView?

        private var renderedURLs: [String] = []
        private var sectionViews: [String: ChapterSectionView] = [:]
        private var lastStyleKey: StyleKey?
        private var lastResetToken: Int = -1
        private var lastHighlightKey: String = ""
        private var isAdjustingOffset = false

        private var prevBarContainer: UIView?
        private var prevButton: UIButton?
        private var footerContainer: UIView?
        private var footerStatusLabel: UILabel?
        private var footerActionButton: UIButton?
        private var footerModeIsToc = false

        private var displayLink: CADisplayLink?
        private var lastFrameTimestamp: CFTimeInterval = 0

        init(parent: ScrollReaderView) {
            self.parent = parent
        }

        deinit {
            displayLink?.invalidate()
        }

        func sync(with state: ScrollReaderView) {
            guard let scrollView, let stackView else { return }
            scrollView.backgroundColor = state.theme.uiBackgroundColor
            scrollView.indicatorStyle = state.theme.isDark ? .white : .black

            // 顶部状态栏已独立占位，这里不再叠加 safeAreaInsets.top；底部无状态栏遮挡
            let topInset: CGFloat = 8
            let bottomInset = scrollView.safeAreaInsets.bottom + 24
            if abs(scrollView.contentInset.top - topInset) > 1 || abs(scrollView.contentInset.bottom - bottomInset) > 1 {
                let atTop = scrollView.contentOffset.y <= -scrollView.contentInset.top + 4
                isAdjustingOffset = true
                scrollView.contentInset = UIEdgeInsets(top: topInset, left: 0, bottom: bottomInset, right: 0)
                if atTop {
                    scrollView.contentOffset.y = -topInset
                }
                isAdjustingOffset = false
            }

            let styleKey = StyleKey(
                themeID: state.theme.id,
                isDark: state.theme.isDark,
                convertMode: state.settings.convertMode,
                convertQuotes: state.settings.convertQuotes,
                fontFamily: state.settings.fontFamily,
                fontSize: state.settings.fontSize,
                fontBold: state.settings.fontBold,
                letterSpacing: state.settings.letterSpacing,
                lineHeight: state.settings.lineHeight,
                paragraphSpacing: state.settings.paragraphSpacing,
                paddingX: state.settings.paddingX,
                textIndent: state.settings.textIndent,
                showStatusBar: state.settings.showStatusBar,
                revision: state.contentRevision
            )

            let incomingURLs = state.chapters.map(\.url)
            let isReset = state.resetToken != lastResetToken
            let styleChanged = styleKey != lastStyleKey

            if isReset {
                lastResetToken = state.resetToken
                lastStyleKey = styleKey
                rebuildAll(chapters: state.chapters, state: state, scrollView: scrollView, stackView: stackView, preserveRatio: nil)
                let targetRatio = state.pendingScrollRatio
                DispatchQueue.main.async { [weak self] in
                    guard let self, let sv = self.scrollView else { return }
                    self.isAdjustingOffset = true
                    sv.layoutIfNeeded()
                    let minOffsetY = -sv.contentInset.top
                    if let targetRatio, targetRatio > 0.01 {
                        let maxOffsetY = max(minOffsetY, sv.contentSize.height - sv.bounds.height + sv.contentInset.bottom)
                        sv.contentOffset.y = minOffsetY + (maxOffsetY - minOffsetY) * CGFloat(targetRatio)
                        self.parent.onClearPendingRatio()
                    } else {
                        sv.contentOffset.y = minOffsetY
                    }
                    self.isAdjustingOffset = false
                    self.checkAutoAppendIfNearBottom(scrollView: sv)
                }
            } else if styleChanged {
                let minY = -scrollView.contentInset.top
                let span = max(1, scrollView.contentSize.height - scrollView.bounds.height + scrollView.contentInset.bottom - minY)
                let currentRatio = max(0, min(1, Double((scrollView.contentOffset.y - minY) / span)))
                lastStyleKey = styleKey
                rebuildAll(chapters: state.chapters, state: state, scrollView: scrollView, stackView: stackView, preserveRatio: currentRatio)
            } else if incomingURLs != renderedURLs {
                applyIncrementalChapterDiff(incoming: state.chapters, state: state, scrollView: scrollView, stackView: stackView)
            }

            updateTopAndFooterControls(state: state)
            updateTTSHighlight(chapterURL: state.ttsHighlightChapterURL, blockIndex: state.ttsHighlightBlockIndex, theme: state.theme, scrollView: scrollView)
            updateDisplayLink(active: state.isAutoScrolling)
            checkAutoAppendIfNearBottom(scrollView: scrollView)
        }

        private func checkAutoAppendIfNearBottom(scrollView: UIScrollView) {
            guard !parent.isLoadingNext,
                  parent.hasNextChapter,
                  !parent.nextLoadFailed,
                  scrollView.bounds.height > 100 else { return }
            let remaining = scrollView.contentSize.height - scrollView.contentOffset.y - scrollView.bounds.height
            // 仅在剩余内容不足约一屏（或超短章）时才自动拉取下一章，避免一进章节就立刻连发请求
            if remaining < 850 {
                DispatchQueue.main.async { [weak self] in
                    self?.parent.onNeedAppendNext()
                }
            }
        }

        private func rebuildAll(
            chapters: [NovelChapter],
            state: ScrollReaderView,
            scrollView: UIScrollView,
            stackView: UIStackView,
            preserveRatio: Double?
        ) {
            for view in stackView.arrangedSubviews {
                stackView.removeArrangedSubview(view)
                view.removeFromSuperview()
            }
            sectionViews.removeAll()
            renderedURLs = []

            let topBar = makeTopPrevBar(theme: state.theme)
            stackView.addArrangedSubview(topBar)
            prevBarContainer = topBar

            for (idx, chap) in chapters.enumerated() {
                let section = ChapterSectionView(
                    chapter: chap,
                    settings: state.settings,
                    theme: state.theme,
                    showTopDivider: idx > 0,
                    onLongPressParagraph: { [weak self] blockIdx, text in
                        guard let self else { return }
                        if self.parent.settings.hapticFeedback {
                            UIImpactFeedbackGenerator(style: .medium).impactOccurred(intensity: 0.7)
                        }
                        self.parent.onLongPressParagraph(chap.url, blockIdx, text)
                    }
                )
                stackView.addArrangedSubview(section)
                sectionViews[chap.url] = section
                renderedURLs.append(chap.url)
            }

            let footer = makeFooterView(theme: state.theme)
            stackView.addArrangedSubview(footer)
            footerContainer = footer

            if let preserveRatio {
                DispatchQueue.main.async { [weak self] in
                    guard let self, let sv = self.scrollView else { return }
                    self.isAdjustingOffset = true
                    sv.layoutIfNeeded()
                    let minY = -sv.contentInset.top
                    let maxY = max(minY, sv.contentSize.height - sv.bounds.height + sv.contentInset.bottom)
                    sv.contentOffset.y = minY + (maxY - minY) * CGFloat(preserveRatio)
                    self.isAdjustingOffset = false
                }
            }
        }

        private func applyIncrementalChapterDiff(
            incoming: [NovelChapter],
            state: ScrollReaderView,
            scrollView: UIScrollView,
            stackView: UIStackView
        ) {
            isAdjustingOffset = true
            scrollView.layoutIfNeeded()
            let oldHeight = scrollView.contentSize.height
            let oldOffsetY = scrollView.contentOffset.y

            let wasPrepended = !renderedURLs.isEmpty
                && incoming.count > renderedURLs.count
                && incoming.first?.url != renderedURLs.first

            let incomingSet = Set(incoming.map(\.url))
            var removedLeadingHeight: CGFloat = 0

            for url in renderedURLs where !incomingSet.contains(url) {
                if let view = sectionViews.removeValue(forKey: url) {
                    if let firstIncoming = incoming.first?.url,
                       let oldIdx = renderedURLs.firstIndex(of: url),
                       let anchorIdx = renderedURLs.firstIndex(of: firstIncoming),
                       oldIdx < anchorIdx {
                        removedLeadingHeight += view.frame.height
                    }
                    stackView.removeArrangedSubview(view)
                    view.removeFromSuperview()
                }
            }

            // 重新按顺序插入新增章节（索引 0 留给 prevBarContainer）
            for (idx, chap) in incoming.enumerated() {
                if let existing = sectionViews[chap.url] {
                    existing.setShowTopDivider(idx > 0)
                } else {
                    let section = ChapterSectionView(
                        chapter: chap,
                        settings: state.settings,
                        theme: state.theme,
                        showTopDivider: idx > 0,
                        onLongPressParagraph: { [weak self] blockIdx, text in
                            guard let self else { return }
                            if self.parent.settings.hapticFeedback {
                                UIImpactFeedbackGenerator(style: .medium).impactOccurred(intensity: 0.7)
                            }
                            self.parent.onLongPressParagraph(chap.url, blockIdx, text)
                        }
                    )
                    let stackIdx = min(idx + 1, max(1, stackView.arrangedSubviews.count - 1))
                    stackView.insertArrangedSubview(section, at: stackIdx)
                    sectionViews[chap.url] = section
                }
            }

            renderedURLs = incoming.map(\.url)
            scrollView.layoutIfNeeded()

            if wasPrepended {
                let added = scrollView.contentSize.height - oldHeight
                scrollView.contentOffset.y = oldOffsetY + max(0, added)
            } else if removedLeadingHeight > 0 {
                scrollView.contentOffset.y = max(-scrollView.contentInset.top, oldOffsetY - removedLeadingHeight)
            }
            isAdjustingOffset = false
        }

        private func makeTopPrevBar(theme: ReaderTheme) -> UIView {
            let container = UIView()
            let btn = UIButton(type: .system)
            btn.titleLabel?.font = .systemFont(ofSize: 13, weight: .medium)
            btn.setTitleColor(theme.uiMutedColor, for: .normal)
            btn.backgroundColor = theme.isDark ? UIColor.white.withAlphaComponent(0.07) : UIColor.black.withAlphaComponent(0.05)
            btn.layer.cornerRadius = 17
            btn.contentEdgeInsets = UIEdgeInsets(top: 7, left: 18, bottom: 7, right: 18)
            btn.translatesAutoresizingMaskIntoConstraints = false
            btn.addTarget(self, action: #selector(handleLoadPrev), for: .touchUpInside)
            container.addSubview(btn)
            NSLayoutConstraint.activate([
                btn.centerXAnchor.constraint(equalTo: container.centerXAnchor),
                btn.topAnchor.constraint(equalTo: container.topAnchor, constant: 6),
                btn.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -16),
                btn.heightAnchor.constraint(equalToConstant: 34),
            ])
            prevButton = btn
            return container
        }

        private func makeFooterView(theme: ReaderTheme) -> UIView {
            let container = UIView()
            let vStack = UIStackView()
            vStack.axis = .vertical
            vStack.alignment = .center
            vStack.spacing = 12
            vStack.translatesAutoresizingMaskIntoConstraints = false

            let label = UILabel()
            label.font = .systemFont(ofSize: 13.5)
            label.textColor = theme.uiMutedColor
            label.textAlignment = .center

            let btn = UIButton(type: .system)
            btn.titleLabel?.font = .systemFont(ofSize: 13, weight: .medium)
            btn.setTitleColor(theme.uiAccentColor, for: .normal)
            btn.backgroundColor = theme.uiAccentSoftColor
            btn.layer.cornerRadius = 18
            btn.contentEdgeInsets = UIEdgeInsets(top: 8, left: 20, bottom: 8, right: 20)
            btn.addTarget(self, action: #selector(handleFooterAction), for: .touchUpInside)

            vStack.addArrangedSubview(label)
            vStack.addArrangedSubview(btn)
            container.addSubview(vStack)
            NSLayoutConstraint.activate([
                vStack.topAnchor.constraint(equalTo: container.topAnchor, constant: 18),
                vStack.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -48),
                vStack.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 20),
                vStack.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -20),
            ])

            footerStatusLabel = label
            footerActionButton = btn
            return container
        }

        private func updateTopAndFooterControls(state: ScrollReaderView) {
            let hasPrev = !(state.chapters.first?.prevURL.isEmpty ?? true)
            prevBarContainer?.isHidden = !hasPrev
            prevButton?.setTitle(state.isLoadingPrev ? "正在加载上一章…" : "↑ 加载上一章", for: .normal)
            prevButton?.isEnabled = !state.isLoadingPrev

            let last = state.chapters.last
            let hasNext = state.hasNextChapter
            let hasToc = !(last?.tocURL.isEmpty ?? true)
            if hasNext {
                footerModeIsToc = false
                if state.nextLoadFailed {
                    footerStatusLabel?.text = "自动获取下一章失败"
                    footerActionButton?.setTitle("重试加载下一章", for: .normal)
                    footerActionButton?.isHidden = false
                    footerActionButton?.isEnabled = !state.isLoadingNext
                } else {
                    footerStatusLabel?.text = state.isLoadingNext ? "正在自动获取下一章并繁转简…" : "正在准备自动衔接下一章…"
                    footerActionButton?.isHidden = true
                    footerActionButton?.isEnabled = false
                }
            } else {
                footerModeIsToc = true
                footerStatusLabel?.text = "— 已到达当前最新章节 —"
                footerActionButton?.setTitle("查看全部目录", for: .normal)
                footerActionButton?.isHidden = !hasToc
                footerActionButton?.isEnabled = true
            }
        }

        private func updateTTSHighlight(chapterURL: String, blockIndex: Int, theme: ReaderTheme, scrollView: UIScrollView) {
            let key = "\(chapterURL)#\(blockIndex)"
            guard key != lastHighlightKey else { return }
            lastHighlightKey = key

            for (url, section) in sectionViews {
                let targetIdx = NovelExtractor.isSameURL(url, chapterURL) ? blockIndex : -1
                if let targetView = section.applyTTSHighlight(blockIndex: targetIdx, color: theme.uiTTSHighlightColor) {
                    let frameInScroll = targetView.convert(targetView.bounds, to: scrollView)
                    let minY = -scrollView.contentInset.top
                    let maxY = max(minY, scrollView.contentSize.height - scrollView.bounds.height + scrollView.contentInset.bottom)
                    let desiredY = frameInScroll.midY - scrollView.bounds.height * 0.42
                    let clampedY = max(minY, min(maxY, desiredY))
                    scrollView.setContentOffset(CGPoint(x: 0, y: clampedY), animated: true)
                }
            }
        }

        // MARK: - CADisplayLink 自动滚屏

        private func updateDisplayLink(active: Bool) {
            if active {
                if displayLink == nil {
                    lastFrameTimestamp = 0
                    let link = CADisplayLink(target: self, selector: #selector(handleAutoScrollTick(_:)))
                    link.add(to: .main, forMode: .common)
                    displayLink = link
                }
            } else {
                stopDisplayLink()
            }
        }

        func stopDisplayLink() {
            displayLink?.invalidate()
            displayLink = nil
            lastFrameTimestamp = 0
        }

        @objc private func handleAutoScrollTick(_ link: CADisplayLink) {
            guard let scrollView, parent.isAutoScrolling else { return }
            if scrollView.isTracking || scrollView.isDecelerating {
                lastFrameTimestamp = link.timestamp
                return
            }
            if lastFrameTimestamp > 0 {
                let dt = min(0.08, link.timestamp - lastFrameTimestamp)
                let maxY = max(-scrollView.contentInset.top, scrollView.contentSize.height - scrollView.bounds.height + scrollView.contentInset.bottom)
                let nextY = min(maxY, scrollView.contentOffset.y + CGFloat(parent.settings.autoScrollSpeed * dt))
                scrollView.contentOffset.y = nextY
            }
            lastFrameTimestamp = link.timestamp
        }

        // MARK: - UIScrollViewDelegate

        func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
            parent.onUserBeginDrag()
        }

        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            guard !isAdjustingOffset, !renderedURLs.isEmpty, let stackView else { return }
            let pivotY = scrollView.contentOffset.y + scrollView.bounds.height * 0.28

            var activeURL = renderedURLs[0]
            var activeRatio: Double = 0

            for url in renderedURLs {
                guard let section = sectionViews[url] else { continue }
                let rect = section.convert(section.bounds, to: scrollView)
                if pivotY >= rect.minY && pivotY <= rect.maxY {
                    activeURL = url
                    let denom = max(1, rect.height - scrollView.bounds.height)
                    let rel = scrollView.contentOffset.y + scrollView.contentInset.top - rect.minY
                    activeRatio = max(0, min(1, Double(rel / denom)))
                    break
                } else if pivotY > rect.maxY {
                    activeURL = url
                    activeRatio = 1
                }
            }

            _ = stackView
            guard scrollView.contentSize.height > 10 else { return }
            let capturedURL = activeURL
            let capturedRatio = activeRatio
            let shouldAppend = parent.hasNextChapter
                && !parent.isLoadingNext
                && !parent.nextLoadFailed
                && (scrollView.contentSize.height - scrollView.contentOffset.y - scrollView.bounds.height) < 900

            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.parent.onScrollSpy(capturedURL, capturedRatio)
                if shouldAppend {
                    self.parent.onNeedAppendNext()
                }
            }
        }

        // MARK: - Actions & Gestures

        @objc func handleTap() {
            parent.onTapCanvas()
        }

        @objc private func handleLoadPrev() {
            parent.onRequestLoadPrev()
        }

        @objc private func handleFooterAction() {
            if footerModeIsToc {
                parent.onOpenToc()
            } else {
                parent.onRetryAppendNext()
            }
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            var current = touch.view
            while let view = current {
                if view is UIControl { return false }
                current = view.superview
            }
            return true
        }
    }
}

private final class SafeAreaNotifyingScrollView: UIScrollView {
    var onSafeAreaChanged: (() -> Void)?
    override func safeAreaInsetsDidChange() {
        super.safeAreaInsetsDidChange()
        onSafeAreaChanged?()
    }
}

/// 单个章节的原生垂直排版容器
private final class ChapterSectionView: UIView {
    private let dividerView = UIView()
    private var paragraphWrappers: [Int: UIView] = [:]
    private let onLongPressParagraph: (Int, String) -> Void

    init(
        chapter: NovelChapter,
        settings: ReaderSettings,
        theme: ReaderTheme,
        showTopDivider: Bool,
        onLongPressParagraph: @escaping (Int, String) -> Void
    ) {
        self.onLongPressParagraph = onLongPressParagraph
        super.init(frame: .zero)
        let padX = CGFloat(settings.paddingX)
        let converter = ChineseConverter.shared
        let mode = settings.convertMode
        let convertQuotes = settings.convertQuotes

        dividerView.backgroundColor = theme.uiDividerColor
        dividerView.translatesAutoresizingMaskIntoConstraints = false
        dividerView.isHidden = !showTopDivider
        addSubview(dividerView)

        let stack = UIStackView()
        stack.axis = .vertical
        stack.alignment = .fill
        stack.spacing = CGFloat(settings.fontSize * settings.paragraphSpacing)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        NSLayoutConstraint.activate([
            dividerView.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            dividerView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: padX),
            dividerView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -padX),
            dividerView.heightAnchor.constraint(equalToConstant: 1.0 / UIScreen.main.scale),

            stack.topAnchor.constraint(equalTo: topAnchor, constant: showTopDivider ? 34 : 12),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: padX),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -padX),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -30),
        ])

        // 章节标题
        let titleLabel = UILabel()
        titleLabel.numberOfLines = 0
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let titlePara = NSMutableParagraphStyle()
        titlePara.lineHeightMultiple = 1.38
        titlePara.lineBreakMode = .byCharWrapping
        let titleText = converter.convert(chapter.title, mode: mode, convertQuotes: convertQuotes)
        titleLabel.attributedText = NSAttributedString(string: titleText, attributes: [
            .font: settings.fontFamily.uiFont(size: CGFloat(settings.fontSize * 1.24), bold: true),
            .foregroundColor: theme.uiTitleColor,
            .paragraphStyle: titlePara,
        ])
        stack.addArrangedSubview(titleLabel)
        stack.setCustomSpacing(10, after: titleLabel)

        // 元信息标签行
        let metaRow = UIStackView()
        metaRow.axis = .horizontal
        metaRow.spacing = 8
        metaRow.alignment = .center

        let badge = PaddedLabel(insets: UIEdgeInsets(top: 2, left: 7, bottom: 2, right: 7))
        badge.text = mode.badgeLabel
        badge.font = .systemFont(ofSize: 11, weight: .semibold)
        badge.textColor = theme.uiAccentColor
        badge.backgroundColor = theme.uiAccentSoftColor
        badge.layer.cornerRadius = 5
        badge.clipsToBounds = true
        metaRow.addArrangedSubview(badge)

        var infoParts = ["\(chapter.blocks.count) 段"]
        if chapter.stitchedPages > 1 {
            infoParts.append("已自动合并 \(chapter.stitchedPages) 页")
        }
        let metaLabel = UILabel()
        metaLabel.text = infoParts.joined(separator: "  ·  ")
        metaLabel.font = .systemFont(ofSize: 12)
        metaLabel.textColor = theme.uiMutedColor
        metaLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        metaRow.addArrangedSubview(metaLabel)
        metaRow.addArrangedSubview(UIView())

        stack.addArrangedSubview(metaRow)
        stack.setCustomSpacing(CGFloat(settings.fontSize * 1.05), after: metaRow)

        let bodyFont = settings.fontFamily.uiFont(size: CGFloat(settings.fontSize), bold: settings.fontBold)
        let kern = CGFloat(max(0, min(2.5, settings.letterSpacing)))
        let bodyPara = NSMutableParagraphStyle()
        bodyPara.lineHeightMultiple = CGFloat(settings.lineHeight)
        bodyPara.firstLineHeadIndent = settings.textIndent ? CGFloat(settings.fontSize * 2.0) : 0
        bodyPara.alignment = .justified
        bodyPara.lineBreakMode = .byCharWrapping

        for (idx, block) in chapter.blocks.enumerated() {
            switch block {
            case .text(let raw):
                let wrapper = UIView()
                wrapper.layer.cornerRadius = 6
                let label = UILabel()
                label.numberOfLines = 0
                label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
                let converted = converter.convert(raw, mode: mode, convertQuotes: convertQuotes)
                label.attributedText = NSAttributedString(string: converted, attributes: [
                    .font: bodyFont,
                    .foregroundColor: theme.uiTextColor,
                    .paragraphStyle: bodyPara,
                    .kern: kern,
                ])
                label.translatesAutoresizingMaskIntoConstraints = false
                wrapper.addSubview(label)
                NSLayoutConstraint.activate([
                    label.topAnchor.constraint(equalTo: wrapper.topAnchor, constant: 2),
                    label.bottomAnchor.constraint(equalTo: wrapper.bottomAnchor, constant: -2),
                    label.leadingAnchor.constraint(equalTo: wrapper.leadingAnchor, constant: 3),
                    label.trailingAnchor.constraint(equalTo: wrapper.trailingAnchor, constant: -3),
                ])
                let longPress = ParagraphLongPressGesture(target: self, action: #selector(handleParagraphLongPress(_:)))
                longPress.minimumPressDuration = 0.45
                longPress.blockIndex = idx
                longPress.paragraphText = converted
                wrapper.addGestureRecognizer(longPress)
                stack.addArrangedSubview(wrapper)
                paragraphWrappers[idx] = wrapper

            case .image(let src, let alt):
                let imageBox = RemoteIllustrationView(
                    urlString: src,
                    caption: converter.convert(alt, mode: mode, convertQuotes: convertQuotes),
                    theme: theme
                )
                stack.addArrangedSubview(imageBox)
            }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setShowTopDivider(_ visible: Bool) {
        dividerView.isHidden = !visible
    }

    @objc private func handleParagraphLongPress(_ recognizer: ParagraphLongPressGesture) {
        guard recognizer.state == .began else { return }
        onLongPressParagraph(recognizer.blockIndex, recognizer.paragraphText)
    }

    @discardableResult
    func applyTTSHighlight(blockIndex: Int, color: UIColor) -> UIView? {
        var matched: UIView?
        for (idx, wrapper) in paragraphWrappers {
            if idx == blockIndex {
                wrapper.backgroundColor = color
                matched = wrapper
            } else if wrapper.backgroundColor != nil {
                wrapper.backgroundColor = nil
            }
        }
        return matched
    }
}

private final class ParagraphLongPressGesture: UILongPressGestureRecognizer {
    var blockIndex: Int = 0
    var paragraphText: String = ""
}

private final class PaddedLabel: UILabel {
    private let insets: UIEdgeInsets
    init(insets: UIEdgeInsets) {
        self.insets = insets
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func drawText(in rect: CGRect) {
        super.drawText(in: rect.inset(by: insets))
    }

    override var intrinsicContentSize: CGSize {
        let base = super.intrinsicContentSize
        return CGSize(width: base.width + insets.left + insets.right, height: base.height + insets.top + insets.bottom)
    }
}

final class RemoteIllustrationView: UIView {
    private let imageView = UIImageView()
    private let spinner = UIActivityIndicatorView(style: .medium)
    private var heightConstraint: NSLayoutConstraint?
    private var loadTask: URLSessionDataTask?

    init(urlString: String, caption: String, theme: ReaderTheme, fixedFillMode: Bool = false) {
        super.init(frame: .zero)
        imageView.contentMode = .scaleAspectFit
        imageView.clipsToBounds = true
        imageView.layer.cornerRadius = 8
        imageView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(imageView)

        spinner.color = theme.uiMutedColor
        spinner.startAnimating()
        spinner.translatesAutoresizingMaskIntoConstraints = false
        addSubview(spinner)

        var constraints: [NSLayoutConstraint] = [
            imageView.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            imageView.leadingAnchor.constraint(equalTo: leadingAnchor),
            imageView.trailingAnchor.constraint(equalTo: trailingAnchor),
            spinner.centerXAnchor.constraint(equalTo: imageView.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: imageView.centerYAnchor),
        ]

        if !fixedFillMode {
            let hc = imageView.heightAnchor.constraint(equalToConstant: 200)
            hc.priority = .defaultHigh
            constraints.append(hc)
            heightConstraint = hc
        }

        if !caption.isEmpty {
            let label = UILabel()
            label.text = caption
            label.font = .systemFont(ofSize: 12)
            label.textColor = theme.uiMutedColor
            label.textAlignment = .center
            label.numberOfLines = 2
            label.translatesAutoresizingMaskIntoConstraints = false
            addSubview(label)
            constraints.append(contentsOf: [
                label.topAnchor.constraint(equalTo: imageView.bottomAnchor, constant: 6),
                label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
                label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
                label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6),
            ])
        } else {
            constraints.append(imageView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6))
        }

        NSLayoutConstraint.activate(constraints)
        loadImage(urlString: urlString, fixedFillMode: fixedFillMode)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        loadTask?.cancel()
    }

    private func loadImage(urlString: String, fixedFillMode: Bool) {
        guard let url = URL(string: urlString) else {
            spinner.stopAnimating()
            return
        }
        var request = URLRequest(url: url)
        request.setValue(WebPageFetcher.mobileSafariUserAgent, forHTTPHeaderField: "User-Agent")
        loadTask = URLSession.shared.dataTask(with: request) { [weak self] data, _, _ in
            guard let data, let image = UIImage(data: data) else {
                DispatchQueue.main.async { self?.spinner.stopAnimating() }
                return
            }
            DispatchQueue.main.async {
                guard let self else { return }
                self.spinner.stopAnimating()
                self.imageView.image = image
                if !fixedFillMode && image.size.width > 0 {
                    let targetWidth = max(200, self.bounds.width > 0 ? self.bounds.width : UIScreen.main.bounds.width - 40)
                    let ratio = image.size.height / image.size.width
                    self.heightConstraint?.constant = min(560, max(100, targetWidth * ratio))
                    self.invalidateIntrinsicContentSize()
                }
            }
        }
        loadTask?.resume()
    }
}
