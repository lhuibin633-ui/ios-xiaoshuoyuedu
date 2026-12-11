import Foundation

public enum AIProofreadError: LocalizedError, Sendable {
    case missingAPIKey
    case invalidEndpoint(String)
    case httpStatus(Int, String)
    case invalidResponse(String)
    case networkFailure(String)

    public var errorDescription: String? {
        switch self {
        case .missingAPIKey:
            return "请先在下方填写 API Key（Gemini 可在 aistudio.google.com 免费获取）"
        case .invalidEndpoint(let raw):
            return "API 地址格式无效：\(raw)"
        case .httpStatus(let code, let detail):
            return detail.isEmpty ? "AI 接口返回错误（HTTP \(code)）" : "AI 接口错误（HTTP \(code)）：\(detail)"
        case .invalidResponse(let reason):
            return "AI 返回结果解析失败：\(reason)"
        case .networkFailure(let detail):
            return detail
        }
    }
}

public struct AIProofreadResult: Sendable {
    public let chapter: NovelChapter
    public let fixedCount: Int
    public let inspectedCount: Int
}

/// 通用 AI 乱码精校服务：原生支持 Google Gemini API 与 OpenAI 兼容协议（DeepSeek / 硅基流动 / 自定义反代）
public final class AIProofreadService: @unchecked Sendable {
    public static let shared = AIProofreadService()

    private let session: URLSession

    public init(session: URLSession? = nil) {
        if let session {
            self.session = session
        } else {
            let config = URLSessionConfiguration.default
            config.timeoutIntervalForRequest = 35
            config.timeoutIntervalForResource = 60
            self.session = URLSession(configuration: config)
        }
    }

    private static let systemPrompt = """
    你是严谨的中文网络小说文本校对助手。你的唯一任务是修复文本中的乱码、错别字、和谐星号（*）、拼音代字、残留 HTML 实体（如 &nbsp;）和夹杂在句子中间的网站水印。
    严格规则：
    1. 绝对禁止改写正常文笔、扩写剧情、删减正常对话或修改人物地名。
    2. 只输出标记了 [FIX id=数字] 且确实需要修改的段落；完全正常的段落不要输出。
    3. 标记为 [CTX] 的段落仅作上下文参考，不要输出。
    4. 严格输出纯 JSON 对象，不要附加任何解释或 Markdown 文本，格式：
    {"fixes":[{"id": 段落编号, "text": "修复后的完整段落文本"}]}
    如果没有需要修改的段落，返回 {"fixes":[]}。
    """

    /// 对当前章节执行 AI 精校：
    /// - 默认仅将检测到异常的段落（附带前后各 1 段上下文）发给 AI，省流量且 100% 保护正常段落
    /// - `forceFullChapter == true` 时分批校对全章（适合肉眼发现错别字但本地未标红的情况）
    public func proofreadChapter(
        _ chapter: NovelChapter,
        settings: ReaderSettings,
        report: ChapterQualityReport,
        forceFullChapter: Bool
    ) async throws -> AIProofreadResult {
        let apiKey = settings.aiAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !apiKey.isEmpty else { throw AIProofreadError.missingAPIKey }

        let converter = ChineseConverter.shared
        var textBlocks: [(id: Int, text: String)] = []
        for (idx, block) in chapter.blocks.enumerated() {
            if case .text(let raw) = block {
                let converted = converter.convert(raw, mode: settings.convertMode, convertQuotes: settings.convertQuotes)
                if !converted.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    textBlocks.append((id: idx, text: converted))
                }
            }
        }
        guard !textBlocks.isEmpty else {
            return AIProofreadResult(chapter: chapter, fixedCount: 0, inspectedCount: 0)
        }

        let targetIDs: [Int]
        if !forceFullChapter && !report.anomalousParagraphs.isEmpty {
            targetIDs = report.anomalousParagraphs.map(\.blockIndex)
        } else {
            targetIDs = textBlocks.map(\.id)
        }
        let targetSet = Set(targetIDs)

        // 构建分批请求，每批控制在 ~2200 字以内确保速度与稳定性
        var batches: [[(id: Int, text: String, isTarget: Bool)]] = []
        var currentBatch: [(id: Int, text: String, isTarget: Bool)] = []
        var currentChars = 0
        var includedIDsInBatch = Set<Int>()

