import Foundation
import UIKit

/// AI 视觉识字体：把截图发给视觉模型，直接问字体名字。
/// Base URL / API Key / 模型名由用户在识字体页填写，仅存本机 UserDefaults。
///
/// 图片格式回退链：不少中转服务会剥掉某种图片字段，模型就会回
/// 「没有看到截图，请上传」。识别时依次尝试多种图片格式，直到响应
/// 不再是「没收到图」的表述：
/// 1. OpenAI chat/completions，image_url 对象 {url: dataURI}
/// 2. OpenAI chat/completions，image_url 直接字符串 dataURI
/// 3. Anthropic Messages（x-api-key 与 Authorization Bearer 双头）
/// 4. OpenAI Responses /responses，input_image（Base 含 /v1 时）
enum AIFontRecognizer {

    /// 一次调用的结果：成功文本或错误信息，外加可展示的诊断信息（不含 Key）。
    struct Outcome {
        var text: String? = nil
        var error: String? = nil
        var diagnostic: String = ""
    }

    static let prompt = """
    你是字体识别专家。识别这张截图里主要文字（优先中文）使用的字体名称。
    严禁只回答「无法识别」「看不出来」之类的话。即使不确定，也必须给出最佳猜测。
    请按以下顺序回答：
    1. 笔画特征：先描述图中文字的特征——衬线还是无衬线、是否圆体/手写体/书法体、笔画粗细与粗细对比、转角是圆润还是锐利、有无笔锋、字面大小与重心等。
    2. 最可能的 3 个中文字体候选（按可能性从高到低排序）：每个候选写字体名 + 为什么像（对应上面哪些特征）+ 置信度（高/中/低或百分比）。候选应是真实存在的中文字体，如苹方、思源黑体、思源宋体、方正兰亭黑、华文楷体、微软雅黑、造字工房、站酷、汉仪、方正、文鼎等字库的具体字体；不要编造不存在的字体名。
    3. 若图中明显有多处不同字体（如标题与正文不同），分别指出每处的位置和各自最可能的字体。
    最后用一句话总结：最像哪一款。
    """

    /// 模型「没收到图」的典型表述，命中即换下一种图片格式重试。
    static let noImagePhrases = [
        "没有看到", "无法看到", "看不到图片", "看不到图", "看不见图片",
        "没有收到图片", "没有收到图", "未收到图片", "无法查看图片",
        "没有图片", "请上传",
        "no image", "didn't receive", "did not receive",
        "cannot see the image", "can't see the image", "please upload"
    ]

    static func looksLikeNoImage(_ text: String) -> Bool {
        let lower = text.lowercased()
        return noImagePhrases.contains { lower.contains($0) }
    }

    // MARK: 图片格式

    enum ImageFormat: CaseIterable {
        case openAIImageURLObject   // chat/completions, image_url: {url: dataURI}
        case openAIImageURLString   // chat/completions, image_url: "dataURI"
        case anthropicMessages      // /messages, image source base64, 双头
        case openAIResponses        // /responses, input_image

        var name: String {
            switch self {
            case .openAIImageURLObject: return "OpenAI image_url 对象"
            case .openAIImageURLString: return "OpenAI image_url 字符串"
            case .anthropicMessages: return "Anthropic Messages"
            case .openAIResponses: return "OpenAI Responses input_image"
            }
        }

        var pathSuffix: String {
            switch self {
            case .openAIImageURLObject, .openAIImageURLString: return "/chat/completions"
            case .anthropicMessages: return "/messages"
            case .openAIResponses: return "/responses"
            }
        }

        /// Anthropic 的 max_tokens 为必填，不能去掉重试；其余格式失败时
        /// 去掉 max_tokens / max_output_tokens 再试一次（部分兼容服务拒绝它）。
        var maxTokensRequired: Bool { self == .anthropicMessages }
    }

    // MARK: 对外接口

