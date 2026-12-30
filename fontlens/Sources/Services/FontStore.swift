import Foundation
import SwiftUI
import UniformTypeIdentifiers

struct FontEntry: Codable, Identifiable, Hashable {
    var id: String
    var storedFile: String      // Documents/Fonts 下的文件名
    var sourceName: String      // 导入时的原始文件名/包内路径
    var family: String
    var subfamily: String
    var fullName: String
    var postScriptName: String
    var weight: Int
    var glyphCount: Int
    var unitsPerEm: Int
    var faceIndex: Int
    var faceCount: Int
    var fileSize: Int

    var displayName: String {
        fullName.isEmpty ? sourceName : fullName
    }
    var sizeText: String {
        let kb = Double(fileSize) / 1024.0
        if kb >= 1024 { return String(format: "%.1f MB", kb / 1024.0) }
        return String(format: "%.0f KB", kb)
    }
}

final class FontStore: ObservableObject {
    @Published var entries: [FontEntry] = []
    @Published var selectedID: String? = nil
    @Published var message: String? = nil
    @Published var isImporting: Bool = false
    @Published var importStage: String = ""
    /// 导入诊断日志（字体库页底部展示，证书版导入无反应时截图定位）。
    @Published var importLog: String = ""

    private let importQueue = DispatchQueue(label: "fontlens.import",
                                            qos: .userInitiated)

    static let fontExtensions: Set<String> = ["ttf", "otf", "ttc", "otc"]

    private var fontsDir: URL {
        let docs = FileManager.default.urls(for: .documentDirectory,
                                            in: .userDomainMask)[0]
        let dir = docs.appendingPathComponent("Fonts", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir,
                                                 withIntermediateDirectories: true)
        return dir
    }
    private var indexURL: URL { fontsDir.appendingPathComponent("index.json") }

    init() { load() }

    var selected: FontEntry? {
        entries.first(where: { $0.id == selectedID }) ?? entries.first
    }

    func fileURL(for entry: FontEntry) -> URL {
        fontsDir.appendingPathComponent(entry.storedFile)
    }

    func data(for entry: FontEntry) -> Data? {
        try? Data(contentsOf: fileURL(for: entry))
    }

    // MARK: 导入

    /// 导入用户选中的文件（字体或 zip / 文件夹，可多选）。
    ///
    /// 证书版（沙盒）关键点（与合并版 iFont 同步）：选择器改用 UIKit
    /// UIDocumentPickerViewController + asCopy，系统把选中文件拷贝进
    /// App 沙盒再回调，绕开 SwiftUI fileImporter 选文件点「打开」
    /// 无回调的问题。fromPickerCopy=true 时 urls 是沙盒内副本，跳过
    /// security-scoped 授权；onOpenURL 路径仍走授权逻辑（回调当下
    /// 主线程立即开启，拷贝/解析在后台队列，完成后释放）。
    /// 必须在主线程调用（文档选择器 delegate / onOpenURL 回调均为之）。
    func importFiles(_ urls: [URL], fromPickerCopy: Bool = false) {
        guard !urls.isEmpty else {
            logImport("选中 0 个文件（回调为空）")
            message = "没有选中任何文件，请重新选择字体文件或 zip 字体包"
            return
        }
        logImport("选中 \(urls.count) 个文件："
                  + urls.map { $0.lastPathComponent }.joined(separator: "、")
                  + (fromPickerCopy ? "（asCopy 沙盒副本）" : "（外部打开）"))
        // 立即开启安全域授权（回调当下、主线程），所有权移交后台；
        // asCopy 副本已在沙盒内，无需授权。
        let granted: [(url: URL, scoped: Bool)] = urls.map {
            ($0, fromPickerCopy ? false : $0.startAccessingSecurityScopedResource())
        }
        isImporting = true
        importStage = "准备导入…"
        importQueue.async { [weak self] in
            guard let self = self else {
                granted.forEach {
                    if $0.scoped { $0.url.stopAccessingSecurityScopedResource() }
                }
                return
            }
            var newEntries: [FontEntry] = []
            var seen: [String] = []
            for (index, item) in granted.enumerated() {
                let url = item.url
                let name = url.lastPathComponent
                self.setImportStage(granted.count > 1
                    ? "解析中（\(index + 1)/\(granted.count)）：\(name)"
                    : "解析中：\(name)")
                var isDir: ObjCBool = false
                if FileManager.default.fileExists(atPath: url.path,
                                                  isDirectory: &isDir),
                   isDir.boolValue {
                    // 导入整个文件夹: 递归找字体 (如系统字体包解压后的目录)
                    if let en = FileManager.default.enumerator(
                        at: url, includingPropertiesForKeys: nil) {
                        for case let f as URL in en {
                            var fIsDir: ObjCBool = false
                            guard FileManager.default.fileExists(
                                atPath: f.path, isDirectory: &fIsDir),
                                !fIsDir.boolValue else { continue }
                            if let d = try? Data(contentsOf: f,
                                                  options: [.mappedIfSafe]) {
                                self.collectFontData(d, name: f.lastPathComponent,
                                                     depth: 0, seen: &seen,
                                                     newEntries: &newEntries)
                            }
                        }
                    }
                    if item.scoped { url.stopAccessingSecurityScopedResource() }
                    continue
                }
                guard let data = try? Data(contentsOf: url,
                                           options: [.mappedIfSafe]) else {
                    seen.append(name + "(读取失败)")
                    self.logImport("读取失败：\(name)")
                    if item.scoped { url.stopAccessingSecurityScopedResource() }
                    continue
                }
                if item.scoped { url.stopAccessingSecurityScopedResource() }
                self.collectFontData(data, name: name, depth: 0,
                                     seen: &seen, newEntries: &newEntries)
            }
            DispatchQueue.main.async {
                self.isImporting = false
                self.importStage = ""
                if !newEntries.isEmpty {
                    self.entries.append(contentsOf: newEntries)
                    self.entries.sort(by: { $0.displayName < $1.displayName })
                    self.save()
                    if self.selectedID == nil {
                        self.selectedID = self.entries.first?.id
                    }
                    self.message = "已导入 \(newEntries.count) 个字体面"
                    self.logImport("导入成功：\(newEntries.count) 个字体面")
                } else {
                    // 失败必须明确提示，绝不静默无反应。
                    let list = seen.prefix(8).joined(separator: "、")
                    let message = "没有识别到字体。看到的文件: \(list.isEmpty ? "无" : list)。支持 ttf/otf/ttc 及 zip 包（rar/7z 请先解压或转 zip）"
                    self.message = message
                    self.logImport("导入失败：\(message)")
                }
            }
        }
    }

