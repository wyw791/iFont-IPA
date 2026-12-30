import Foundation
import SwiftUI

/// 统一字体库条目（iFont + FontLens 合并后共用一套存储）：
/// 持久化到 Documents/Fonts/index.json，字体文件同目录。
/// TTC 多面：每个面一条条目、共享同一 fileName，faceIndex 区分；
/// 预览/缺字按选中面，转换仍用整包多面做字重来源。
/// faceIndex/postScriptName 为可选字段，兼容合并前旧版 index.json。
struct FontEntry: Codable, Identifiable, Equatable {
    var id: String
    var fileName: String          // 沙盒内文件名
    var originalName: String      // 导入时的文件名/包内路径
    var displayName: String
    var family: String
    var subfamily: String
    var weightClass: Int
    var numGlyphs: Int
    var unitsPerEm: Int
    var outlineType: String
    var isVariable: Bool
    var faceCount: Int
    var fileBytes: Int
    var addedAt: Date
    var options: ConvertOptions
    var faceIndex: Int? = nil
    var postScriptName: String? = nil

    var faceIndexValue: Int { faceIndex ?? 0 }

    var weightLabel: String {
        switch weightClass {
        case ..<200: return "极细"
        case ..<300: return "纤细"
        case ..<400: return "细体"
        case ..<500: return "常规"
        case ..<600: return "中黑"
        case ..<700: return "中粗"
        case ..<800: return "粗体"
        default: return "特粗"
        }
    }

    var sizeText: String {
        let kb = Double(fileBytes) / 1024.0
        if kb >= 1024 { return String(format: "%.1f MB", kb / 1024.0) }
        return String(format: "%.0f KB", kb)
    }
}

/// 全局状态：统一字体库、当前选中字体、缺字报告、转换进度与产物、
/// 识字体页待处理截图（从外部打开图片时分发过来）。
final class AppState: ObservableObject {
    @Published var entries: [FontEntry] = []
    @Published var selectedID: String? = nil
    @Published var missingReport: MissingReport? = nil
    @Published var isConverting: Bool = false
    @Published var convertProgress: Double = 0
    @Published var convertStage: String = ""
    @Published var lastResultURL: URL? = nil
    @Published var lastReport: ConvertReport? = nil
    @Published var errorMessage: String? = nil
    @Published var importMessage: String? = nil
    @Published var isImporting: Bool = false
    /// parsed 每次更新递增，预览/转换页据此刷新（parsed 本身非 @Published）。
    @Published var parsedVersion: Int = 0
    /// 外部打开的图片（onOpenURL 分发到识字体页消费）。
    @Published var pendingScreenshot: UIImage? = nil
    /// 当前 Tab（0 首页 1 字体库 2 预览 3 转换 4 识字体 5 设置），
    /// 放全局状态以便 onOpenURL 分发与首页磁贴跳转。
    @Published var selectedTab: Int = 0

    /// 当前选中字体文件的解析结果（内存缓存，含原始字节；多面共享）。
    private(set) var parsed: ParsedFont? = nil
    private(set) var parsedEntryID: String? = nil
    private var parsedFileName: String? = nil

    private let queue = DispatchQueue(label: "ifont.work", qos: .userInitiated)

    var selectedEntry: FontEntry? {
        entries.first { $0.id == selectedID }
    }

    /// 当前选中面在 parsed 中的索引（条目 faceIndex 优先，越界回退主面）。
    var selectedFaceIndex: Int {
        guard let parsed = parsed else { return 0 }
        let idx = selectedEntry?.faceIndexValue ?? parsed.primaryFaceIndex
        return (idx >= 0 && idx < parsed.faces.count) ? idx : parsed.primaryFaceIndex
    }

    var selectedFace: FontFace? {
        guard let parsed = parsed else { return nil }
        return parsed.faces[selectedFaceIndex]
    }

    // MARK: 目录

