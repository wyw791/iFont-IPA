import SwiftUI
import UniformTypeIdentifiers

/// 字体文件类型（ttf/otf/ttc/otc + 通用字体类型）。
enum FontFileTypes {
    static var all: [UTType] {
        var types: [UTType] = [.font]
        for ext in ["ttf", "otf", "ttc", "otc"] {
            if let t = UTType(filenameExtension: ext) { types.append(t) }
        }
        return types
    }
}

extension View {
    /// 挂载字体文件选择器，选中后导入字体库。
    func fontImporter(isPresented: Binding<Bool>, appState: AppState) -> some View {
        fileImporter(isPresented: isPresented,
                     allowedContentTypes: FontFileTypes.all,
                     allowsMultipleSelection: false) { result in
            switch result {
            case .success(let urls):
                if let url = urls.first {
                    appState.importFont(from: url)
                }
            case .failure(let error):
                appState.errorMessage = "选择文件失败：\(error.localizedDescription)"
            }
        }
    }
}

/// 字体库横向选择条（已导入字体 + 导入按钮）。
struct FontLibraryBar: View {
    let theme: AppTheme
    @EnvironmentObject var appState: AppState
    @Binding var showImporter: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("字体库").font(.caption.bold()).foregroundStyle(theme.muted)
                Spacer()
                Button {
                    showImporter = true
                } label: {
                    Label("导入字体", systemImage: "plus.circle.fill")
                        .font(.subheadline.bold())
                        .foregroundStyle(theme.accent)
                }
            }
            if appState.entries.isEmpty {
                Button {
                    showImporter = true
                } label: {
                    VStack(spacing: 6) {
                        Image(systemName: "doc.badge.plus")
                            .font(.title2).foregroundStyle(theme.accent)
                        Text("选择字体文件（TTF / OTF / TTC）")
                            .font(.subheadline).foregroundStyle(theme.text)
                        Text("导入后保存在字体库，重启 App 还在")
                            .font(.caption).foregroundStyle(theme.muted)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 18)
                    .background(theme.surface2, in: RoundedRectangle(cornerRadius: 16))
                    .overlay(RoundedRectangle(cornerRadius: 16)
                        .stroke(theme.line, style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
                }
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(appState.entries) { entry in
                            entryChip(entry)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
        .padding(16)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 20))
    }

    private func entryChip(_ entry: FontEntry) -> some View {
        let selected = appState.selectedID == entry.id
        return Button {
            appState.select(id: entry.id)
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(entry.displayName)
                    .font(.subheadline.bold())
                    .foregroundStyle(selected ? theme.onAccent : theme.text)
                    .lineLimit(1)
                Text("\(entry.weightLabel) · \(entry.numGlyphs) 字形")
                    .font(.caption2)
                    .foregroundStyle(selected ? theme.onAccent.opacity(0.85) : theme.muted)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(selected ? theme.accent : theme.surface2,
                        in: RoundedRectangle(cornerRadius: 14))
        }
        .contextMenu {
            Button(role: .destructive) {
                appState.delete(id: entry.id)
            } label: {
                Label("从字体库删除", systemImage: "trash")
            }
        }
    }
}
