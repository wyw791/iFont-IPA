import SwiftUI
import UIKit
import UniformTypeIdentifiers

@main
struct FontSwapApp: App {
    var body: some Scene { WindowGroup { ContentView() } }
}

struct ImportedFont: Identifiable {
    let id = UUID()
    let name: String      // PingFang.ttc / PingFangUI.ttc
    let url: URL
    let bytes: Int
}

final class Model: ObservableObject {
    @Published var targets: [FontInstallTarget] = []
    @Published var imported: [ImportedFont] = []
    @Published var backups: [FontBackup] = []
    @Published var message = ""
    @Published var busy = false

    var writableTargets: [FontInstallTarget] { targets.filter { $0.writable } }

    func refresh() {
        targets = FontInstaller.detectTargets()
        backups = FontInstaller.listBackups()
    }

    func importFile(_ url: URL) {
        busy = true
        DispatchQueue.global(qos: .userInitiated).async {
            var found: [ImportedFont] = []
            var note = ""
            let ext = url.pathExtension.lowercased()
            let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("Imported", isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            func save(name: String, data: Data) {
                guard data.count > 4, String(data: data.prefix(4), encoding: .ascii) == "ttcf" else { return }
                let dest = dir.appendingPathComponent(name)
                try? FileManager.default.removeItem(at: dest)
                if (try? data.write(to: dest)) != nil {
                    found.append(ImportedFont(name: name, url: dest, bytes: data.count))
                }
            }
            if ext == "ttc" {
                if let data = try? Data(contentsOf: url) {
                    // 按文件名归类，认不出就按当前可写目标名
                    let n = url.lastPathComponent
                    let name = FontInstaller.fontNames.contains(n) ? n : "PingFang.ttc"
                    save(name: name, data: data)
                }
            } else if ext == "zip" {
                if let data = try? Data(contentsOf: url) {
                    for e in ZipReader.entries(in: data) {
                        let base = (e.path as NSString).lastPathComponent
                        if FontInstaller.fontNames.contains(base), !e.data.isEmpty {
                            save(name: base, data: e.data)
                        }
                    }
                }
            }
            if found.isEmpty { note = "没找到 PingFang.ttc / PingFangUI.ttc，请导入转换好的 TTC 或含它的字体包 zip。" }
            DispatchQueue.main.async {
                // 同名替换旧导入
                for f in found { self.imported.removeAll { $0.name == f.name }; self.imported.append(f) }
                self.message = note.isEmpty ? "已导入 \(found.map { $0.name }.joined(separator: "、"))" : note
                self.busy = false
                self.refresh()
            }
        }
    }

    func install(_ font: ImportedFont) {
        guard let target = writableTargets.first(where: { $0.fontName == font.name }) else {
            message = "没有可写的 \(font.name) 挂载目标：先在多巴胺里挂载字体目录，并确认装的是巨魔版。"
            return
        }
        busy = true
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                _ = try FontInstaller.install(convertedURL: font.url, to: target)
                DispatchQueue.main.async {
                    self.message = "替换成功，已自动备份。点「注销生效」。"
                    self.busy = false; self.refresh()
                }
            } catch {
                DispatchQueue.main.async {
                    self.message = "替换失败：\(error.localizedDescription)"
                    self.busy = false; self.refresh()
                }
            }
        }
    }

    func restore(_ backup: FontBackup) {
        guard let target = writableTargets.first(where: { $0.fontName == backup.fontName }) else {
            message = "没有可写的 \(backup.fontName) 挂载目标，无法恢复。"
            return
        }
        busy = true
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                try FontInstaller.restore(backup: backup, to: target)
                DispatchQueue.main.async {
                    self.message = "已恢复备份，点「注销生效」。"
                    self.busy = false; self.refresh()
                }
            } catch {
                DispatchQueue.main.async {
                    self.message = "恢复失败：\(error.localizedDescription)"
                    self.busy = false; self.refresh()
                }
            }
        }
    }
}

struct ContentView: View {
    @StateObject var model = Model()
    @State var showPicker = false
    @State var confirmFont: ImportedFont?

    func mb(_ bytes: Int) -> String { String(format: "%.1f MB", Double(bytes) / 1048576) }