    static var documentsURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }
    static var fontsURL: URL { documentsURL.appendingPathComponent("Fonts", isDirectory: true) }
    static var exportsURL: URL { documentsURL.appendingPathComponent("Exports", isDirectory: true) }
    private var indexURL: URL { Self.fontsURL.appendingPathComponent("index.json") }

    init() {
        try? FileManager.default.createDirectory(at: Self.fontsURL,
                                                 withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: Self.exportsURL,
                                                 withIntermediateDirectories: true)
        loadIndex()
        if let first = entries.first {
            select(id: first.id)
        }
    }

    private func loadIndex() {
        guard let data = try? Data(contentsOf: indexURL) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let decoded = try? decoder.decode([FontEntry].self, from: data) {
            entries = decoded.filter {
                FileManager.default.fileExists(
                    atPath: Self.fontsURL.appendingPathComponent($0.fileName).path)
            }
        }
    }

    private func saveIndex() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(entries) {
            try? data.write(to: indexURL, options: .atomic)
        }
    }

    func fileURL(for entry: FontEntry) -> URL {
        Self.fontsURL.appendingPathComponent(entry.fileName)
    }

    func data(for entry: FontEntry) -> Data? {
        try? Data(contentsOf: fileURL(for: entry))
    }

    // MARK: 导入（合并 FontLens：zip/文件夹/magic 识别/嵌套递归）

    /// 单文件导入入口（onOpenURL / 旧调用兼容），内部走统一导入管线。
    func importFont(from url: URL) {
        importFiles([url])
    }

    /// 导入用户选中的字体文件 / zip / 文件夹（可多选）。
    /// 后台解析（大字体包不冻 UI），完成后回主线程入库并选中第一个新字体。
    func importFiles(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        isImporting = true
        importMessage = nil
        let existingKeys = Set(entries.map { "\($0.originalName)|\($0.fileBytes)" })
        queue.async { [weak self] in
            guard let self = self else { return }
            var newEntries: [FontEntry] = []
            var seen: [String] = []
            var seenKeys = existingKeys
            var firstParsed: ParsedFont? = nil
            var firstFileName: String? = nil
            for url in urls {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                var isDir: ObjCBool = false
                if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir),
                   isDir.boolValue {
                    // 导入整个文件夹：递归找字体（如系统字体包解压后的目录）
                    if let en = FileManager.default.enumerator(
                        at: url, includingPropertiesForKeys: nil) {
                        for case let f as URL in en {
                            if let d = try? Data(contentsOf: f) {
                                self.collectFontData(
                                    d, name: f.lastPathComponent, depth: 0,
                                    seen: &seen, seenKeys: &seenKeys,
                                    newEntries: &newEntries,
                                    firstParsed: &firstParsed,
                                    firstFileName: &firstFileName)
                            }
                        }
                    }
                    continue
                }
                guard let data = try? Data(contentsOf: url) else {
                    seen.append(url.lastPathComponent + "(读取失败)")
                    continue
                }
                self.collectFontData(
                    data, name: url.lastPathComponent, depth: 0,
                    seen: &seen, seenKeys: &seenKeys,
                    newEntries: &newEntries,
                    firstParsed: &firstParsed, firstFileName: &firstFileName)
            }
            DispatchQueue.main.async {
                self.isImporting = false
                if !newEntries.isEmpty {
                    self.entries.insert(contentsOf: newEntries, at: 0)
                    self.saveIndex()
                    self.importMessage = "已导入 \(newEntries.count) 个字体面"
                    // 选中第一个新文件的主面（跳过 TTC 隐藏面）
                    let first = newEntries.first {
                        $0.fileName == firstFileName
                            && $0.faceIndexValue == (firstParsed?.primaryFaceIndex ?? 0)
                    } ?? newEntries.first
                    if let first = first {
                        if let parsedFont = firstParsed, firstFileName == first.fileName {
                            self.parsed = parsedFont
                            self.parsedFileName = first.fileName
                            self.parsedEntryID = first.id
                            self.parsedVersion += 1
                            self.selectedID = first.id
                            self.lastResultURL = nil
                            self.lastReport = nil
                            self.refreshMissing()
                        } else {
                            self.select(id: first.id)
                        }
                    }
                } else if !seen.isEmpty {
                    let list = seen.prefix(8).joined(separator: "、")
                    self.importMessage =
                        "没有识别到字体。看到的文件: \(list)。支持 ttf/otf/ttc 及 zip 包（rar/7z 请先解压或转 zip）"
                }
            }
        }
    }

    /// 按文件头魔数识别，不依赖扩展名；zip 递归（含嵌套 zip，上限 3 层）。
    private func collectFontData(_ data: Data, name: String, depth: Int,
                                 seen: inout [String],
                                 seenKeys: inout Set<String>,
                                 newEntries: inout [FontEntry],
                                 firstParsed: inout ParsedFont?,
                                 firstFileName: inout String?) {
        if data.isEmpty {
            seen.append((name as NSString).lastPathComponent)
            return
        }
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
                                seen: &seen, seenKeys: &seenKeys,
                                newEntries: &newEntries,
                                firstParsed: &firstParsed,
                                firstFileName: &firstFileName)
            }
            return
        }
        if isFont {
            let n = addFontEntries(data: data, sourceName: name,
                                   seenKeys: &seenKeys, newEntries: &newEntries,
                                   firstParsed: &firstParsed,
                                   firstFileName: &firstFileName)
            if n == 0 { seen.append(name + "(字体解析失败或已在库中)") }
            return
        }
        seen.append((name as NSString).lastPathComponent)
    }

    /// 解析字体并生成条目（TTC 每面一条、共享文件）；同名同大小视为已在库中跳过。
    private func addFontEntries(data: Data, sourceName: String,
                                seenKeys: inout Set<String>,
                                newEntries: inout [FontEntry],
                                firstParsed: inout ParsedFont?,
                                firstFileName: inout String?) -> Int {
        let key = "\(sourceName)|\(data.count)"
        if seenKeys.contains(key) { return 0 }
        guard let parsedFont = try? FontBinary.parse(data: data),
              !parsedFont.faces.isEmpty else { return 0 }
        let ext = (sourceName as NSString).pathExtension.lowercased()
        let safeExt = ["ttf", "otf", "ttc", "otc"].contains(ext) ? ext : "ttf"
        let fileName = "\(UUID().uuidString).\(safeExt)"
        do {
            try data.write(to: Self.fontsURL.appendingPathComponent(fileName),
                           options: .atomic)
        } catch { return 0 }
        seenKeys.insert(key)
        for (i, face) in parsedFont.faces.enumerated() {
            let display = face.fullName.isEmpty
                ? (sourceName as NSString).deletingPathExtension : face.fullName
            newEntries.append(FontEntry(
                id: UUID().uuidString, fileName: fileName,
                originalName: sourceName, displayName: display,
                family: face.family, subfamily: face.subfamily,
                weightClass: face.weightClass, numGlyphs: face.numGlyphs,
                unitsPerEm: face.unitsPerEm, outlineType: face.outlineType,
                isVariable: face.isVariable, faceCount: parsedFont.faces.count,
                fileBytes: data.count, addedAt: Date(), options: ConvertOptions(),
                faceIndex: i,
                postScriptName: face.postscriptName.isEmpty ? nil : face.postscriptName))
        }
        if firstParsed == nil {
            firstParsed = parsedFont
            firstFileName = fileName
        }
        return parsedFont.faces.count
    }

    // MARK: 选择 / 删除

    func select(id: String) {
        guard let entry = entries.first(where: { $0.id == id }) else { return }
        selectedID = id
        lastResultURL = nil
        lastReport = nil
        if parsedFileName == entry.fileName && parsed != nil {
            parsedEntryID = id
            parsedVersion += 1
            refreshMissing()
            return
        }
        let url = Self.fontsURL.appendingPathComponent(entry.fileName)
        let fileName = entry.fileName
        queue.async { [weak self] in
            guard let self = self else { return }
            do {
                let data = try Data(contentsOf: url)
                let parsedFont = try FontBinary.parse(data: data)
                DispatchQueue.main.async {
                    guard self.selectedEntry?.fileName == fileName else { return }
                    self.parsed = parsedFont
                    self.parsedFileName = fileName
                    self.parsedEntryID = self.selectedID
                    self.parsedVersion += 1
                    self.refreshMissing()
                }
            } catch {
                DispatchQueue.main.async {
                    self.errorMessage = "读取字体失败：\(error.localizedDescription)"
                }
            }
        }
    }

    func delete(id: String) {
        guard let entry = entries.first(where: { $0.id == id }) else { return }
        // 同一文件的多面一起删（与 FontLens 行为一致）
        let sameFileIDs = Set(entries.filter { $0.fileName == entry.fileName }
            .map { $0.id })
        for e in entries where e.fileName == entry.fileName {
            FontRender.invalidate(entryID: e.id)
        }
        try? FileManager.default.removeItem(
            at: Self.fontsURL.appendingPathComponent(entry.fileName))
        entries.removeAll { $0.fileName == entry.fileName }
        saveIndex()
        if let sel = selectedID, sameFileIDs.contains(sel) {
            parsed = nil
            parsedEntryID = nil
            parsedFileName = nil
            missingReport = nil
            selectedID = nil
            parsedVersion += 1
            if let first = entries.first { select(id: first.id) }
        }
    }

    /// 更新当前字体的调整参数并持久化（字体库记住上次参数）。
    func updateOptions(_ options: ConvertOptions) {
        guard let id = selectedID,
              let idx = entries.firstIndex(where: { $0.id == id }) else { return }
        if entries[idx].options != options {
            entries[idx].options = options
            saveIndex()
        }
    }

    private func refreshMissing() {
        guard let parsed = parsed else { missingReport = nil; return }
        let faceIndex = selectedFaceIndex
        queue.async { [weak self] in
            let report = FontEngine.checkMissing(parsed: parsed, faceIndex: faceIndex)
            DispatchQueue.main.async { self?.missingReport = report }
        }
    }

    // MARK: 转换

    func startConvert(options: ConvertOptions) {
        guard !isConverting else { return }
        guard let parsed = parsed, selectedEntry != nil else {
            errorMessage = "请先选择字体"
            return
        }
        updateOptions(options)
        isConverting = true
        convertProgress = 0
        convertStage = "准备…"
        lastResultURL = nil
        lastReport = nil
        queue.async { [weak self] in
            guard let self = self else { return }
            do {
                let (data, report) = try FontEngine.convert(
                    parsed: parsed, options: options,
                    progress: { p, stage in
                        DispatchQueue.main.async {
                            self.convertProgress = p
                            self.convertStage = stage
                        }
                    })
                let outURL = Self.exportsURL.appendingPathComponent(report.outputName)
                try data.write(to: outURL, options: .atomic)
                DispatchQueue.main.async {
                    self.isConverting = false
                    self.convertProgress = 1
                    self.convertStage = "完成"
                    self.lastResultURL = outURL
                    self.lastReport = report
                }
            } catch {
                DispatchQueue.main.async {
                    self.isConverting = false
                    self.errorMessage = "转换失败：\(error.localizedDescription)"
                }
            }
        }
    }
}
