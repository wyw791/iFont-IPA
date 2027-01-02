import SwiftUI
import UIKit
import UniformTypeIdentifiers

@main
struct FontSwapApp: App {
    var body: some Scene { WindowGroup { ContentView() } }
}

struct ImportedFont: Identifiable {
    let id = UUID()
    let name: String      // 任意字体文件名：PingFang.ttc / SFUI.ttf / 我的字体.otf …
    let url: URL
    let bytes: Int
}

final class Model: ObservableObject {
    @Published var targets: [FontInstallTarget] = []
    @Published var imported: [ImportedFont] = []
    @Published var backups: [FontBackup] = []
    @Published var message = ""
    @Published var busy = false
    @Published var progressText = ""

    var writableTargets: [FontInstallTarget] { targets.filter { $0.writable } }

    func target(for font: ImportedFont) -> FontInstallTarget? {
        writableTargets.first { $0.fontName == font.name }
    }

    static var importedDir: URL {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Imported", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func refresh() {
        targets = FontInstaller.detectTargets()
        backups = FontInstaller.listBackups()
        // 已导入字体持久化在 Documents/Imported，重开 App 不丢
        if imported.isEmpty,
           let files = try? FileManager.default.contentsOfDirectory(
               at: Self.importedDir, includingPropertiesForKeys: [.fileSizeKey]) {
            imported = files
                .filter { FontInstaller.isFontFileName($0.lastPathComponent) }
                .map { url in
                    let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
                    return ImportedFont(name: url.lastPathComponent, url: url, bytes: size)
                }
                .sorted { $0.name < $1.name }
        }
    }

    // MARK: 导入：任意字体 / 字体包，全部识别

    func importFiles(_ urls: [URL]) {
        busy = true
        progressText = "导入中…"
        DispatchQueue.global(qos: .userInitiated).async {
            var found: [ImportedFont] = []
            var skipped: [String] = []

            func save(name: String, data: Data) {
                guard FontInstaller.isFontData(data) else {
                    skipped.append(name)
                    return
                }
                let safe = name.replacingOccurrences(of: "/", with: "_")
                let dest = Self.importedDir.appendingPathComponent(safe)
                try? FileManager.default.removeItem(at: dest)
                if (try? data.write(to: dest)) != nil {
                    found.removeAll { $0.name == safe }
                    found.append(ImportedFont(name: safe, url: dest, bytes: data.count))
                }
            }

            func handleZip(_ data: Data, depth: Int) {
                for e in ZipReader.entries(in: data) where !e.data.isEmpty {
                    let base = (e.path as NSString).lastPathComponent
                    if FontInstaller.isFontFileName(base) {
                        save(name: base, data: e.data)
                    } else if depth < 2, base.lowercased().hasSuffix(".zip") {
                        handleZip(e.data, depth: depth + 1)
                    }
                }
            }

            for url in urls {
                let ext = url.pathExtension.lowercased()
                guard let data = try? Data(contentsOf: url) else { continue }
                if ext == "zip" {
                    handleZip(data, depth: 0)
                } else if FontInstaller.isFontFileName(url.lastPathComponent) {
                    save(name: url.lastPathComponent, data: data)
                } else if FontInstaller.isFontData(data) {
                    // 无扩展名但魔数是字体的也收
                    save(name: url.lastPathComponent + ".ttf", data: data)
                } else {
                    skipped.append(url.lastPathComponent)
                }
            }

            DispatchQueue.main.async {
                for f in found {
                    self.imported.removeAll { $0.name == f.name }
                    self.imported.append(f)
                }
                self.imported.sort { $0.name < $1.name }
                if found.isEmpty {
                    self.message = "没识别到字体文件。请导入 ttf / otf / ttc 字体，或含字体的 zip 字体包。"
                } else {
                    var msg = "已导入 \(found.count) 个字体：\(found.map { $0.name }.joined(separator: "、"))"
                    if !skipped.isEmpty { msg += "（跳过非字体：\(skipped.joined(separator: "、"))）" }
                    self.message = msg
                }
                self.busy = false
                self.progressText = ""
                self.refresh()
            }
        }
    }

    func deleteImported(_ font: ImportedFont) {
        try? FileManager.default.removeItem(at: font.url)
        imported.removeAll { $0.name == font.name }
        message = "已删除导入的 \(font.name)"
    }

    // MARK: 替换

    private func mb(_ bytes: Int) -> String {
        String(format: "%.1f MB", Double(bytes) / 1048576)
    }

