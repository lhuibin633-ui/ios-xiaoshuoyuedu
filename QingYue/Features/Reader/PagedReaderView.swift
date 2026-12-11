import CoreText
import SwiftUI
import UIKit

/// 基于 UIPageViewController + CoreText 的左右分页阅读器
/// - 支持平滑滑动 / 仿真卷页 / 极速无动画瞬切三种翻页手感
/// - 支持「左退右进」与「单手全屏下翻」点击热区
/// - 支持左侧边缘上下滑无级调节亮度、长按任意段落快捷操作与细腻触感反馈
struct PagedReaderView: UIViewControllerRepresentable {
    let chapter: NovelChapter
    let settings: ReaderSettings
    let theme: ReaderTheme
    let isHUDOpen: Bool
    let commandToken: Int
    let requestedPageIndex: Int
    let animateCommand: Bool
    let contentRevision: Int
    let ttsHighlightBlockIndex: Int

    let consumeTargetRatio: () -> Double
    let onPageStateChanged: (Int, Int) -> Void
    let onTapCenter: () -> Void
    let onDismissHUD: () -> Void
    let onRequestNextChapter: () -> Void
    let onRequestPrevChapter: () -> Void
    let onLongPressParagraph: (Int, String) -> Void
    let onBrightnessSlide: (Double) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIViewController(context: Context) -> PagedContainerViewController {
        let controller = PagedContainerViewController(isCurl: settings.pageTurnStyle == .curl)
        controller.delegateCoordinator = context.coordinator
        context.coordinator.container = controller
        controller.applyTheme(theme)
        return controller
    }

    func updateUIViewController(_ uiViewController: PagedContainerViewController, context: Context) {
        context.coordinator.parent = self
        uiViewController.applyTheme(theme)
        let styleSwitched = uiViewController.ensureTransitionStyle(isCurl: settings.pageTurnStyle == .curl)
        context.coordinator.sync(with: self, forceRedisplay: styleSwitched)
    }

    private struct LayoutSignature: Equatable {
        let chapterURL: String
        let blocksCount: Int
        let stitchedPages: Int
        let width: Int
        let height: Int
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

    final class Coordinator: NSObject, UIPageViewControllerDataSource, UIPageViewControllerDelegate {
        var parent: PagedReaderView
        weak var container: PagedContainerViewController?

        private var paginated: PaginatedChapter?
        private var currentIndex: Int = 0
        private var panStartPageIndex: Int = 0
        private var lastSignature: LayoutSignature?
        private var lastCommandToken: Int = -1
        private var lastHighlightBlock: Int = -1
        private var currentTextRectSize: CGSize = .zero
        private let lightHaptic = UIImpactFeedbackGenerator(style: .light)
        private let mediumHaptic = UIImpactFeedbackGenerator(style: .medium)

        init(parent: PagedReaderView) {
            self.parent = parent
        }

        private func triggerPageHaptic(crossChapter: Bool = false) {
            guard parent.settings.hapticFeedback else { return }
            if crossChapter {
                mediumHaptic.impactOccurred(intensity: 0.65)
            } else {
                lightHaptic.impactOccurred(intensity: 0.42)
            }
        }

        func handleViewportSizeChanged(_ containerSize: CGSize, safeInsets: UIEdgeInsets) {
            let padX = CGFloat(parent.settings.paddingX)
            let topPad: CGFloat = 8
            let bottomPad = safeInsets.bottom + 14
            let textSize = CGSize(
                width: max(160, containerSize.width - padX * 2),
                height: max(180, containerSize.height - topPad - bottomPad)
            )
            if abs(textSize.width - currentTextRectSize.width) > 1 || abs(textSize.height - currentTextRectSize.height) > 1 {
                currentTextRectSize = textSize
                sync(with: parent, forceRedisplay: false)
            }
        }