    private func setImportStage(_ stage: String) {
        DispatchQueue.main.async { self.importStage = stage }
    }

    /// 追加一条导入诊断日志（带时间，最多保留最近 12 行）。
    func logImport(_ line: String) {
        let fmt = DateFormatter()
        fmt.dateFormat = "HH:mm:ss"
        let stamped = "[\(fmt.string(from: Date()))] \(line)"
        let append = { [weak self] in
            guard let self = self else { return }
            var lines = self.importLog.isEmpty
                ? [] : self.importLog.components(separatedBy: "\n")
            lines.append(stamped)
            self.importLog = lines.suffix(12).joined(separator: "\n")
        }
        if Thread.isMainThread { append() }
        else { DispatchQueue.main.async(execute: append) }
    }

    /// 用户在文档选择器里取消：只记日志，不弹提示、不卡状态。
    func noteImportCancelled() {
        logImport("用户取消选择")
    }

    /// 按文件头魔数识别，不依赖扩展名；zip 递归（含嵌套 zip）。
    private func collectFontData(_ data: Data, name: String, depth: Int,
                                 seen: inout [String],
                                 newEntries: inout [FontEntry]) {
        if data.isEmpty { seen.append((name as NSString).lastPathComponent); return }
        let head = [UInt8](data.prefix(4))
        let isZip = head.count >= 2 && head[0] == 0x50 && head[1] == 0x4B
        let isFont = head.count == 4 && (
            head == [0x00, 0x01, 0x00, 0x00] ||           // TrueType
            head == Array("OTTO".utf8) ||                  // CFF OpenType
            head == Array("ttcf".utf8) ||                  // TTC
            head == Array("true".utf8) || head == Array("typ1".utf8))
        if isZip && depth < 3 {
            let entriesInZip = ZipReader.entries(in: data)
            if entriesInZip.isEmpty { seen.append(name + "(zip 解析为空)") }
            for entry in entriesInZip {
                collectFontData(entry.data, name: entry.path, depth: depth + 1,
                                seen: &seen, newEntries: &newEntries)
            }
            return
        }
        if isFont {
            let n = addFont(data: data, sourceName: name, newEntries: &newEntries)
            if n == 0 { seen.append(name + "(字体解析失败)") }
            return
        }
        seen.append((name as NSString).lastPathComponent)
    }

    private func addFont(data: Data, sourceName: String,
                         newEntries: inout [FontEntry]) -> Int {
        let faces = FontInfoParser.parseFaces(data: data)
        guard !faces.isEmpty else { return 0 }
        let ext = (sourceName as NSString).pathExtension.lowercased()
        let stored = UUID().uuidString + "." + (ext.isEmpty ? "ttf" : ext)
        let dest = fontsDir.appendingPathComponent(stored)
        do { try data.write(to: dest) } catch { return 0 }
        for (i, face) in faces.enumerated() {
            newEntries.append(FontEntry(
                id: UUID().uuidString, storedFile: stored, sourceName: sourceName,
                family: face.family, subfamily: face.subfamily,
                fullName: face.fullName, postScriptName: face.postScriptName,
                weight: face.weight, glyphCount: face.glyphCount,
                unitsPerEm: face.unitsPerEm, faceIndex: i,
                faceCount: faces.count, fileSize: data.count))
        }
        return faces.count
    }

    func delete(_ entry: FontEntry) {
        // 同一文件的多面一起删
        let sameFile = entries.filter { $0.storedFile == entry.storedFile }
        entries.removeAll { $0.storedFile == entry.storedFile }
        try? FileManager.default.removeItem(at: fileURL(for: entry))
        if let sel = selectedID, sameFile.contains(where: { $0.id == sel }) {
            selectedID = entries.first?.id
        }
        FontRender.invalidate(entryID: entry.id)
        save()
    }

    // MARK: 持久化

    private func load() {
        guard let data = try? Data(contentsOf: indexURL),
              let decoded = try? JSONDecoder().decode([FontEntry].self, from: data)
        else { return }
        entries = decoded.filter {
            FileManager.default.fileExists(atPath: fileURL(for: $0).path)
        }
        selectedID = entries.first?.id
    }

    private func save() {
        if let data = try? JSONEncoder().encode(entries) {
            try? data.write(to: indexURL)
        }
    }
}

enum ImportTypes {
    /// 与 FontFileTypes.all 一致（保留旧名兼容）。
    static var fontsAndZip: [UTType] { FontFileTypes.all }
}