    /// 按文件名直接替换挂载目录里同名系统字体（中文/英文/表情都行）。
    func installDirect(_ font: ImportedFont) {
        guard let target = target(for: font) else {
            message = "挂载目录里没有同名的 \(font.name)。可用「转为全局字体」把任意字体转成全局 PingFang 替换。"
            return
        }
        busy = true
        progressText = "替换 \(font.name)…"
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let r = try FontInstaller.installVerified(convertedURL: font.url, to: target)
                DispatchQueue.main.async {
                    self.message = "\(font.name) 替换完成并回读校验通过：\(self.mb(r.beforeBytes)) → \(self.mb(r.afterBytes))，原字体已备份。点「重启用户空间生效」（注销不生效）。"
                    self.busy = false; self.progressText = ""; self.refresh()
                }
            } catch {
                DispatchQueue.main.async {
                    self.message = "替换失败：\(error.localizedDescription)"
                    self.busy = false; self.progressText = ""; self.refresh()
                }
            }
        }
    }

    /// 全部替换：导入包里凡是与挂载系统字体同名的，一次全换（中英文/表情一起）。
    func installAllMatched() {
        let pairs: [(ImportedFont, FontInstallTarget)] = imported.compactMap { f in
            target(for: f).map { (f, $0) }
        }
        guard !pairs.isEmpty else {
            message = "导入字体里没有与挂载系统字体同名的文件。单个任意字体请点「转为全局字体」。"
            return
        }
        busy = true
        progressText = "全部替换 \(pairs.count) 个字体…"
        DispatchQueue.global(qos: .userInitiated).async {
            var done: [String] = []
            var failed: [String] = []
            for (font, target) in pairs {
                do {
                    let r = try FontInstaller.installVerified(convertedURL: font.url, to: target)
                    done.append("\(font.name) \(self.mb(r.beforeBytes))→\(self.mb(r.afterBytes))")
                } catch {
                    failed.append("\(font.name)：\(error.localizedDescription)")
                }
            }
            DispatchQueue.main.async {
                var msg = "全部替换完成 \(done.count)/\(pairs.count) 个并回读校验：\(done.joined(separator: "；"))。点「重启用户空间生效」（注销不生效）。"
                if !failed.isEmpty { msg += " 失败：\(failed.joined(separator: "；"))" }
                self.message = msg
                self.busy = false; self.progressText = ""; self.refresh()
            }
        }
    }

    /// 任意字体转全局：用 iFont 转换引擎生成 PingFang.ttc + PingFangUI.ttc
    /// 两份模板并同时替换，中英文界面一起换，不限字体来源/文件名。
    func convertToGlobal(_ font: ImportedFont) {
        let pair = FontInstaller.fontNames.compactMap { name in
            writableTargets.first { $0.fontName == name }
        }
        guard !pair.isEmpty else {
            message = "没有可写的 PingFang 挂载目标：先在多巴胺里挂载字体目录，并确认装的是巨魔版。"
            return
        }
        busy = true
        progressText = "转换 \(font.name) 为全局字体…"
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let data = try Data(contentsOf: font.url)
                let parsed = try FontBinary.parse(data: data)
                var done: [String] = []
                for target in pair {
                    let isUI = target.fontName == "PingFangUI.ttc"
                    var options = ConvertOptions()
                    options.compatAuto = false
                    options.compatManual = (isUI ? CompatLayer.ios18_27 : CompatLayer.ios9_17).rawValue
                    let (out, _) = try FontEngine.convert(
                        parsed: parsed, options: options,
                        progress: { p, stage in
                            DispatchQueue.main.async {
                                self.progressText = "转换 \(target.fontName) \(Int(p * 100))% \(stage)"
                            }
                        })
                    let tmp = Self.importedDir.appendingPathComponent(target.fontName)
                    try out.write(to: tmp)
                    let r = try FontInstaller.installVerified(convertedURL: tmp, to: target)
                    done.append("\(target.fontName) \(self.mb(r.beforeBytes))→\(self.mb(r.afterBytes))")
                }
                DispatchQueue.main.async {
                    self.message = "已用 \(font.name) 替换全局字体并回读校验：\(done.joined(separator: "；"))，原字体已备份。点「重启用户空间生效」（注销不生效）。"
                    self.busy = false; self.progressText = ""; self.refresh()
                }
            } catch {
                DispatchQueue.main.async {
                    self.message = "转为全局字体失败：\(error.localizedDescription)"
                    self.busy = false; self.progressText = ""; self.refresh()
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
        progressText = "恢复 \(backup.fontName)…"
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                try FontInstaller.restore(backup: backup, to: target)
                DispatchQueue.main.async {
                    self.message = "已恢复 \(backup.fontName) 备份并回读校验，点「重启用户空间生效」（注销不生效）。"
                    self.busy = false; self.progressText = ""; self.refresh()
                }
            } catch {
                DispatchQueue.main.async {
                    self.message = "恢复失败：\(error.localizedDescription)"
                    self.busy = false; self.progressText = ""; self.refresh()
                }
            }
        }
    }

    func deleteBackup(_ backup: FontBackup) {
        if FontInstaller.deleteBackup(backup) {
            message = "已删除备份 \(backup.fontName)（\(backup.date.formatted())）"
        } else {
            message = "删除备份失败：\(backup.fontName)，请重试。"
        }
        refresh()
    }
}