        func sync(with state: PagedReaderView, forceRedisplay: Bool = false) {
            guard let container else { return }
            let size = currentTextRectSize
            guard size.width >= 160 && size.height >= 180 else { return }

            let sig = LayoutSignature(
                chapterURL: state.chapter.url,
                blocksCount: state.chapter.blocks.count,
                stitchedPages: state.chapter.stitchedPages,
                width: Int(size.width.rounded()),
                height: Int(size.height.rounded()),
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

            let sameChapter = lastSignature?.chapterURL == sig.chapterURL
            if sig != lastSignature {
                let prevRatio: Double
                if sameChapter, let old = paginated, old.pageCount > 1 {
                    prevRatio = Double(currentIndex) / Double(old.pageCount - 1)
                } else {
                    prevRatio = 0
                }

                let result = ChapterPaginator.paginate(
                    chapter: state.chapter,
                    pageSize: size,
                    settings: state.settings,
                    theme: state.theme
                )
                paginated = result
                lastSignature = sig

                let consumedRatio = state.consumeTargetRatio()
                let targetIndex: Int
                if !sameChapter {
                    if consumedRatio >= 0 {
                        targetIndex = Int((consumedRatio * Double(max(0, result.pageCount - 1))).rounded())
                    } else {
                        targetIndex = state.requestedPageIndex
                    }
                } else {
                    targetIndex = Int((prevRatio * Double(max(0, result.pageCount - 1))).rounded())
                }

                lastCommandToken = state.commandToken
                lastHighlightBlock = state.ttsHighlightBlockIndex
                displayPage(index: targetIndex, animated: false, container: container, notifyParent: true)
                return
            }

            if forceRedisplay {
                displayPage(index: currentIndex, animated: false, container: container, notifyParent: false)
            }

            if state.commandToken != lastCommandToken {
                lastCommandToken = state.commandToken
                let consumedRatio = state.consumeTargetRatio()
                let count = paginated?.pageCount ?? 1
                let target = consumedRatio >= 0
                    ? Int((consumedRatio * Double(max(0, count - 1))).rounded())
                    : state.requestedPageIndex
                if target != currentIndex {
                    let shouldAnimate = state.animateCommand && state.settings.pageTurnStyle != .instant
                    displayPage(index: target, animated: shouldAnimate, container: container, notifyParent: true)
                }
            }

            if state.ttsHighlightBlockIndex != lastHighlightBlock {
                lastHighlightBlock = state.ttsHighlightBlockIndex
                if state.ttsHighlightBlockIndex >= 0,
                   let pageForTTS = paginated?.pageIndex(containingBlock: state.ttsHighlightBlockIndex),
                   pageForTTS != currentIndex {
                    displayPage(index: pageForTTS, animated: true, container: container, notifyParent: true)
                } else if let visible = container.pageVC.viewControllers?.first as? ReaderPageViewController,
                          let page = pageContent(at: visible.pageIndex) {
                    let hl = state.ttsHighlightBlockIndex >= 0 ? page.highlightRange(for: state.ttsHighlightBlockIndex) : nil
                    visible.updateHighlight(range: hl, color: state.theme.uiTTSHighlightColor)
                }
            }
        }

        private func pageContent(at index: Int) -> ReaderPageContent? {
            guard let paginated, index >= 0, index < paginated.pages.count else { return nil }
            return paginated.pages[index]
        }

        private func makePageVC(at index: Int) -> ReaderPageViewController? {
            guard let content = pageContent(at: index), let container else { return nil }
            let safeInsets = container.view.safeAreaInsets
            let insets = UIEdgeInsets(
                top: 8,
                left: CGFloat(parent.settings.paddingX),
                bottom: safeInsets.bottom + 14,
                right: CGFloat(parent.settings.paddingX)
            )
            let hl = parent.ttsHighlightBlockIndex >= 0 ? content.highlightRange(for: parent.ttsHighlightBlockIndex) : nil
            return ReaderPageViewController(
                pageIndex: index,
                content: content,
                insets: insets,
                theme: parent.theme,
                highlightRange: hl,
                onLongPressParagraph: { [weak self] blockIdx, text in
                    guard let self else { return }
                    if self.parent.settings.hapticFeedback {
                        self.mediumHaptic.impactOccurred(intensity: 0.7)
                    }
                    self.parent.onLongPressParagraph(blockIdx, text)
                }
            )
        }

        private func displayPage(index: Int, animated: Bool, container: PagedContainerViewController, notifyParent: Bool) {
            let count = paginated?.pageCount ?? 1
            let clamped = max(0, min(index, count - 1))
            guard let vc = makePageVC(at: clamped) else { return }
            let direction: UIPageViewController.NavigationDirection = clamped >= currentIndex ? .forward : .reverse
            currentIndex = clamped
            container.pageVC.setViewControllers([vc], direction: direction, animated: animated, completion: nil)
            if notifyParent {
                DispatchQueue.main.async { [weak self] in
                    self?.parent.onPageStateChanged(clamped, count)
                }
            }
        }

        func handleTap(atNormalizedX ratio: CGFloat) {
            if parent.isHUDOpen {
                parent.onDismissHUD()
                return
            }
            switch parent.settings.tapZoneLayout {
            case .standard:
                if ratio < 0.30 {
                    goPrev()
                } else if ratio > 0.70 {
                    goNext()
                } else {
                    parent.onTapCenter()
                }
            case .oneHandNext:
                if ratio >= 0.33 && ratio <= 0.67 {
                    parent.onTapCenter()
                } else {
                    goNext()
                }
            }
        }

        func handleBrightnessDrag(delta: Double) {
            parent.onBrightnessSlide(delta)
        }

        func goNext() {
            guard let container else { return }
            let count = paginated?.pageCount ?? 1
            let shouldAnimate = parent.settings.pageTurnStyle != .instant
            if currentIndex < count - 1 {
                triggerPageHaptic(crossChapter: false)
                displayPage(index: currentIndex + 1, animated: shouldAnimate, container: container, notifyParent: true)
            } else {
                triggerPageHaptic(crossChapter: true)
                parent.onRequestNextChapter()
            }
        }

        func goPrev() {
            guard let container else { return }
            let shouldAnimate = parent.settings.pageTurnStyle != .instant
            if currentIndex > 0 {
                triggerPageHaptic(crossChapter: false)
                displayPage(index: currentIndex - 1, animated: shouldAnimate, container: container, notifyParent: true)
            } else {
                triggerPageHaptic(crossChapter: true)
                parent.onRequestPrevChapter()
            }
        }

        // MARK: - UIPageViewControllerDataSource

        func pageViewController(
            _ pageViewController: UIPageViewController,
            viewControllerBefore viewController: UIViewController
        ) -> UIViewController? {
            guard let vc = viewController as? ReaderPageViewController else { return nil }
            return makePageVC(at: vc.pageIndex - 1)
        }

        func pageViewController(
            _ pageViewController: UIPageViewController,
            viewControllerAfter viewController: UIViewController
        ) -> UIViewController? {
            guard let vc = viewController as? ReaderPageViewController else { return nil }
            return makePageVC(at: vc.pageIndex + 1)
        }

        // MARK: - UIPageViewControllerDelegate

        func pageViewController(
            _ pageViewController: UIPageViewController,
            willTransitionTo pendingViewControllers: [UIViewController]
        ) {
            if parent.isHUDOpen {
                parent.onDismissHUD()
            }
        }

        func pageViewController(
            _ pageViewController: UIPageViewController,
            didFinishAnimating finished: Bool,
            previousViewControllers: [UIViewController],
            transitionCompleted completed: Bool
        ) {
            guard completed, let vc = pageViewController.viewControllers?.first as? ReaderPageViewController else {
                return
            }
            if vc.pageIndex != currentIndex {
                triggerPageHaptic(crossChapter: false)
            }
            currentIndex = vc.pageIndex
            let count = paginated?.pageCount ?? 1
            parent.onPageStateChanged(currentIndex, count)
        }

        func beginEdgePan() {
            panStartPageIndex = currentIndex
        }

        func handleEdgeSwipe(isForward: Bool) {
            guard !parent.isHUDOpen else { return }
            let count = paginated?.pageCount ?? 1
            if isForward && panStartPageIndex >= count - 1 && currentIndex >= count - 1 {
                triggerPageHaptic(crossChapter: true)
                parent.onRequestNextChapter()
            } else if !isForward && panStartPageIndex <= 0 && currentIndex <= 0 {
                triggerPageHaptic(crossChapter: true)
                parent.onRequestPrevChapter()
            }
        }
    }
}

final class PagedContainerViewController: UIViewController, UIGestureRecognizerDelegate {
    private(set) var pageVC: UIPageViewController
    private var currentIsCurl: Bool
    weak var delegateCoordinator: PagedReaderView.Coordinator?