    /// 识别截图字体：依次尝试图片格式回退链。
    static func recognize(image: UIImage, baseURL: String,
                          apiKey: String, model: String) async -> Outcome {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let modelName = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else {
            return Outcome(error: "还没填 API Key：在上方「AI 设置」里填入你的 Key 后再识别。",
                           diagnostic: diag(url: baseURL, model: modelName,
                                            status: nil, note: "未发请求：API Key 为空",
                                            response: ""))
        }
        guard let jpeg = jpegData(image: image, maxLongEdge: 1568) else {
            return Outcome(error: "截图压缩失败，换一张图试试。",
                           diagnostic: diag(url: baseURL, model: modelName,
                                            status: nil, note: "图片压缩失败", response: ""))
        }
        guard normalizedBase(baseURL) != nil else {
            return Outcome(error: "Base URL 不合法：\(baseURL)",
                           diagnostic: diag(url: baseURL, model: modelName, status: nil,
                                            note: "URL 解析失败", response: ""))
        }

        var diagnostics: [String] = []
        var attempted: [String] = []
        var lastError: String? = nil
        let formats = ImageFormat.allCases
        for (index, format) in formats.enumerated() {
            // Responses 格式只在 Base 已含 /v1 时尝试。
            if format == .openAIResponses, !baseContainsV1(baseURL) {
                diagnostics.append("【格式 \(index + 1)/\(formats.count) \(format.name)】"
                                   + "跳过：Base URL 不含 /v1")
                continue
            }
            attempted.append(format.name)
            // 每种格式先带 max_tokens；HTTP/解析失败时去掉它重试一次。
            // 响应是「没收到图」则不再重试同格式，直接换下一种。
            for attempt in 1...2 {
                let includeMaxTokens = attempt == 1 || format.maxTokensRequired
                let outcome = await send(format: format, baseURL: baseURL,
                                         apiKey: key, model: modelName,
                                         text: prompt, jpeg: jpeg,
                                         includeMaxTokens: includeMaxTokens)
                diagnostics.append("【格式 \(index + 1)/\(formats.count) \(format.name)"
                                   + "，第 \(attempt) 次请求"
                                   + (includeMaxTokens ? "（带 max_tokens）"
                                                       : "（已去掉 max_tokens 重试）")
                                   + "】\n" + outcome.diagnostic)
                if let text = outcome.text {
                    if looksLikeNoImage(text) {
                        lastError = "模型回复没收到图片：\(String(text.prefix(120)))"
                        break  // 换下一种格式
                    }
                    let summary = "已尝试格式：\(attempted.joined(separator: " → "))"
                    return Outcome(text: text,
                                   diagnostic: summary + "\n\n"
                                       + diagnostics.joined(separator: "\n\n"))
                }
                lastError = outcome.error
                if format.maxTokensRequired { break }
            }
        }

        let triedText = attempted.isEmpty ? "无" : attempted.joined(separator: "、")
        var message = "接口未把图片传给模型（模型一直回复没看到截图）。"
            + "请换支持视觉的模型，或换一个 API 地址再试。"
            + "已尝试格式：\(triedText)。"
        if let lastError = lastError {
            message += "\n最后一次响应：\(lastError)"
        }
        return Outcome(error: message,
                       diagnostic: "已尝试格式：\(attempted.joined(separator: " → "))\n\n"
                           + diagnostics.joined(separator: "\n\n"))
    }

    /// 测试连接：发一条纯文本请求，验证 Base URL / Key / 模型是否可用。
    static func testConnection(baseURL: String, apiKey: String,
                               model: String) async -> Outcome {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let modelName = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else {
            return Outcome(error: "还没填 API Key，无法测试连接。",
                           diagnostic: diag(url: baseURL, model: modelName,
                                            status: nil, note: "未发请求：API Key 为空",
                                            response: ""))
        }
        // 纯文本测试沿用原逻辑：claude 模型走 Anthropic，其余走 OpenAI 兼容，
        // 失败时去掉 max_tokens 重试一次。
        let format: ImageFormat = modelName.lowercased().contains("claude")
            ? .anthropicMessages : .openAIImageURLObject
        var lastOutcome: Outcome? = nil
        for attempt in 1...2 {
            let includeMaxTokens = attempt == 1 || format.maxTokensRequired
            var outcome = await send(format: format, baseURL: baseURL, apiKey: key,
                                     model: modelName, text: "只回复两个字：正常",
                                     jpeg: nil, includeMaxTokens: includeMaxTokens)
            outcome.diagnostic = "【测试连接，格式 \(format.name)，第 \(attempt) 次请求"
                + (includeMaxTokens ? "（带 max_tokens）" : "（已去掉 max_tokens 重试）")
                + "】\n" + outcome.diagnostic
            if let text = outcome.text {
                outcome.text = "连接成功，模型回复：\(text)"
                return outcome
            }
            lastOutcome = outcome
            if format.maxTokensRequired { break }
        }
        return lastOutcome ?? Outcome(error: "请求失败（未知原因）",
                                      diagnostic: diag(url: baseURL, model: modelName,
                                                       status: nil, note: "无响应",
                                                       response: ""))
    }

