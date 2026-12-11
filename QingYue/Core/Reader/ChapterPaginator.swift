import CoreText
import Foundation
import UIKit

/// 单个分页内容（CoreText 富文本页或独立插图页）
public enum ReaderPageContent {
    case text(attributedText: NSAttributedString, blockRanges: [Int: NSRange])
    case image(src: String, alt: String, blockIndex: Int)

    public var isText: Bool {
        if case .text = self { return true }
        return false
    }

    public func contains(blockIndex: Int) -> Bool {
        switch self {
        case .text(_, let ranges):
            return ranges[blockIndex] != nil
        case .image(_, _, let idx):
            return idx == blockIndex
        }
    }

    public func highlightRange(for blockIndex: Int?) -> NSRange? {
        guard let blockIndex else { return nil }
        if case .text(_, let ranges) = self {
            return ranges[blockIndex]
        }
        return nil
    }
}

/// 分页结果模型
public struct PaginatedChapter {
    public let chapterURL: String
    public let pages: [ReaderPageContent]

    public var pageCount: Int { max(1, pages.count) }

    public func pageIndex(containingBlock blockIndex: Int) -> Int? {
        pages.firstIndex { $0.contains(blockIndex: blockIndex) }
    }
}

/// 基于 CoreText (CTFramesetter) 的精准中文排版分页引擎
/// 保证绝不截断半行，并保留每个段落块在单页内的 NSRange 供听书实时高亮。
public enum ChapterPaginator {
    public static func paginate(
        chapter: NovelChapter,
        pageSize: CGSize,
        settings: ReaderSettings,
        theme: ReaderTheme,
        converter: ChineseConverter = .shared
    ) -> PaginatedChapter {
        let safeWidth = max(120, pageSize.width)
        let safeHeight = max(120, pageSize.height)
        let bounds = CGRect(x: 0, y: 0, width: safeWidth, height: safeHeight)

        let mode = settings.convertMode
        let convertQuotes = settings.convertQuotes
        let titleText = converter.convert(chapter.title, mode: mode, convertQuotes: convertQuotes)

        let titleSize = CGFloat(settings.fontSize * 1.24)
        let bodySize = CGFloat(settings.fontSize)
        let lineHeightMultiple = CGFloat(settings.lineHeight)
        let paraSpacing = CGFloat(settings.fontSize * settings.paragraphSpacing)
        let firstLineIndent: CGFloat = settings.textIndent ? bodySize * 2.0 : 0

        let titleFont = settings.fontFamily.uiFont(size: titleSize, bold: true)
        let metaFont = UIFont.systemFont(ofSize: 12, weight: .medium)
        let bodyFont = settings.fontFamily.uiFont(size: bodySize, bold: settings.fontBold)
        let kern = CGFloat(max(0, min(2.5, settings.letterSpacing)))

        let titlePara = NSMutableParagraphStyle()
        titlePara.lineHeightMultiple = 1.38
        titlePara.paragraphSpacing = 8
        titlePara.lineBreakMode = .byWordWrapping

        let metaPara = NSMutableParagraphStyle()
        metaPara.paragraphSpacing = CGFloat(settings.fontSize * 1.05)

        let bodyPara = NSMutableParagraphStyle()
        bodyPara.lineHeightMultiple = lineHeightMultiple
        bodyPara.paragraphSpacing = paraSpacing
        bodyPara.firstLineHeadIndent = firstLineIndent
        bodyPara.alignment = .justified
        bodyPara.lineBreakMode = .byCharWrapping

        var pages: [ReaderPageContent] = []
        let buffer = NSMutableAttributedString()
        var globalBlockRanges: [(blockIndex: Int, range: NSRange)] = []

        func flushTextBuffer() {
            guard buffer.length > 0 else { return }
            let framesetter = CTFramesetterCreateWithAttributedString(buffer as CFAttributedString)
            let path = CGPath(rect: bounds, transform: nil)
            let totalLength = buffer.length
            var location = 0

            while location < totalLength {
                let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: location, length: 0), path, nil)
                let visible = CTFrameGetVisibleStringRange(frame)
                if visible.length <= 0 {
                    break
                }
                let pageRange = NSRange(location: visible.location, length: visible.length)
                let slice = buffer.attributedSubstring(from: pageRange)

                var localRanges: [Int: NSRange] = [:]
                for entry in globalBlockRanges {
                    let intersection = NSIntersectionRange(pageRange, entry.range)
                    if intersection.length > 0 {
                        localRanges[entry.blockIndex] = NSRange(
                            location: intersection.location - pageRange.location,
                            length: intersection.length
                        )
                    }
                }
                pages.append(.text(attributedText: slice, blockRanges: localRanges))
                location += visible.length
            }

            buffer.setAttributedString(NSAttributedString())
            globalBlockRanges.removeAll(keepingCapacity: true)
        }

        // 章节标题 + 元信息头
        buffer.append(NSAttributedString(string: "\(titleText)\n", attributes: [
            .font: titleFont,
            .foregroundColor: theme.uiTitleColor,
            .paragraphStyle: titlePara,
        ]))

        var metaParts = [mode.badgeLabel, "\(chapter.blocks.count) 段"]
        if chapter.stitchedPages > 1 {
            metaParts.append("已合并 \(chapter.stitchedPages) 页")
        }
        buffer.append(NSAttributedString(string: "\(metaParts.joined(separator: "  ·  "))\n", attributes: [
            .font: metaFont,
            .foregroundColor: theme.uiMutedColor,
            .paragraphStyle: metaPara,
        ]))

        // 逐块追加正文或切出插图页
        for (idx, block) in chapter.blocks.enumerated() {
            switch block {
            case .text(let raw):
                let converted = converter.convert(raw, mode: mode, convertQuotes: convertQuotes)
                let start = buffer.length
                let line = idx == chapter.blocks.count - 1 ? converted : "\(converted)\n"
                buffer.append(NSAttributedString(string: line, attributes: [
                    .font: bodyFont,
                    .foregroundColor: theme.uiTextColor,
                    .paragraphStyle: bodyPara,
                    .kern: kern,
                ]))
                let highlightLen = (converted as NSString).length
                if highlightLen > 0 {
                    globalBlockRanges.append((blockIndex: idx, range: NSRange(location: start, length: highlightLen)))
                }
            case .image(let src, let alt):
                flushTextBuffer()
                let convertedAlt = converter.convert(alt, mode: mode, convertQuotes: convertQuotes)
                pages.append(.image(src: src, alt: convertedAlt, blockIndex: idx))
            }
        }

        flushTextBuffer()

        if pages.isEmpty {
            let empty = NSAttributedString(string: titleText, attributes: [
                .font: titleFont,
                .foregroundColor: theme.uiTitleColor,
            ])
            pages.append(.text(attributedText: empty, blockRanges: [:]))
        }

        return PaginatedChapter(chapterURL: chapter.url, pages: pages)
    }
}