        for (pos, entry) in textBlocks.enumerated() where targetSet.contains(entry.id) {
            var localSlice: [(id: Int, text: String, isTarget: Bool)] = []
            if !forceFullChapter {
                if pos > 0 {
                    let prev = textBlocks[pos - 1]
                    if !includedIDsInBatch.contains(prev.id) {
                        localSlice.append((prev.id, prev.text, targetSet.contains(prev.id)))
                    }
                }
            }
            if !includedIDsInBatch.contains(entry.id) {
                localSlice.append((entry.id, entry.text, true))
            }
            if !forceFullChapter {
                if pos + 1 < textBlocks.count {
                    let next = textBlocks[pos + 1]
                    if !includedIDsInBatch.contains(next.id) {
                        localSlice.append((next.id, next.text, targetSet.contains(next.id)))
                    }
                }
            }

            let addedChars = localSlice.reduce(0) { $0 + $1.text.count }
            if !currentBatch.isEmpty && (currentChars + addedChars > 2200 || currentBatch.count >= 24) {
                batches.append(currentBatch)
                currentBatch = []
                currentChars = 0
                includedIDsInBatch.removeAll()
            }
            for item in localSlice {
                if !includedIDsInBatch.contains(item.id) {
                    currentBatch.append(item)
                    includedIDsInBatch.insert(item.id)
                    currentChars += item.text.count
                }
            }
        }
        if !currentBatch.isEmpty {
            batches.append(currentBatch)
        }

        // 限制单次最多 4 批（覆盖超长万字章），防止意外消耗过多额度
        let cappedBatches = Array(batches.prefix(4))
        var appliedFixes: [Int: String] = [:]
        let originalByID = Dictionary(uniqueKeysWithValues: textBlocks.map { ($0.id, $0.text) })

        for batch in cappedBatches {
            var lines: [String] = []
            for item in batch {
                if item.isTarget {
                    lines.append("[FIX id=\(item.id)] \(item.text)")
                } else {
                    lines.append("[CTX] \(item.text)")
                }
            }
            let userPrompt = "请校对以下段落中标记为 [FIX id=数字] 的内容并按 JSON 返回需要修复的段落：\n\n" + lines.joined(separator: "\n")
            let rawOutput = try await callModel(
                systemPrompt: Self.systemPrompt,
                userPrompt: userPrompt,
                settings: settings,
                expectJSON: true
            )
            let parsed = Self.parseFixesJSON(rawOutput)
            for fix in parsed {
                guard targetSet.contains(fix.id),
                      let orig = originalByID[fix.id] else { continue }
                let cleaned = fix.text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !cleaned.isEmpty, cleaned != orig else { continue }
                // 防幻觉字数护栏：避免 AI 擅自大幅扩写或删光剧情
                let maxAllowed = max(orig.count * 2 + 24, 140)
                let minAllowed = orig.count > 20 ? max(4, orig.count / 3) : 1
                guard cleaned.count <= maxAllowed && cleaned.count >= minAllowed else { continue }
                appliedFixes[fix.id] = cleaned
            }
        }

        guard !appliedFixes.isEmpty else {
            return AIProofreadResult(chapter: chapter, fixedCount: 0, inspectedCount: targetIDs.count)
        }