    private enum PanMode {
        case undetermined
        case brightness
        case horizontal
    }

    private var panMode: PanMode = .undetermined
    private var panStartPoint: CGPoint = .zero
    private var lastPanY: CGFloat = 0

    init(isCurl: Bool) {
        self.currentIsCurl = isCurl
        self.pageVC = Self.makePageViewController(isCurl: isCurl)
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private static func makePageViewController(isCurl: Bool) -> UIPageViewController {
        let controller = UIPageViewController(
            transitionStyle: isCurl ? .pageCurl : .scroll,
            navigationOrientation: .horizontal,
            options: isCurl ? nil : [.interPageSpacing: 18]
        )
        // 禁用 pageCurl 默认内置单击翻页，统一交由自定义单手热区控制
        controller.gestureRecognizers
            .filter { $0 is UITapGestureRecognizer }
            .forEach { $0.isEnabled = false }
        return controller
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        mountPageVC()

        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
        tap.cancelsTouchesInView = false
        tap.delegate = self
        view.addGestureRecognizer(tap)

        // 章节首页向右滑 / 末页向左滑跨章衔接 + 左侧边缘上下滑无级调节亮度
        let edgePan = UIPanGestureRecognizer(target: self, action: #selector(handleEdgePan(_:)))
        edgePan.cancelsTouchesInView = false
        edgePan.delegate = self
        view.addGestureRecognizer(edgePan)
    }

    private func mountPageVC() {
        pageVC.dataSource = delegateCoordinator
        pageVC.delegate = delegateCoordinator
        addChild(pageVC)
        pageVC.view.frame = view.bounds
        pageVC.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.insertSubview(pageVC.view, at: 0)
        pageVC.didMove(toParent: self)
    }

    @discardableResult
    func ensureTransitionStyle(isCurl: Bool) -> Bool {
        guard isCurl != currentIsCurl else { return false }
        let bgColor = pageVC.view.backgroundColor
        pageVC.willMove(toParent: nil)
        pageVC.view.removeFromSuperview()
        pageVC.removeFromParent()

        currentIsCurl = isCurl
        pageVC = Self.makePageViewController(isCurl: isCurl)
        pageVC.view.backgroundColor = bgColor
        mountPageVC()
        return true
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        delegateCoordinator?.handleViewportSizeChanged(view.bounds.size, safeInsets: view.safeAreaInsets)
    }

    func applyTheme(_ theme: ReaderTheme) {
        view.backgroundColor = theme.uiBackgroundColor
        pageVC.view.backgroundColor = theme.uiBackgroundColor
    }

    @objc private func handleTap(_ recognizer: UITapGestureRecognizer) {
        let x = recognizer.location(in: view).x
        let ratio = x / max(1, view.bounds.width)
        delegateCoordinator?.handleTap(atNormalizedX: ratio)
    }

    @objc private func handleEdgePan(_ recognizer: UIPanGestureRecognizer) {
        switch recognizer.state {
        case .began:
            panMode = .undetermined
            panStartPoint = recognizer.location(in: view)
            lastPanY = panStartPoint.y
            delegateCoordinator?.beginEdgePan()

        case .changed:
            let translation = recognizer.translation(in: view)
            if panMode == .undetermined && (abs(translation.x) > 12 || abs(translation.y) > 12) {
                if panStartPoint.x <= view.bounds.width * 0.18 && abs(translation.y) > abs(translation.x) * 1.5 {
                    panMode = .brightness
                } else {
                    panMode = .horizontal
                }
            }
            if panMode == .brightness {
                let currentY = recognizer.location(in: view).y
                let dy = lastPanY - currentY
                lastPanY = currentY
                if abs(dy) > 0.5 {
                    delegateCoordinator?.handleBrightnessDrag(delta: Double(dy) * 0.35)
                }
            }

        case .ended:
            if panMode != .brightness {
                let translation = recognizer.translation(in: view)
                let velocity = recognizer.velocity(in: view)
                if (abs(translation.x) > 48 || abs(velocity.x) > 450)
                    && abs(translation.x) > abs(translation.y) * 1.25 {
                    delegateCoordinator?.handleEdgeSwipe(isForward: translation.x < 0)
                }
            }
            panMode = .undetermined

        default:
            panMode = .undetermined
        }
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        gestureRecognizer is UIPanGestureRecognizer
    }
}

private final class ReaderPageViewController: UIViewController {
    let pageIndex: Int
    private let content: ReaderPageContent
    private let insets: UIEdgeInsets
    private let theme: ReaderTheme
    private var initialHighlight: NSRange?
    private let onLongPressParagraph: (Int, String) -> Void
    private var canvasView: CoreTextCanvasView?

    init(
        pageIndex: Int,
        content: ReaderPageContent,
        insets: UIEdgeInsets,
        theme: ReaderTheme,
        highlightRange: NSRange?,
        onLongPressParagraph: @escaping (Int, String) -> Void
    ) {
        self.pageIndex = pageIndex
        self.content = content
        self.insets = insets
        self.theme = theme
        self.initialHighlight = highlightRange
        self.onLongPressParagraph = onLongPressParagraph
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = theme.uiBackgroundColor

        switch content {
        case .text(let attributedText, let blockRanges):
            let canvas = CoreTextCanvasView(
                attributedText: attributedText,
                blockRanges: blockRanges,
                highlightRange: initialHighlight,
                highlightColor: theme.uiTTSHighlightColor,
                onLongPressParagraph: onLongPressParagraph
            )
            canvas.backgroundColor = .clear
            canvas.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(canvas)
            NSLayoutConstraint.activate([
                canvas.topAnchor.constraint(equalTo: view.topAnchor, constant: insets.top),
                canvas.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: insets.left),
                canvas.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -insets.right),
                canvas.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -insets.bottom),
            ])
            canvasView = canvas

        case .image(let src, let alt, _):
            let imgView = RemoteIllustrationView(urlString: src, caption: alt, theme: theme, fixedFillMode: true)
            imgView.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(imgView)
            NSLayoutConstraint.activate([
                imgView.topAnchor.constraint(equalTo: view.topAnchor, constant: insets.top + 16),
                imgView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: insets.left),
                imgView.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -insets.right),
                imgView.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -insets.bottom - 16),
            ])
        }
    }

    func updateHighlight(range: NSRange?, color: UIColor) {
        canvasView?.highlightRange = range
        canvasView?.highlightColor = color
        canvasView?.setNeedsDisplay()
    }
}