    // MARK: 单次请求

    private static func send(format: ImageFormat, baseURL: String, apiKey: String,
                             model: String, text: String, jpeg: Data?,
                             includeMaxTokens: Bool) async -> Outcome {
        guard let endpoint = endpointURL(baseURL: baseURL, format: format) else {
            return Outcome(error: "Base URL 不合法：\(baseURL)",
                           diagnostic: diag(url: baseURL, model: model, status: nil,
                                            note: "URL 解析失败", response: ""))
        }
        let body = requestBody(format: format, model: model, text: text,
                               jpeg: jpeg, includeMaxTokens: includeMaxTokens)
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 60
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if format == .anthropicMessages {
            // 双头：官方 Anthropic 认 x-api-key，部分中转只认 Bearer。
            request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
            request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        } else {
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            let raw = String(data: data, encoding: .utf8) ?? ""
            let diagnostic = diag(url: endpoint.absoluteString, model: model,
                                  status: status, note: "格式：\(format.name)",
                                  response: raw)
            guard (200..<300).contains(status) else {
                return Outcome(error: "接口返回 HTTP \(status)：\(String(raw.prefix(300)))",
                               diagnostic: diagnostic)
            }
            guard let parsed = parseText(data: data, format: format), !parsed.isEmpty else {
                return Outcome(error: "接口响应无法解析出文本：\(String(raw.prefix(300)))",
                               diagnostic: diagnostic)
            }
            return Outcome(text: parsed, diagnostic: diagnostic)
        } catch {
            return Outcome(error: "网络请求失败：\(error.localizedDescription)",
                           diagnostic: diag(url: endpoint.absoluteString, model: model,
                                            status: nil,
                                            note: "格式：\(format.name)，错误：\(error.localizedDescription)",
                                            response: ""))
        }
    }

    private static func requestBody(format: ImageFormat, model: String, text: String,
                                    jpeg: Data?, includeMaxTokens: Bool) -> [String: Any] {
        let maxTokens = jpeg == nil ? 64 : 800
        switch format {
        case .openAIImageURLObject, .openAIImageURLString:
            var content: [[String: Any]] = [["type": "text", "text": text]]
            if let jpeg = jpeg {
                let dataURI = "data:image/jpeg;base64," + jpeg.base64EncodedString()
                if format == .openAIImageURLObject {
                    content.append(["type": "image_url", "image_url": ["url": dataURI]])
                } else {
                    content.append(["type": "image_url", "image_url": dataURI])
                }
            }
            var body: [String: Any] = [
                "model": model,
                "messages": [["role": "user", "content": content]]
            ]
            if includeMaxTokens { body["max_tokens"] = maxTokens }
            return body

        case .anthropicMessages:
            var content: [[String: Any]] = []
            if let jpeg = jpeg {
                content.append(["type": "image",
                                "source": ["type": "base64",
                                           "media_type": "image/jpeg",
                                           "data": jpeg.base64EncodedString()]])
            }
            content.append(["type": "text", "text": text])
            return [
                "model": model,
                "max_tokens": maxTokens,
                "messages": [["role": "user", "content": content]]
            ]

        case .openAIResponses:
            var content: [[String: Any]] = [["type": "input_text", "text": text]]
            if let jpeg = jpeg {
                let dataURI = "data:image/jpeg;base64," + jpeg.base64EncodedString()
                content.append(["type": "input_image", "image_url": dataURI])
            }
            var body: [String: Any] = [
                "model": model,
                "input": [["role": "user", "content": content]]
            ]
            if includeMaxTokens { body["max_output_tokens"] = maxTokens }
            return body
        }
    }

