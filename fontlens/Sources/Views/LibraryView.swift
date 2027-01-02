import SwiftUI

struct LibraryView: View {
    @EnvironmentObject var store: FontStore
    var goPreview: () -> Void
    @State private var showImporter = false

    var body: some View {
        NavigationStack {
            List {
                if store.entries.isEmpty {
                    Section {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("字体库是空的").font(.headline)
                            Text("导入字体文件（ttf/otf/ttc）或装满字体的 zip 压缩包，包内所有字体会被自动识别出来。识字体也在这个库里比对。")
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 6)
                    }
                }
                ForEach(store.entries) { entry in
                    Button {
                        store.selectedID = entry.id
                        goPreview()
                    } label: {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(entry.displayName)
                                    .font(.body).foregroundStyle(.primary)
                                    .lineLimit(1)
                                Text(detailLine(entry))
                                    .font(.caption).foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer()
                            if store.selectedID == entry.id {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(.tint)
                            }
                        }
                    }
                    .swipeActions(edge: .trailing) {
                        Button(role: .destructive) {
                            store.delete(entry)
                        } label: {
                            Label("删除", systemImage: "trash")
                        }
                    }
                }
                if !store.importLog.isEmpty {
                    Section {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("导入诊断（最近一次）")
                                .font(.caption2.bold()).foregroundStyle(.secondary)
                            Text(store.importLog)
                                .font(.caption2.monospaced())
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                Section {
                    Text("字体识别（FontLens）版本 \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0") · 作者：十九")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("字体库 (\(store.entries.count))")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        showImporter = true
                    } label: {
                        Label(store.isImporting
                              ? (store.importStage.isEmpty
                                 ? "导入中…" : store.importStage)
                              : "导入",
                              systemImage: "plus")
                            .lineLimit(1)
                    }
                    .disabled(store.isImporting)
                }
            }
            .fontImporter(isPresented: $showImporter, store: store)
            .alert("提示", isPresented: messageBinding) {
                Button("好", role: .cancel) { store.message = nil }
            } message: {
                Text(store.message ?? "")
            }
        }
    }

    private var messageBinding: Binding<Bool> {
        Binding(get: { store.message != nil },
                set: { if !$0 { store.message = nil } })
    }

    private func detailLine(_ entry: FontEntry) -> String {
        var parts: [String] = []
        if !entry.subfamily.isEmpty { parts.append(entry.subfamily) }
        parts.append("字重 \(entry.weight)")
        parts.append("\(entry.glyphCount) 字形")
        if entry.faceCount > 1 {
            parts.append("TTC 第 \(entry.faceIndex + 1)/\(entry.faceCount) 面")
        }
        parts.append(entry.sizeText)
        return parts.joined(separator: " · ")
    }
}