        var updated = chapter
        var newBlocks = chapter.blocks
        for (idx, fixedText) in appliedFixes where idx >= 0 && idx < newBlocks.count {
            newBlocks[idx] = .text(fixedText)
        }
        updated.blocks = newBlocks
        return AIProofreadResult(chapter: updated, fixedCount: appliedFixes.count, inspectedCount: targetIDs.count)
    }

    /// 测试 API Key 与网络连通性
    public func testConnection(settings: ReaderSettings) async throws -> String {
        let apiKey = settings.aiAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !apiKey.isEmpty else { throw AIProofreadError.missingAPIKey }
        let reply = try await callModel(
            systemPrompt: "你是连通性测试助手，收到消息后只回复 OK 两个字母。",
            userPrompt: "ping",
            settings: settings,
            expectJSON: false
        )
        let trimmed = reply.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "连接成功" : "连接成功（模型响应：\(trimmed.prefix(16))）"
    }

    // MARK: - 双协议网络请求（Gemini 原生 + OpenAI 兼容）

    private func callModel(
        systemPrompt: String,
        userPrompt: String,
        settings: ReaderSettings,
        expectJSON: Bool
    ) async throws -> String {
        let apiKey = settings.aiAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let rawBase = settings.aiBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = (rawBase.isEmpty ? settings.aiProvider.defaultBaseURL : rawBase)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let rawModel = settings.aiModel.trimmingCharacters(in: .whitespacesAndNewlines)
        let model = rawModel.isEmpty ? settings.aiProvider.defaultModel : rawModel

        if settings.aiProvider.isGeminiNative {
            return try await callGeminiNative(
                baseURL: base,
                model: model,
                apiKey: apiKey,
                systemPrompt: systemPrompt,
                userPrompt: userPrompt,
                expectJSON: expectJSON
            )
        } else {
            return try await callOpenAICompatible(
                baseURL: base,
                model: model,
                apiKey: apiKey,
                systemPrompt: systemPrompt,
                userPrompt: userPrompt,
                expectJSON: expectJSON
            )
        }
    }

    private func callGeminiNative(
        baseURL: String,
        model: String,
        apiKey: String,
        systemPrompt: String,
        userPrompt: String,
        expectJSON: Bool
    ) async throws -> String {
        let encodedKey = apiKey.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? apiKey
        let endpointStr = "\(baseURL)/models/\(model):generateContent?key=\(encodedKey)"
        guard let url = URL(string: endpointStr) else {
            throw AIProofreadError.invalidEndpoint(endpointStr)
        }

        var generationConfig: [String: Any] = [
            "temperature": 0.1,
        ]
        if expectJSON {
            generationConfig["responseMimeType"] = "application/json"
        }

        let payload: [String: Any] = [
            "systemInstruction": [
                "parts": [["text": systemPrompt]],
            ],
            "contents": [
                [
                    "role": "user",
                    "parts": [["text": userPrompt]],
                ],
            ],
            "generationConfig": generationConfig,
        ]

        var request = URLRequest(url: url, timeoutInterval: 35)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw AIProofreadError.networkFailure("无法连接 Gemini 接口（请检查代理/网络）：\(error.localizedDescription)")
        }

        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            let detail = extractErrorMessage(from: data)
            throw AIProofreadError.httpStatus(http.statusCode, detail)
        }

        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let candidates = root["candidates"] as? [[String: Any]],
              let first = candidates.first,
              let content = first["content"] as? [String: Any],
              let parts = content["parts"] as? [[String: Any]] else {
            throw AIProofreadError.invalidResponse("未找到 candidates 文本字段")
        }

        let joined = parts.compactMap { $0["text"] as? String }.joined()
        guard !joined.isEmpty else {
            throw AIProofreadError.invalidResponse("模型返回空文本")
        }
        return joined
    }

    private func callOpenAICompatible(
        baseURL: String,
        model: String,
        apiKey: String,
        systemPrompt: String,
        userPrompt: String,
        expectJSON: Bool
    ) async throws -> String {
        let endpointStr = baseURL.hasSuffix("/chat/completions") ? baseURL : "\(baseURL)/chat/completions"
        guard let url = URL(string: endpointStr) else {
            throw AIProofreadError.invalidEndpoint(endpointStr)
        }

        var payload: [String: Any] = [
            "model": model,
            "temperature": 0.1,
            "messages": [
                ["role": "system", "content": systemPrompt],
                ["role": "user", "content": userPrompt],
            ],
        ]
        if expectJSON {
            payload["response_format"] = ["type": "json_object"]
        }

        var request = URLRequest(url: url, timeoutInterval: 35)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw AIProofreadError.networkFailure("网络请求失败：\(error.localizedDescription)")
        }

        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            let detail = extractErrorMessage(from: data)
            throw AIProofreadError.httpStatus(http.statusCode, detail)
        }

        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = root["choices"] as? [[String: Any]],
              let first = choices.first,
              let message = first["message"] as? [String: Any],
              let content = message["content"] as? String else {
            throw AIProofreadError.invalidResponse("未找到 choices.message.content 字段")
        }
        return content
    }

    private func extractErrorMessage(from data: Data) -> String {
        if let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let err = root["error"] as? [String: Any],
           let msg = err["message"] as? String {
            return String(msg.prefix(120))
        }
        return String(decoding: data.prefix(120), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - 强健 JSON 解析（兼容 Markdown 代码块包裹）

    public static func parseFixesJSON(_ rawText: String) -> [(id: Int, text: String)] {
        var cleaned = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("```") {
            let lines = cleaned.components(separatedBy: .newlines)
            if lines.count >= 2 {
                cleaned = lines.dropFirst().dropLast(lines.last?.trimmingCharacters(in: .whitespaces).hasPrefix("```") == true ? 1 : 0).joined(separator: "\n")
            }
        }

        if let firstBrace = cleaned.firstIndex(of: "{"),
           let lastBrace = cleaned.lastIndex(of: "}"),
           firstBrace <= lastBrace {
            cleaned = String(cleaned[firstBrace...lastBrace])
        }

        guard let data = cleaned.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let fixes = root["fixes"] as? [[String: Any]] else {
            return []
        }

        var results: [(id: Int, text: String)] = []
        for entry in fixes {
            let idVal: Int?
            if let intID = entry["id"] as? Int {
                idVal = intID
            } else if let strID = entry["id"] as? String, let parsed = Int(strID) {
                idVal = parsed
            } else {
                idVal = nil
            }
            guard let id = idVal, let text = entry["text"] as? String else { continue }
            results.append((id: id, text: text))
        }
        return results
    }
}
