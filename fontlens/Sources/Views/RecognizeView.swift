import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

struct RecognizeView: View {
    @EnvironmentObject var store: FontStore
    @State private var photoItem: PhotosPickerItem? = nil
    @State private var showImageImporter = false
    @State private var screenshot: UIImage? = nil
    @State private var lines: [OCRLine] = []
    @State private var candidates: [MatchCandidate] = []
    @State private var working = false
    @State private var status: String? = nil

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("导入一张截图，在字体库里找出最像的字体。识别范围 = 字体库，库里字体越多越准。")
                        .font(.subheadline).foregroundStyle(.secondary)
                    if store.entries.isEmpty {
                        Label("字体库为空：先到「字体库」导入字体包，再回来识别。",
                              systemImage: "exclamationmark.triangle")
                            .font(.subheadline).foregroundStyle(.orange)
                    }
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
                    if working {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("识别中…").foregroundStyle(.secondary)
                        }
                    }
                    if let status = status {
                        Text(status).font(.subheadline).foregroundStyle(.secondary)
                    }
                    if let shot = screenshot {
                        Image(uiImage: shot)
                            .resizable().scaledToFit()
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .frame(maxHeight: 320)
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
            .fileImporter(isPresented: $showImageImporter,
                          allowedContentTypes: [.image],
                          allowsMultipleSelection: false) { result in
                if case .success(let urls) = result, let url = urls.first {
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    if let data = try? Data(contentsOf: url),
                       let image = UIImage(data: data) {
                        analyze(image)
                    }
                }
            }
            .onChange(of: photoItem) { item in
                guard let item = item else { return }
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self),
                       let image = UIImage(data: data) {
                        await MainActor.run { analyze(image) }
                    }
                }
            }
        }
    }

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
            Text("最像的字体 Top \(candidates.count)").font(.headline)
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

    private func analyze(_ image: UIImage) {
        let normalized = Recognizer.normalized(image)
        screenshot = normalized
        lines = []
        candidates = []
        status = nil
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
                    status = "没识别到文字，换一张文字清晰的截图试试。"
                } else if storeRef.entries.isEmpty {
                    status = "已提取截图文字。字体库为空，导入字体包后重新识别即可比对。"
                } else if let top = found.first, top.score < 0.30 {
                    status = "未匹配：截图字体与字体库里的字体都不像，可能不在库中。"
                } else {
                    status = nil
                }
            }
        }
    }
}