/// CoreText 直接绘制画布：与 ChapterPaginator 像素级一致，支持听书高亮底块与长按段落命中
private final class CoreTextCanvasView: UIView {
    private let attributedText: NSAttributedString
    private let blockRanges: [Int: NSRange]
    private let onLongPressParagraph: (Int, String) -> Void
    var highlightRange: NSRange?
    var highlightColor: UIColor

    init(
        attributedText: NSAttributedString,
        blockRanges: [Int: NSRange],
        highlightRange: NSRange?,
        highlightColor: UIColor,
        onLongPressParagraph: @escaping (Int, String) -> Void
    ) {
        self.attributedText = attributedText
        self.blockRanges = blockRanges
        self.highlightRange = highlightRange
        self.highlightColor = highlightColor
        self.onLongPressParagraph = onLongPressParagraph
        super.init(frame: .zero)
        isOpaque = false
        contentMode = .redraw

        let longPress = UILongPressGestureRecognizer(target: self, action: #selector(handleLongPress(_:)))
        longPress.minimumPressDuration = 0.45
        addGestureRecognizer(longPress)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @objc private func handleLongPress(_ recognizer: UILongPressGestureRecognizer) {
        guard recognizer.state == .began, bounds.width > 10, bounds.height > 10 else { return }
        let point = recognizer.location(in: self)
        let ctPoint = CGPoint(x: point.x, y: bounds.height - point.y)

        let framesetter = CTFramesetterCreateWithAttributedString(attributedText as CFAttributedString)
        let path = CGPath(rect: bounds, transform: nil)
        let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: 0, length: 0), path, nil)

        guard let lines = CTFrameGetLines(frame) as? [CTLine], !lines.isEmpty else { return }
        var origins = Array(repeating: CGPoint.zero, count: lines.count)
        CTFrameGetLineOrigins(frame, CFRange(location: 0, length: lines.count), &origins)

        var matchedCharIndex: Int?
        for (line, origin) in zip(lines, origins) {
            var ascent: CGFloat = 0
            var descent: CGFloat = 0
            var leading: CGFloat = 0
            CTLineGetTypographicBounds(line, &ascent, &descent, &leading)
            let minY = origin.y - descent - 6
            let maxY = origin.y + ascent + 6
            if ctPoint.y >= minY && ctPoint.y <= maxY {
                let relPoint = CGPoint(x: ctPoint.x - origin.x, y: ctPoint.y - origin.y)
                let idx = CTLineGetStringIndexForPosition(line, relPoint)
                if idx != kCFNotFound {
                    matchedCharIndex = idx
                    break
                }
            }
        }

        guard let charIndex = matchedCharIndex else { return }
        for (blockIdx, range) in blockRanges {
            if NSLocationInRange(charIndex, range) || charIndex == range.location + range.length {
                let nsStr = attributedText.string as NSString
                let safeRange = NSIntersectionRange(range, NSRange(location: 0, length: nsStr.length))
                guard safeRange.length > 0 else { continue }
                let text = nsStr.substring(with: safeRange).trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty {
                    onLongPressParagraph(blockIdx, text)
                    return
                }
            }
        }
    }

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext(), bounds.width > 10, bounds.height > 10 else { return }
        ctx.saveGState()
        ctx.textMatrix = .identity
        ctx.translateBy(x: 0, y: bounds.height)
        ctx.scaleBy(x: 1.0, y: -1.0)