    /// 解析各格式的回答文本。
    private static func parseText(data: Data, format: ImageFormat) -> String? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return nil }
        switch format {
        case .anthropicMessages:
            // Anthropic: {content: [{type:"text", text:"..."}]}
            guard let blocks = json["content"] as? [[String: Any]] else { return nil }
            let texts = blocks.compactMap { block -> String? in
                (block["type"] as? String) == "text" ? block["text"] as? String : nil
            }
            return texts.isEmpty ? nil : texts.joined(separator: "\n")

        case .openAIResponses:
            // Responses: {output_text:"..."} 或
            // {output:[{type:"message", content:[{type:"output_text", text:"..."}]}]}
            if let outputText = json["output_text"] as? String, !outputText.isEmpty {
                return outputText
            }
            guard let output = json["output"] as? [[String: Any]] else { return nil }
            var texts: [String] = []
            for item in output {
                guard let parts = item["content"] as? [[String: Any]] else { continue }
                for part in parts {
                    if let t = part["text"] as? String, !t.isEmpty { texts.append(t) }
                }
            }
            return texts.isEmpty ? nil : texts.joined(separator: "\n")

        case .openAIImageURLObject, .openAIImageURLString:
            // OpenAI 兼容: {choices:[{message:{content:"..."}}]}
            // 部分服务 content 是分段数组，或只有 reasoning_content，一并兜底。
            guard let choices = json["choices"] as? [[String: Any]],
                  let message = choices.first?["message"] as? [String: Any]
            else { return nil }
            if let content = message["content"] as? String, !content.isEmpty {
                return content
            }
            if let parts = message["content"] as? [[String: Any]] {
                let texts = parts.compactMap { $0["text"] as? String }
                if !texts.isEmpty { return texts.joined(separator: "\n") }
            }
            if let reasoning = message["reasoning_content"] as? String, !reasoning.isEmpty {
                return reasoning
            }
            return nil
        }
    }

    // MARK: 工具

    /// 诊断信息（不含 Key）：请求 URL、模型、HTTP 状态、响应前 500 字。
    private static func diag(url: String, model: String, status: Int?,
                             note: String, response: String) -> String {
        var lines = [
            "请求 URL：\(url)",
            "模型：\(model.isEmpty ? "(空)" : model)",
            "HTTP 状态：\(status.map(String.init) ?? "无（未收到响应）")",
            note
        ]
        if !response.isEmpty {
            lines.append("响应前 500 字：\n\(String(response.prefix(500)))")
        }
        return lines.joined(separator: "\n")
    }

    /// Base URL 归一化：去掉末尾斜杠与已有的接口后缀。
    static func normalizedBase(_ baseURL: String) -> String? {
        var base = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while base.hasSuffix("/") { base.removeLast() }
        for suffix in ["/chat/completions", "/messages", "/responses"]
        where base.hasSuffix(suffix) {
            base = String(base.dropLast(suffix.count))
            while base.hasSuffix("/") { base.removeLast() }
        }
        guard !base.isEmpty,
              let url = URL(string: base),
              url.scheme == "http" || url.scheme == "https" else { return nil }
        return base
    }

    static func baseContainsV1(_ baseURL: String) -> Bool {
        guard let base = normalizedBase(baseURL) else { return false }
        return base.hasSuffix("/v1") || base.contains("/v1/")
    }

    /// 按格式拼接口地址。
    static func endpointURL(baseURL: String, format: ImageFormat) -> URL? {
        guard let base = normalizedBase(baseURL) else { return nil }
        return URL(string: base + format.pathSuffix)
    }

    /// 兼容旧调用：claude 走 Anthropic，其余走 OpenAI 兼容。
    static func endpointURL(baseURL: String, claude: Bool) -> URL? {
        endpointURL(baseURL: baseURL,
                    format: claude ? .anthropicMessages : .openAIImageURLObject)
    }

    /// 长边压到 maxLongEdge 以内后转 JPEG。
    static func jpegData(image: UIImage, maxLongEdge: CGFloat) -> Data? {
        let size = image.size
        let longEdge = max(size.width, size.height)
        var target = image
        if longEdge > maxLongEdge, longEdge > 0 {
            let scale = maxLongEdge / longEdge
            let newSize = CGSize(width: (size.width * scale).rounded(),
                                 height: (size.height * scale).rounded())
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            target = UIGraphicsImageRenderer(size: newSize, format: format).image { _ in
                image.draw(in: CGRect(origin: .zero, size: newSize))
            }
        }
        return target.jpegData(compressionQuality: 0.85)
    }
}
