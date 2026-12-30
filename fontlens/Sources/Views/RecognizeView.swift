import SwiftUI
import PhotosUI

struct RecognizeView: View {
    @EnvironmentObject var store: FontStore
    @State private var photoItem: PhotosPickerItem? = nil
    @State private var showImageImporter = false
    @State private var screenshot: UIImage? = nil
    @State private var lines: [OCRLine] = []
    @State private var candidates: [MatchCandidate] = []
    @State private var working = false
    @State private var status: String? = nil

    // AI 识别设置（仅存本机 UserDefaults）
    @AppStorage("ai.baseURL") private var aiBaseURL = "https://api.openai.com/v1"
    @AppStorage("ai.apiKey") private var aiAPIKey = ""
    @AppStorage("ai.model") private var aiModel = "gpt-4o-mini"
    @State private var aiWorking = false
    @State private var aiResult: String? = nil
    @State private var aiError: String? = nil
    @State private var aiDiagnostic: String? = nil
    @State private var testWorking = false
    @State private var testResult: String? = nil
    @State private var testDiagnostic: String? = nil

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("导入一张截图，AI 直接识别图中文字是什么字体。也可以用字体库做离线比对（次要功能）。")
                        .font(.subheadline).foregroundStyle(.secondary)
                    aiSettings
                    HStack(spacing: 12) {
                        PhotosPicker(selection: $photoItem, matching: .images) {
                            Label("从相册选截图", systemImage: "photo")
                                .frame(maxWidth: .infinity).padding(.vertical, 12)
                                .background(Color.accentColor.opacity(0.15),
                                            in: RoundedRectangle(cornerRadius: 12))
                        }
                        Button {
                            showImageImporter = true
                        } label: {
                            Label("从文件导入", systemImage: "folder")
                                .frame(maxWidth: .infinity).padding(.vertical, 12)
                                .background(Color.accentColor.opacity(0.15),
                                            in: RoundedRectangle(cornerRadius: 12))
                        }
                    }
                    if let shot = screenshot {
                        Image(uiImage: shot)
                            .resizable().scaledToFit()
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .frame(maxHeight: 320)
                        aiSection
                    }
                    if working {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("离线比对中…").foregroundStyle(.secondary)
                        }
                    }
                    if let status = status {
                        Text(status).font(.subheadline).foregroundStyle(.secondary)
                    }
                    if !lines.isEmpty {
                        ocrSection
                    }
                    if !candidates.isEmpty {
                        candidateSection
                    }
                }
                .padding(16)
            }
            .navigationTitle("识字体")
            // 从文件选截图走 UIKit UIDocumentPicker + asCopy（见
            // FontPicker.screenshotImporter），不用 SwiftUI fileImporter，
            // 避免证书版选图点「打开」无回调。
            .screenshotImporter(isPresented: $showImageImporter) { url in
                loadScreenshot(from: url)
            }
            .onChange(of: photoItem) { item in
                guard let item = item else { return }
                Task {
                    let data = try? await item.loadTransferable(type: Data.self)
                    await MainActor.run {
                        // 清空选择，同一张截图下次还能再选。
                        photoItem = nil
                        if let data = data, let image = UIImage(data: data) {
                            analyze(image)
                        } else {
                            status = "相册截图读取失败，请换一张或改用「从文件导入」。"
                        }
                    }
                }
            }
        }
    }

    /// asCopy 回调的 URL 已在沙盒内，直接读图；失败给出明确提示，
    /// 不再像旧 fileImporter 那样静默无反应。
    private func loadScreenshot(from url: URL) {
        do {
            let data = try Data(contentsOf: url)
            guard let image = UIImage(data: data) else {
                status = "所选文件不是可识别的图片（\(url.lastPathComponent)），请换一张截图。"
                return
            }
            // 等选择器 sheet 收起后再进入识别，避免状态更新与关闭动画打架。
            DispatchQueue.main.async { analyze(image) }
        } catch {
            status = "截图读取失败：\(error.localizedDescription)"
        }
    }

    // MARK: AI 识别

    private var aiSettings: some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 10) {
                labeledField("Base URL", text: $aiBaseURL,
                             placeholder: "https://api.openai.com/v1")
                VStack(alignment: .leading, spacing: 4) {
                    Text("API Key").font(.caption).foregroundStyle(.secondary)
                    SecureField("sk-…（仅存本机）", text: $aiAPIKey)
                        .textFieldStyle(.roundedBorder)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                }
                labeledField("模型", text: $aiModel, placeholder: "gpt-4o-mini")
                Text("支持任意 OpenAI 兼容接口（需视觉模型）；模型名含 claude 时自动改走 Anthropic Messages 格式。Key 只保存在本机，不会上传到除你填写的接口外的任何地方。")
                    .font(.caption2).foregroundStyle(.secondary)
                Button {
                    runTest()
                } label: {
                    HStack(spacing: 8) {
                        if testWorking { ProgressView() }
                        Label(testWorking ? "测试中…" : "测试连接",
                              systemImage: "antenna.radiowaves.left.and.right")
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 10)
                    .background(Color.accentColor.opacity(0.15),
                                in: RoundedRectangle(cornerRadius: 10))
                }
                .disabled(testWorking)
                if let testResult = testResult {
                    Text(testResult)
                        .font(.subheadline)
                        .textSelection(.enabled)
                }
                if let testDiagnostic = testDiagnostic {
                    diagnosticGroup(testDiagnostic)
                }
            }
            .padding(.top, 8)
        } label: {
            Label("AI 设置", systemImage: "gearshape")
                .font(.subheadline.bold())
        }
        .padding(12)
        .background(Color(.secondarySystemBackground),
                    in: RoundedRectangle(cornerRadius: 14))
    }

    private func labeledField(_ title: String, text: Binding<String>,
                              placeholder: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            TextField(placeholder, text: text)
                .textFieldStyle(.roundedBorder)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .keyboardType(.URL)
        }
    }

    private var aiSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                runAI()
            } label: {
                HStack(spacing: 8) {
                    if aiWorking { ProgressView() }
                    Label(aiWorking ? "AI 识别中…" : "AI 识别字体",
                          systemImage: "sparkles")
                        .font(.headline)
                }
                .frame(maxWidth: .infinity).padding(.vertical, 12)
                .background(Color.accentColor.opacity(0.18),
                            in: RoundedRectangle(cornerRadius: 12))
            }
            .disabled(aiWorking)
            if let aiError = aiError {
                Label(aiError, systemImage: "exclamationmark.triangle")
                    .font(.subheadline).foregroundStyle(.orange)
            }
            if let aiResult = aiResult {
                VStack(alignment: .leading, spacing: 6) {
                    Text("AI 识别结果").font(.headline)
                    Text(markdownAttributed(aiResult))
                        .font(.body)
                        .textSelection(.enabled)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(Color(.secondarySystemBackground),
                            in: RoundedRectangle(cornerRadius: 14))
            }
            if let aiDiagnostic = aiDiagnostic {
                diagnosticGroup(aiDiagnostic)
            }
        }
    }

    /// AI 结果常含 Markdown（**加粗** 等），按 Markdown 渲染避免星号原样显示；解析失败回退纯文本。
    private func markdownAttributed(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text,
                               options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(text)
    }

    /// 可展开的诊断信息（请求 URL/模型/HTTP 状态/响应前 500 字，不含 Key）。
    private func diagnosticGroup(_ text: String) -> some View {
        DisclosureGroup {
            Text(text)
                .font(.caption.monospaced())
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 6)
        } label: {
            Label("诊断信息", systemImage: "stethoscope")
                .font(.subheadline).foregroundStyle(.secondary)
        }
    }

    private func runTest() {
        testWorking = true
        testResult = nil
        testDiagnostic = nil
        let base = aiBaseURL
        let key = aiAPIKey
        let model = aiModel
        Task {
            let outcome = await AIFontRecognizer.testConnection(
                baseURL: base, apiKey: key, model: model)
            await MainActor.run {
                testResult = outcome.text ?? outcome.error
                testDiagnostic = outcome.diagnostic
                testWorking = false
            }
        }
    }

    private func runAI() {
        guard let shot = screenshot else { return }
        aiWorking = true
        aiError = nil
        aiResult = nil
        aiDiagnostic = nil
        let base = aiBaseURL
        let key = aiAPIKey
        let model = aiModel
        Task {
            let outcome = await AIFontRecognizer.recognize(
                image: shot, baseURL: base, apiKey: key, model: model)
            await MainActor.run {
                aiResult = outcome.text
                aiError = outcome.error
                aiDiagnostic = outcome.diagnostic
                aiWorking = false
            }
        }
    }

    // MARK: 离线比对（字体库，次要功能）

    private var ocrSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("截图文字 (OCR)").font(.headline)
            ForEach(Array(lines.enumerated()), id: \.offset) { pair in
                HStack(spacing: 10) {
                    Image(uiImage: pair.element.crop)
                        .resizable().scaledToFit()
                        .frame(height: 28)
                        .background(Color(.secondarySystemBackground),
                                    in: RoundedRectangle(cornerRadius: 6))
                    Text(pair.element.text)
                        .font(.subheadline).lineLimit(1)
                }
            }
        }
    }

    private var candidateSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("离线比对（字体库）Top \(candidates.count)").font(.headline)
            Text("把截图文字与已导入字体逐一渲染比对，仅供参考；字体不在库里时比对不准，请以 AI 识别为准。")
                .font(.caption).foregroundStyle(.secondary)
            ForEach(Array(candidates.enumerated()), id: \.offset) { pair in
                let candidate = pair.element
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("\(pair.offset + 1). \(candidate.entry.displayName)")
                            .font(.body.bold()).lineLimit(1)
                        Spacer()
                        Text(String(format: "%.0f%%", candidate.score * 100))
                            .font(.body.bold().monospacedDigit())
                            .foregroundStyle(candidate.score >= 0.45 ? .green : .orange)
                    }
                    Text("\(candidate.entry.family) · \(candidate.entry.subfamily) · 字重 \(candidate.entry.weight)")
                        .font(.caption).foregroundStyle(.secondary)
                    if let first = lines.first {
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("截图").font(.caption2).foregroundStyle(.secondary)
                                Image(uiImage: first.crop)
                                    .resizable().scaledToFit().frame(height: 34)
                            }
                            if let render = candidate.renderImage {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("该字体渲染").font(.caption2).foregroundStyle(.secondary)
                                    Image(uiImage: render)
                                        .resizable().scaledToFit().frame(height: 34)
                                }
                            }
                        }
                    }
                }
                .padding(12)
                .background(Color(.secondarySystemBackground),
                            in: RoundedRectangle(cornerRadius: 14))
            }
        }
    }

    /// 导入截图后跑 OCR + 离线比对；OCR 没识别到文字不阻断 AI 识别。
    private func analyze(_ image: UIImage) {
        let normalized = Recognizer.normalized(image)
        screenshot = normalized
        lines = []
        candidates = []
        status = nil
        aiResult = nil
        aiError = nil
        aiDiagnostic = nil
        working = true
        let storeRef = store
        DispatchQueue.global(qos: .userInitiated).async {
            let foundLines = Recognizer.ocrLines(in: normalized)
            var found: [MatchCandidate] = []
            if !foundLines.isEmpty && !storeRef.entries.isEmpty {
                found = Recognizer.match(lines: foundLines, store: storeRef)
            }
            DispatchQueue.main.async {
                lines = foundLines
                candidates = found
                working = false
                if foundLines.isEmpty {
                    status = "离线 OCR 没提取到文字（不影响上方 AI 识别）。"
                } else if storeRef.entries.isEmpty {
                    status = "字体库为空，离线比对跳过；AI 识别不受影响。"
                } else if let top = found.first, top.score < 0.30 {
                    status = "离线比对未匹配：截图字体可能不在字体库中，请看 AI 识别结果。"
                } else {
                    status = nil
                }
            }
        }
    }
}