        let framesetter = CTFramesetterCreateWithAttributedString(attributedText as CFAttributedString)
        let path = CGPath(rect: bounds, transform: nil)
        let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: 0, length: 0), path, nil)

        if let hl = highlightRange, hl.length > 0 {
            drawHighlight(range: hl, in: frame, context: ctx)
        }

        CTFrameDraw(frame, ctx)
        ctx.restoreGState()
    }

    private func drawHighlight(range: NSRange, in frame: CTFrame, context: CGContext) {
        guard let lines = CTFrameGetLines(frame) as? [CTLine], !lines.isEmpty else { return }
        var origins = Array(repeating: CGPoint.zero, count: lines.count)
        CTFrameGetLineOrigins(frame, CFRange(location: 0, length: lines.count), &origins)

        context.setFillColor(highlightColor.cgColor)
        for (line, origin) in zip(lines, origins) {
            let cfRange = CTLineGetStringRange(line)
            let lineNSRange = NSRange(location: cfRange.location, length: cfRange.length)
            let overlap = NSIntersectionRange(lineNSRange, range)
            guard overlap.length > 0 else { continue }

            var ascent: CGFloat = 0
            var descent: CGFloat = 0
            var leading: CGFloat = 0
            CTLineGetTypographicBounds(line, &ascent, &descent, &leading)

            let startX = CTLineGetOffsetForStringIndex(line, overlap.location, nil)
            let endX = CTLineGetOffsetForStringIndex(line, overlap.location + overlap.length, nil)
            let highlightRect = CGRect(
                x: max(0, origin.x + startX - 3),
                y: origin.y - descent - 2,
                width: min(bounds.width, max(6, endX - startX + 6)),
                height: ascent + descent + 4
            )
            let rounded = CGPath(roundedRect: highlightRect, cornerWidth: 4, cornerHeight: 4, transform: nil)
            context.addPath(rounded)
            context.fillPath()
        }
    }
}
