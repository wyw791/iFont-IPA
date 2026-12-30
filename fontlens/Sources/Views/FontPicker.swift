import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// 导入类型：字体文件 + zip 字体包 + 文件夹（与合并版 iFont 一致）。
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
    func fontImporter(isPresented: Binding<Bool>, store: FontStore) -> some View {
        sheet(isPresented: isPresented) {
            FontDocumentPicker(
                onPick: { urls in
                    isPresented.wrappedValue = false
                    store.importFiles(urls, fromPickerCopy: true)
                },
                onCancel: {
                    isPresented.wrappedValue = false
                    store.noteImportCancelled()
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
