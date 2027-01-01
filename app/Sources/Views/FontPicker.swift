import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// 导入类型：字体文件 + zip 字体包 + 文件夹（合并 FontLens 导入能力）。
/// 含 .data 兜底未知扩展名，实际按文件头魔数识别，不依赖扩展名；
/// 不用 .item（public.item 与 .folder 混选时证书版选择器点「打开」
/// 可能无回调），rar/7z 也允许选中，导入时给出明确诊断而非没反应。
enum FontFileTypes {
    static var all: [UTType] {
        var types: [UTType] = [.font, .zip, .archive, .data, .folder]
        for ext in ["ttf", "otf", "ttc", "otc", "woff", "woff2",
                    "rar", "7z"] {
            if let t = UTType(filenameExtension: ext) { types.append(t) }
        }
        return types
    }
}

extension View {
    /// 挂载字体文件选择器，选中后导入字体库。
    /// 弃用 SwiftUI fileImporter（证书版沙盒下选文件点「打开」无回调），
    /// 改 UIKit UIDocumentPickerViewController + asCopy：系统把选中文件
    /// 拷贝进 App 沙盒再回调，绕开 security-scoped 授权问题。
    func fontImporter(isPresented: Binding<Bool>, appState: AppState) -> some View {
        sheet(isPresented: isPresented) {
            FontDocumentPicker(
                onPick: { urls in
                    isPresented.wrappedValue = false
                    appState.importFiles(urls, fromPickerCopy: true)
                },
                onCancel: {
                    isPresented.wrappedValue = false
                    appState.noteImportCancelled()
                })
                .ignoresSafeArea()
        }
    }
}

extension View {
    /// 识字体页从「文件」选截图。同样弃用 SwiftUI fileImporter：
    /// 证书版沙盒下选图点「打开」可能无回调，改 UIKit
    /// UIDocumentPickerViewController + asCopy，系统先把图片拷贝进
    /// App 沙盒再回调，回调里可直接读文件，无需 security-scoped 授权。
    /// 相册入口仍由 RecognizeView 的 PhotosPicker（系统 PHPicker）承担。
    func screenshotImporter(isPresented: Binding<Bool>,
                            onPick: @escaping (URL) -> Void) -> some View {
        sheet(isPresented: isPresented) {
            FontDocumentPicker(
                contentTypes: [.image, .png, .jpeg, .heic, .heif,
                               .tiff, .bmp, .gif, .webP],
                allowsMultipleSelection: false,
                onPick: { urls in
                    isPresented.wrappedValue = false
                    if let url = urls.first { onPick(url) }
                },
                onCancel: {
                    isPresented.wrappedValue = false
                })
                .ignoresSafeArea()
        }
    }
}

/// UIDocumentPickerViewController 的 SwiftUI 包装（asCopy 模式）。
struct FontDocumentPicker: UIViewControllerRepresentable {
    var contentTypes: [UTType] = FontFileTypes.all
    var allowsMultipleSelection = true
    var onPick: ([URL]) -> Void
    var onCancel: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(
            forOpeningContentTypes: contentTypes, asCopy: true)
        picker.allowsMultipleSelection = allowsMultipleSelection
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIDocumentPickerViewController,
                                context: Context) {
        context.coordinator.parent = self
    }

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        var parent: FontDocumentPicker
        init(_ parent: FontDocumentPicker) { self.parent = parent }

        func documentPicker(_ controller: UIDocumentPickerViewController,
                            didPickDocumentsAt urls: [URL]) {
            // asCopy：urls 已是沙盒内副本，可直接走导入管线。
            parent.onPick(urls)
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            parent.onCancel()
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
                    Label(appState.isImporting
                          ? (appState.importStage.isEmpty
                             ? "导入中…" : appState.importStage)
                          : "导入字体",
                          systemImage: "plus.circle.fill")
                        .font(.subheadline.bold())
                        .foregroundStyle(theme.accent)
                        .lineLimit(1)
                }
                .disabled(appState.isImporting)
            }
            if appState.entries.isEmpty {
                Button {
                    showImporter = true
                } label: {
                    VStack(spacing: 6) {
                        Image(systemName: "doc.badge.plus")
                            .font(.title2).foregroundStyle(theme.accent)
                        Text("选择字体 / zip 字体包 / 文件夹")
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
                let id = entry.id
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                    appState.delete(id: id)
                }
            } label: {
                Label("从字体库删除", systemImage: "trash")
            }
        }
    }
}
