import Foundation
import UIKit

/// AI 视觉识字体：把截图发给 OpenAI 兼容的视觉模型，直接问字体名字。
/// Base URL / API Key / 模型名由用户在识字体页填写，仅存本机 UserDefaults。
enum AIFontRecognizer {

    enum AIError: LocalizedError {
        case missingKey
        case badURL(String)
        case http(Int, String)
        case badResponse(String)
        case imageEncodeFailed

        var errorDescription: String? {
            switch self {
            case .missingKey:
                return "还没填 API Key：在上方「AI 设置」里填入你的 Key 后再识别。"
            case .badURL(let s):
                return "Base URL 不合法：\(s)"
            case .http(let code, let body):
                return "接口返回 HTTP \(code)：\(body)"
            case .badResponse(let s):
                return "接口响应无法解析：\(s)"
            case .imageEncodeFailed:
                return "截图压缩失败，换一张图试试。"
            }
        }
    }

    static let prompt = """
    你是字体识别专家。识别这张截图里主要文字（优先中文）使用的字体名称。
    请按以下格式回答：
    1. 最可能的字体名：（给出具体字体名，如 思源黑体、苹方、方正兰亭黑、华文楷体 等）
    2. 备选字体：（1-3 个相近候选，没有就写无）
    3. 判断依据：（笔画粗细、转角、衬线/无衬线、字形结构等特征）
    4. 置信度：（高/中/低）
    如果无法确定，明确说明不确定，不要编造不存在的字体名。
    """

    /// 识别截图字体，返回模型回答文本。
    static func recognize(image: UIImage, baseURL: String,
                          apiKey: String, model: String) async throws -> String {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { throw AIError.missingKey }
        let endpoint = try endpointURL(baseURL: baseURL)
        guard let jpeg = jpegData(image: image, maxLongEdge: 1568) else {
            throw AIError.imageEncodeFailed
        }
        let dataURI = "data:image/jpeg;base64," + jpeg.base64EncodedString()
        let body: [String: Any] = [
            "model": model.trimmingCharacters(in: .whitespacesAndNewlines),
            "messages": [[
                "role": "user",
                "content": [
                    ["type": "text", "text": prompt],
                    ["type": "image_url", "image_url": ["url": dataURI]]
                ]
            ]],
            "max_tokens": 800
        ]
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 60
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            let text = String(data: data, encoding: .utf8) ?? ""
            throw AIError.http(status, String(text.prefix(300)))
        }
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = json["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any],
              let content = message["content"] as? String,
              !content.isEmpty else {
            let text = String(data: data, encoding: .utf8) ?? ""
            throw AIError.badResponse(String(text.prefix(300)))
        }
        return content
    }

    /// Base URL 归一化：去掉末尾斜杠，补 /chat/completions（已带则不重复补）。
    static func endpointURL(baseURL: String) throws -> URL {
        var base = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while base.hasSuffix("/") { base.removeLast() }
        guard !base.isEmpty else { throw AIError.badURL(baseURL) }
        if !base.hasSuffix("/chat/completions") {
            base += "/chat/completions"
        }
        guard let url = URL(string: base),
              url.scheme == "http" || url.scheme == "https" else {
            throw AIError.badURL(baseURL)
        }
        return url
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
