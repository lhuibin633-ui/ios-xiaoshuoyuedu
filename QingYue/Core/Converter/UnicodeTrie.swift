import Foundation

/// 基于 Unicode 码点（UInt32）的高性能前缀树，
/// 完整兼容 CJK 扩展 B-G 区非 BMP 字符，匹配逻辑与原 converter.js 完全一致。
public final class UnicodeTrie {
    private final class Node {
        var children: [UInt32: Node] = [:]
        var value: String?
    }

    private let root = Node()

    public init() {}

    public init(dictGroup: [String]) {
        loadDictGroup(dictGroup)
    }

    public func addWord(source: String, target: String) {
        var current = root
        for scalar in source.unicodeScalars {
            let codePoint = scalar.value
            if let next = current.children[codePoint] {
                current = next
            } else {
                let created = Node()
                current.children[codePoint] = created
                current = created
            }
        }
        current.value = target
    }

    public func loadDict(_ serialized: String) {
        guard !serialized.isEmpty else { return }
        for entry in serialized.split(separator: "|", omittingEmptySubsequences: true) {
            guard let spaceIndex = entry.firstIndex(of: " "), spaceIndex > entry.startIndex else {
                continue
            }
            let source = String(entry[..<spaceIndex])
            let valueStart = entry.index(after: spaceIndex)
            let target = String(entry[valueStart...])
            addWord(source: source, target: target)
        }
    }

    /// 列表中靠前的词典优先级更高：倒序加载使高优先级词条覆盖低优先级词条
    public func loadDictGroup(_ group: [String]) {
        for dict in group.reversed() {
            loadDict(dict)
        }
    }

    private func matchPrefix(scalars: [Unicode.Scalar], start: Int) -> (end: Int, value: String)? {
        let count = scalars.count
        var current = root
        var bestEnd = 0
        var bestValue: String?
        var idx = start

        while idx < count {
            let codePoint = scalars[idx].value
            guard let next = current.children[codePoint] else { break }
            idx += 1
            current = next
            if let val = current.value {
                bestEnd = idx
                bestValue = val
            }
        }

        if bestEnd > 0, let value = bestValue {
            return (bestEnd, value)
        }
        return nil
    }

    /// 正向最长匹配切分（用于保护 OpenCC TSPhrases 词组边界）
    public func segment(_ text: String) -> [String] {
        guard !text.isEmpty else { return [] }
        let scalars = Array(text.unicodeScalars)
        let count = scalars.count
        var output: [String] = []
        var rawStart = -1
        var idx = 0

        while idx < count {
            if let matched = matchPrefix(scalars: scalars, start: idx) {
                if rawStart != -1 {
                    output.append(makeString(from: scalars[rawStart..<idx]))
                    rawStart = -1
                }
                output.append(makeString(from: scalars[idx..<matched.end]))
                idx = matched.end
            } else {
                if rawStart == -1 { rawStart = idx }
                idx += 1
            }
        }

        if rawStart != -1 {
            output.append(makeString(from: scalars[rawStart..<count]))
        }
        return output
    }

    /// 正向最长匹配替换
    public func convert(_ text: String) -> String {
        guard !text.isEmpty else { return text }
        let scalars = Array(text.unicodeScalars)
        let count = scalars.count
        var result = String()
        result.reserveCapacity(text.utf8.count)
        var rawStart = -1
        var idx = 0

        while idx < count {
            if let matched = matchPrefix(scalars: scalars, start: idx) {
                if rawStart != -1 {
                    appendScalars(scalars[rawStart..<idx], to: &result)
                    rawStart = -1
                }
                result.append(matched.value)
                idx = matched.end
            } else {
                if rawStart == -1 { rawStart = idx }
                idx += 1
            }
        }

        if rawStart != -1 {
            appendScalars(scalars[rawStart..<count], to: &result)
        }
        return result
    }

    @inline(__always)
    private func makeString(from slice: ArraySlice<Unicode.Scalar>) -> String {
        var view = String.UnicodeScalarView()
        view.reserveCapacity(slice.count)
        view.append(contentsOf: slice)
        return String(view)
    }

    @inline(__always)
    private func appendScalars(_ slice: ArraySlice<Unicode.Scalar>, to target: inout String) {
        target.unicodeScalars.append(contentsOf: slice)
    }
}