struct ContentView: View {
    @StateObject var model = Model()
    @State var showPicker = false
    enum Confirm: Identifiable {
        case direct(ImportedFont), global(ImportedFont), all, deleteBackup(FontBackup)
        var id: String {
            switch self {
            case .direct(let f): return "direct-" + f.name
            case .global(let f): return "global-" + f.name
            case .all: return "all"
            case .deleteBackup(let b): return "del-" + b.id
            }
        }
    }
    @State var confirm: Confirm?

    func mb(_ bytes: Int) -> String { String(format: "%.1f MB", Double(bytes) / 1048576) }

    var matchedCount: Int { model.imported.filter { model.target(for: $0) != nil }.count }

    var body: some View {
        NavigationView {
            List {
                Section("1. 导入字体（任意字体/字体包）") {
                    Button("导入字体 / 字体包 zip") { showPicker = true }
                        .buttonStyle(.borderless)
                    ForEach(model.imported) { f in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(f.name)
                                    Text(mb(f.bytes) + (model.target(for: f) != nil
                                         ? " · 可直接替换同名系统字体"
                                         : " · 无同名系统字体，可转为全局"))
                                        .font(.caption).foregroundColor(.secondary)
                                }
                                Spacer()
                                Button("删除") { model.deleteImported(f) }
                                    .buttonStyle(.borderless)
                                    .foregroundColor(.red)
                                    .disabled(model.busy)
                            }
                            HStack(spacing: 16) {
                                if model.target(for: f) != nil {
                                    Button("直接替换") { confirm = .direct(f) }
                                        .buttonStyle(.borderless)
                                        .disabled(model.busy)
                                }
                                Button("转为全局字体") { confirm = .global(f) }
                                    .buttonStyle(.borderless)
                                    .disabled(model.busy)
                            }
                            .font(.callout)
                        }
                    }
                    if model.imported.isEmpty {
                        Text("导入任意 ttf / otf / ttc 字体，或含中英文字体的 zip 包，全部会识别列出。")
                            .font(.caption).foregroundColor(.secondary)
                    } else if matchedCount > 0 {
                        Button("全部替换同名系统字体（\(matchedCount) 个）") { confirm = .all }
                            .buttonStyle(.borderless)
                            .disabled(model.busy)
                    }
                }
                Section("2. 挂载检测") {
                    if model.writableTargets.isEmpty {
                        Text("未检测到可写挂载字体。证书版无法一键替换；巨魔版请先在多巴胺挂载字体目录。")
                            .font(.caption).foregroundColor(.secondary)
                    }
                    ForEach(model.targets.filter { $0.writable || FontInstaller.fontNames.contains($0.fontName) }) { t in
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
                    if model.writableTargets.count > 2 {
                        Text("另有 \(model.writableTargets.count) 个可写系统字体可按同名替换（英文/表情等）。")
                            .font(.caption).foregroundColor(.secondary)
                    }
                    Button("重新检测") { model.refresh() }
                        .buttonStyle(.borderless)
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
                            Button("恢复") { model.restore(b) }
                                .buttonStyle(.borderless)
                                .disabled(model.busy)
                            Button("删除") { confirm = .deleteBackup(b) }
                                .buttonStyle(.borderless)
                                .foregroundColor(.red)
                                .disabled(model.busy)
                        }
                    }
                }
                Section("4. 生效") {
                    Button {
                        model.message = "正在重启用户空间…"
                        DispatchQueue.global(qos: .userInitiated).async {
                            let r = FontInstaller.restartUserspace()
                            DispatchQueue.main.async { model.message = r.detail }
                        }
                    } label: {
                        Text("重启用户空间生效")
                            .font(.body.bold())
                            .frame(maxWidth: .infinity, minHeight: 52)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundColor(.accentColor)
                    Button {
                        model.message = "正在注销…"
                        DispatchQueue.global(qos: .userInitiated).async {
                            let r = FontInstaller.respring()
                            DispatchQueue.main.async { model.message = r.ok ? r.detail : "注销失败：" + r.detail }
                        }
                    } label: {
                        Text("注销生效（备用）")
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundColor(.secondary)
                    if !model.message.isEmpty {
                        Text(model.message).font(.callout)
                    }
                    Text("真机实测：注销不生效，替换/恢复后请重启用户空间。重启会黑屏几秒后回到锁屏，属正常。")
                        .font(.caption).foregroundColor(.secondary)
                }
                if model.busy {
                    Section { HStack { ProgressView(); Text(model.progressText.isEmpty ? "处理中…" : model.progressText) } }
                }
                if !model.message.isEmpty {
                    Section { Text(model.message).font(.callout) }
                }
                Section("关于") {
                    Text("一键换字体（FontSwap）版本 \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0") · 作者：十九")
                        .font(.caption).foregroundColor(.secondary)
                    Text("基于 huami1314/iFont（GPLv3，作者 huami1314 / @huamidev）开发，转换模板源自原项目，保留原作者信息，修改后源码公开。")
                        .font(.caption).foregroundColor(.secondary)
                }
            }
            .navigationTitle("一键换字体")
            .onAppear { model.refresh() }
            .sheet(isPresented: $showPicker) {
                DocPicker { urls in model.importFiles(urls) }
            }
            .alert(item: $confirm) { c in
                switch c {
                case .direct(let f):
                    return Alert(title: Text("直接替换 \(f.name)？"),
                          message: Text("会先自动备份当前系统字体，写后回读校验，失败自动回滚。替换后需重启用户空间生效（注销不生效）。"),
                          primaryButton: .destructive(Text("直接替换")) { model.installDirect(f) },
                          secondaryButton: .cancel(Text("取消")))
                case .global(let f):
                    return Alert(title: Text("用 \(f.name) 替换全局字体？"),
                          message: Text("任意字体都会转成 PingFang.ttc + PingFangUI.ttc 并同时替换，中英文一起换。原字体自动备份，失败自动回滚，替换后需重启用户空间生效（注销不生效）。"),
                          primaryButton: .destructive(Text("转为全局字体")) { model.convertToGlobal(f) },
                          secondaryButton: .cancel(Text("取消")))
                case .all:
                    return Alert(title: Text("全部替换 \(matchedCount) 个同名系统字体？"),
                          message: Text("每个都会先备份、写后回读校验，失败自动回滚该个。替换后需重启用户空间生效（注销不生效）。"),
                          primaryButton: .destructive(Text("全部替换")) { model.installAllMatched() },
                          secondaryButton: .cancel(Text("取消")))
                case .deleteBackup(let b):
                    return Alert(title: Text("删除这个备份？"),
                          message: Text(b.isOriginal
                            ? "这是原始备份，删掉后将无法恢复到最初的系统字体。确定删除？"
                            : "\(b.fontName)（\(b.date.formatted())）删掉后不可恢复。"),
                          primaryButton: .destructive(Text("删除")) { model.deleteBackup(b) },
                          secondaryButton: .cancel(Text("取消")))
                }
            }
        }
        .navigationViewStyle(.stack)
    }
}

/// UIKit 文档选择器 asCopy：系统拷贝进沙盒，证书版也能导入；可多选。
struct DocPicker: UIViewControllerRepresentable {
    var onPick: ([URL]) -> Void
    func makeCoordinator() -> Coord { Coord(onPick: onPick) }
    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        var types: [UTType] = [.zip, .data]
        for ext in ["ttc", "ttf", "otf", "otc"] {
            if let t = UTType(filenameExtension: ext) { types.insert(t, at: 0) }
        }
        let vc = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: true)
        vc.delegate = context.coordinator
        vc.allowsMultipleSelection = true
        return vc
    }
    func updateUIViewController(_ vc: UIDocumentPickerViewController, context: Context) {}
    final class Coord: NSObject, UIDocumentPickerDelegate {
        let onPick: ([URL]) -> Void
        init(onPick: @escaping ([URL]) -> Void) { self.onPick = onPick }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            if !urls.isEmpty { onPick(urls) }
        }
    }
}
