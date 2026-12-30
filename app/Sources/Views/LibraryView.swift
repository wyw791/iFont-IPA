import SwiftUI
import CoreText

/// 字体库页（合并 FontLens 导入 + iFont 字体库，统一一套）：
/// 导入字体文件 / zip 字体包 / 整个文件夹，列表带字形预览大字，
/// 点选后预览与转换共用当前选中字体。
struct LibraryView: View {
    let theme: AppTheme
    @Binding var selectedTab: Int
    @EnvironmentObject var appState: AppState
    @State private var showImporter = false
    @State private var searchText = ""

    private var filtered: [FontEntry] {
        guard !searchText.isEmpty else { return appState.entries }
        return appState.entries.filter {
            $0.displayName.localizedCaseInsensitiveContains(searchText)
                || $0.family.localizedCaseInsensitiveContains(searchText)
                || $0.originalName.localizedCaseInsensitiveContains(searchText)
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    importCard
                    if let message = appState.importMessage {
                        Label(message, systemImage: "info.circle")
                            .font(.footnote).foregroundStyle(theme.muted)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                            .background(theme.surface,
                                        in: RoundedRectangle(cornerRadius: 14))
                    }
                    if appState.entries.isEmpty {
                        emptyState
                    } else {
                        Text("全部字体（\(appState.entries.count) 面）")
                            .font(.caption.bold()).foregroundStyle(theme.muted)
                        ForEach(filtered) { entry in
                            entryRow(entry)
                        }
                        if filtered.isEmpty {
                            Text("没有匹配「\(searchText)」的字体")
                                .font(.footnote).foregroundStyle(theme.muted)
                        }
                    }
                }
                .padding(16)
            }
            .background(theme.bg)
            .navigationTitle("字体库")
            .searchable(text: $searchText, prompt: "搜索字体名")
            .fontImporter(isPresented: $showImporter, appState: appState)
            .alert("提示", isPresented: Binding(
                get: { appState.errorMessage != nil },
                set: { if !$0 { appState.errorMessage = nil } })) {
                Button("好", role: .cancel) { appState.errorMessage = nil }
            } message: {
                Text(appState.errorMessage ?? "")
            }
        }
    }

    private var importCard: some View {
        Button {
            showImporter = true
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "doc.badge.plus")
                    .font(.title2).foregroundStyle(theme.accent)
                VStack(alignment: .leading, spacing: 3) {
                    Text(appState.isImporting ? "导入中…" : "导入字体")
                        .font(.headline).foregroundStyle(theme.text)
                    Text("字体文件 / zip 字体包 / 整个文件夹，自动识别入库")
                        .font(.caption).foregroundStyle(theme.muted)
                }
                Spacer()
                if appState.isImporting {
                    ProgressView()
                } else {
                    Image(systemName: "chevron.right")
                        .font(.caption.bold()).foregroundStyle(theme.muted)
                }
            }
            .padding(16)
            .background(theme.surface, in: RoundedRectangle(cornerRadius: 20))
            .overlay(RoundedRectangle(cornerRadius: 20)
                .stroke(theme.line, style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
        }
        .buttonStyle(.plain)
        .disabled(appState.isImporting)
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "books.vertical")
                .font(.system(size: 44))
                .foregroundStyle(theme.accent)
            Text("字体库还是空的")
                .font(.headline).foregroundStyle(theme.text)
            Text("导入 TTF / OTF / TTC 字体、zip 字体包，\n或系统字体包解压后的整个文件夹。\n导入后可预览效果、转换导出、离线比对。")
                .font(.subheadline).foregroundStyle(theme.muted)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 36)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 24))
        .overlay(RoundedRectangle(cornerRadius: 24).stroke(theme.line))
    }

    private func entryRow(_ entry: FontEntry) -> some View {
        let selected = appState.selectedID == entry.id
        return HStack(spacing: 12) {
                glyphPreview(entry)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(entry.displayName)
                            .font(.subheadline.bold()).foregroundStyle(theme.text)
                            .lineLimit(1)
                        if selected {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.caption).foregroundStyle(theme.accent)
                        }
                    }
                    Text("\(entry.family) · \(entry.subfamily) · \(entry.weightLabel)")
                        .font(.caption).foregroundStyle(theme.muted).lineLimit(1)
                    Text("\(entry.numGlyphs) 字形 · \(entry.outlineType)\(entry.isVariable ? "（可变）" : "") · \(entry.sizeText)\(entry.faceCount > 1 ? " · 面 \(entry.faceIndexValue + 1)/\(entry.faceCount)" : "")")
                        .font(.caption2).foregroundStyle(theme.muted).lineLimit(1)
                }
                Spacer(minLength: 0)
                VStack(spacing: 8) {
                    Button {
                        appState.select(id: entry.id)
                        selectedTab = 2
                    } label: {
                        Image(systemName: "eye")
                            .foregroundStyle(theme.accent)
                    }
                    Button {
                        appState.select(id: entry.id)
                        selectedTab = 3
                    } label: {
                        Image(systemName: "arrow.left.arrow.right")
                            .foregroundStyle(theme.accent2)
                    }
                }
                .font(.subheadline)
            }
            .padding(14)
            .background(theme.surface, in: RoundedRectangle(cornerRadius: 18))
            .overlay(RoundedRectangle(cornerRadius: 18)
                .stroke(selected ? theme.accent : theme.line,
                        lineWidth: selected ? 1.5 : 1))
            .shadow(color: .black.opacity(0.05), radius: 6, x: 0, y: 3)
        .contentShape(RoundedRectangle(cornerRadius: 18))
        .onTapGesture { appState.select(id: entry.id) }
        .contextMenu {
            Button {
                appState.select(id: entry.id)
                selectedTab = 2
            } label: {
                Label("预览效果", systemImage: "eye")
            }
            Button {
                appState.select(id: entry.id)
                selectedTab = 3
            } label: {
                Label("转换导出", systemImage: "arrow.left.arrow.right")
            }
            Button(role: .destructive) {
                appState.delete(id: entry.id)
            } label: {
                Label("从字体库删除", systemImage: "trash")
            }
        }
    }

    /// 字形预览大字：用该字体真实渲染「永」字（FontRender 单面提取）。
    private func glyphPreview(_ entry: FontEntry) -> some View {
        Text("永")
            .font(glyphFont(entry))
            .foregroundStyle(theme.text)
            .frame(width: 52, height: 52)
            .background(theme.surface2, in: RoundedRectangle(cornerRadius: 14))
    }

    private func glyphFont(_ entry: FontEntry) -> Font {
        if let ct = FontRender.ctFont(entry: entry,
                                      fileURL: appState.fileURL(for: entry),
                                      size: 30) {
            return Font(ct)
        }
        return .system(size: 30)
    }
}