    var body: some View {
        NavigationView {
            List {
                Section("1. 导入字体") {
                    Button("导入 TTC / 字体包 zip") { showPicker = true }
                    ForEach(model.imported) { f in
                        HStack {
                            VStack(alignment: .leading) {
                                Text(f.name)
                                Text(mb(f.bytes)).font(.caption).foregroundColor(.secondary)
                            }
                            Spacer()
                            Button("一键替换") { confirmFont = f }
                                .disabled(model.busy)
                        }
                    }
                    if model.imported.isEmpty {
                        Text("导入 iFont 转换好的 PingFang.ttc，或含它的字体包。")
                            .font(.caption).foregroundColor(.secondary)
                    }
                }
                Section("2. 挂载检测") {
                    if model.targets.isEmpty {
                        Text("未检测到字体文件。证书版无法一键替换；巨魔版请先在多巴胺挂载字体目录。")
                            .font(.caption).foregroundColor(.secondary)
                    }
                    ForEach(model.targets) { t in
                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                Text(t.fontName)
                                Spacer()
                                Text(t.writable ? "可写 ✓" : "只读")
                                    .foregroundColor(t.writable ? .green : .orange)
                            }
                            Text("\(t.path) · \(mb(t.currentBytes))")
                                .font(.caption2).foregroundColor(.secondary)
                        }
                    }
                    Button("重新检测") { model.refresh() }
                }
                Section("3. 备份恢复") {
                    if model.backups.isEmpty {
                        Text("暂无备份，首次替换会自动备份原始字体。")
                            .font(.caption).foregroundColor(.secondary)
                    }
                    ForEach(model.backups) { b in
                        HStack {
                            VStack(alignment: .leading) {
                                Text(b.fontName + (b.isOriginal ? "（原始备份）" : ""))
                                Text("\(b.date.formatted()) · \(mb(b.bytes))")
                                    .font(.caption).foregroundColor(.secondary)
                            }
                            Spacer()
                            Button("恢复") { model.restore(b) }.disabled(model.busy)
                            if !b.isOriginal {
                                Button("删除") { FontInstaller.deleteBackup(b); model.refresh() }
                                    .foregroundColor(.red)
                            }
                        }
                    }
                }
                Section("4. 生效") {
                    Button("注销生效") {
                        if !FontInstaller.respring() {
                            model.message = "没找到注销工具，请手动注销（多巴胺里点注销）。"
                        }
                    }
                }
                if !model.message.isEmpty {
                    Section { Text(model.message).font(.callout) }
                }
                if model.busy {
                    Section { HStack { ProgressView(); Text("处理中…") } }
                }
            }
            .navigationTitle("一键换字体")
            .onAppear { model.refresh() }
            .sheet(isPresented: $showPicker) {
                DocPicker { url in model.importFile(url) }
            }
            .alert(item: $confirmFont) { f in
                Alert(title: Text("替换 \(f.name)？"),
                      message: Text("会先自动备份当前字体，失败自动回滚。替换后需注销生效。"),
                      primaryButton: .destructive(Text("一键替换")) { model.install(f) },
                      secondaryButton: .cancel(Text("取消")))
            }
        }
        .navigationViewStyle(.stack)
    }
}

/// UIKit 文档选择器 asCopy：系统拷贝进沙盒，证书版也能导入（SwiftUI fileImporter 曾无反应）。
struct DocPicker: UIViewControllerRepresentable {
    var onPick: (URL) -> Void
    func makeCoordinator() -> Coord { Coord(onPick: onPick) }
    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        var types: [UTType] = [.zip, .data]
        if let t = UTType(filenameExtension: "ttc") { types.insert(t, at: 0) }
        let vc = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: true)
        vc.delegate = context.coordinator
        vc.allowsMultipleSelection = false
        return vc
    }
    func updateUIViewController(_ vc: UIDocumentPickerViewController, context: Context) {}
    final class Coord: NSObject, UIDocumentPickerDelegate {
        let onPick: (URL) -> Void
        init(onPick: @escaping (URL) -> Void) { self.onPick = onPick }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            if let u = urls.first { onPick(u) }
        }
    }
}
