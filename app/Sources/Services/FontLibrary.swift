import Foundation
import SwiftUI
import Combine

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
    /// 导入来源包名（zip / 文件夹 / 单个字体文件名），字体库按包分组管理。
    /// 可选字段兼容旧 index.json：旧条目无此字段时按原文件名归组。
    var sourcePackage: String? = nil

    var faceIndexValue: Int { faceIndex ?? 0 }

    /// 分组包名：新导入用记录的来源包（嵌套 zip 记最外层包名）；
    /// 旧条目回退到导入时的文件名（取最后一段，去掉包内路径）。
    var packageName: String {
        if let pkg = sourcePackage, !pkg.isEmpty { return pkg }
        let name = (originalName as NSString).lastPathComponent
        return name.isEmpty ? fileName : name
    }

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

extension FontEntry {
    /// 旧格式容错：faceIndex/postScriptName 等字段缺失不整库失败。
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        fileName = try c.decodeIfPresent(String.self, forKey: .fileName) ?? ""
        originalName = try c.decodeIfPresent(String.self, forKey: .originalName) ?? fileName
        displayName = try c.decodeIfPresent(String.self, forKey: .displayName) ?? originalName
        family = try c.decodeIfPresent(String.self, forKey: .family) ?? ""
        subfamily = try c.decodeIfPresent(String.self, forKey: .subfamily) ?? ""
        weightClass = try c.decodeIfPresent(Int.self, forKey: .weightClass) ?? 400
        numGlyphs = try c.decodeIfPresent(Int.self, forKey: .numGlyphs) ?? 0
        unitsPerEm = try c.decodeIfPresent(Int.self, forKey: .unitsPerEm) ?? 1000
        outlineType = try c.decodeIfPresent(String.self, forKey: .outlineType) ?? ""
        isVariable = try c.decodeIfPresent(Bool.self, forKey: .isVariable) ?? false
        faceCount = try c.decodeIfPresent(Int.self, forKey: .faceCount) ?? 1
        fileBytes = try c.decodeIfPresent(Int.self, forKey: .fileBytes) ?? 0
        addedAt = try c.decodeIfPresent(Date.self, forKey: .addedAt) ?? Date()
        options = try c.decodeIfPresent(ConvertOptions.self, forKey: .options)
            ?? ConvertOptions()
        faceIndex = try c.decodeIfPresent(Int.self, forKey: .faceIndex)
        postScriptName = try c.decodeIfPresent(String.self, forKey: .postScriptName)
        sourcePackage = try c.decodeIfPresent(String.self, forKey: .sourcePackage)
    }

}

/// 全局状态：统一字体库、当前选中字体、缺字报告、转换进度与产物、
/// 识字体页待处理截图（从外部打开图片时分发过来）。
final class AppState: ObservableObject {
    @Published var entries: [FontEntry] = []
    /// 删除后递增，字体库列表据此换 identity 整表重建（不走行差分动画）。
    @Published var libraryRevision: Int = 0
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
    /// 导入阶段文案（拷贝中/等待 iCloud 下载/解析中），导入卡实时显示，
    /// 避免证书版沙盒下选完文件看起来毫无反应。
    @Published var importStage: String = ""
    /// 最近一次导入事件日志（选中/拷贝/解析/错误），字体库页底部小字显示，
    /// 方便截图反馈定位证书版导入问题。
    @Published var importLog: String = ""
    /// parsed 每次更新递增，预览/转换页据此刷新（parsed 本身非 @Published）。
    @Published var parsedVersion: Int = 0
    /// 外部打开的图片（onOpenURL 分发到识字体页消费）。
    @Published var pendingScreenshot: UIImage? = nil
    /// 当前 Tab（0 首页 1 字体库 2 预览 3 转换 4 识字体 5 设置），
    /// 放全局状态以便 onOpenURL 分发与首页磁贴跳转。
    @Published var selectedTab: Int = 0

    // MARK: 跨页保留状态（只渲染当前页，切 Tab 不丢）
    @Published var previewText: String = "我爱的小字体预览 Abc123"
    @Published var previewSize: Double = 21
    @Published var previewEmbolden: Double = 0
    @Published var previewLineSpacing: Double = 6
    @Published var librarySearch: String = ""
    @Published var recogScreenshot: UIImage? = nil
    @Published var recogLines: [OCRLine] = []
    @Published var recogCandidates: [MatchCandidate] = []
    @Published var recogStatus: String? = nil
    @Published var recogAIResult: String? = nil
    @Published var recogAIError: String? = nil
    @Published var recogAIDiagnostic: String? = nil
    /// 预览引擎常驻 AppState：切页不重建、不重复解析大字体。
    let previewEngine = PreviewEngine()
    /// 缺字/覆盖率缓存（fileName|face），按需后台算一次。
    private var missingCache: [String: MissingReport] = [:]
    private var parsingFileName: String? = nil
    private var engineCancellable: AnyCancellable? = nil

    /// 当前选中字体文件的解析结果（内存缓存，含原始字节；多面共享）。
    private(set) var parsed: ParsedFont? = nil
    private(set) var parsedEntryID: String? = nil
    private var parsedFileName: String? = nil

    private let queue = DispatchQueue(label: "ifont.work", qos: .userInitiated)
    /// 导入专用队列：不与解析/转换共用串行队列，选完文件立即开始拷贝，
    /// 不会排在几十 MB 字体解析后面看起来像没反应。
    private let importQueue = DispatchQueue(label: "ifont.import",
                                            qos: .userInitiated)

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
        guard let parsed = parsed,
              parsed.faces.indices.contains(selectedFaceIndex) else { return nil }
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
        // 预览引擎变化转发给 AppState 观察者（预览页据此刷新字形）。
        engineCancellable = previewEngine.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }
        try? FileManager.default.createDirectory(at: Self.fontsURL,
                                                 withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: Self.exportsURL,
                                                 withIntermediateDirectories: true)
        loadIndex()
        cleanupOrphanFiles()
        // 启动零重活：只恢复选中 ID，不解析字体、不算覆盖率。
        // 解析延迟到进入预览/转换页或点选字体时后台进行。
        selectedID = entries.first?.id
    }

    private func loadIndex() {
        // index 损坏/旧格式一律回退空库，启动绝不崩。
        guard let data = try? Data(contentsOf: indexURL), !data.isEmpty else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var decoded = (try? decoder.decode([FontEntry].self, from: data)) ?? []
        if decoded.isEmpty,
           let raw = try? JSONSerialization.jsonObject(with: data) as? [Any] {
            // 逐条容错：坏条目跳过，好条目保留。
            decoded = raw.compactMap { item in
                guard let d = try? JSONSerialization.data(withJSONObject: item)
                else { return nil }
                return try? decoder.decode(FontEntry.self, from: d)
            }
        }
        // 去重 id：旧 index 若有重复 id，ForEach 差分（尤其删除整组时）
        // 会因标识冲突闪退，启动时先清掉。
        var seenIDs = Set<String>()
        entries = decoded.filter {
            !$0.fileName.isEmpty && seenIDs.insert($0.id).inserted
                && FileManager.default.fileExists(
                    atPath: Self.fontsURL.appendingPathComponent($0.fileName).path)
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

    /// 删除字体时不当场删文件（见 delete），孤儿文件在下次启动时
    /// 后台清理：Fonts 目录里不被 index 引用的文件一律删掉。
    private func cleanupOrphanFiles() {
        // index 不存在时不清理：index 损坏/丢失时误删全部字体文件更糟。
        guard FileManager.default.fileExists(atPath: indexURL.path)
        else { return }
        let referenced = Set(entries.map { $0.fileName })
        let dir = Self.fontsURL
        DispatchQueue.global(qos: .utility).async {
            let fm = FileManager.default
            guard let names = try? fm.contentsOfDirectory(atPath: dir.path)
            else { return }
            for name in names where name != "index.json"
                && !referenced.contains(name) {
                try? fm.removeItem(at: dir.appendingPathComponent(name))
            }
        }
    }

    func fileURL(for entry: FontEntry) -> URL {
        Self.fontsURL.appendingPathComponent(entry.fileName)
    }

    func data(for entry: FontEntry) -> Data? {
        // 内存映射读大字体，不整份拷贝进 RAM。
        try? Data(contentsOf: fileURL(for: entry), options: [.mappedIfSafe])
    }

    // MARK: 导入（合并 FontLens：zip/文件夹/magic 识别/嵌套递归）

    /// 单文件导入入口（onOpenURL / 旧调用兼容），内部走统一导入管线。
    func importFont(from url: URL) {
        importFiles([url])
    }

    /// 导入用户选中的字体文件 / zip / 文件夹（可多选）。
    ///
    /// 证书版（沙盒）关键点：fileImporter 回调一回来就在主线程立即
    /// startAccessingSecurityScopedResource 拿到授权，再到后台用
    /// NSFileCoordinator 把文件/文件夹拷贝进 App 临时目录，拷完才
    /// stopAccessing；之后解析管线只用临时副本，不再依赖授权。
    /// 旧实现把授权开启放进与解析/转换共用的串行队列，队列忙时
    /// 选完文件长时间毫无反应，授权也可能在等待中失效导致读取失败。
    /// 必须在主线程调用（文档选择器 delegate / onOpenURL 回调均为之）。
    /// fromPickerCopy=true 时 urls 是 UIDocumentPicker asCopy 给的沙盒内
    /// 副本，跳过 security-scoped 授权；onOpenURL 路径仍走授权逻辑。
    func importFiles(_ urls: [URL], fromPickerCopy: Bool = false) {
        guard !urls.isEmpty else {
            logImport("选中 0 个文件（回调为空）")
            errorMessage = "没有选中任何文件，请重新选择字体文件或 zip 字体包"
            return
        }
        logImport("选中 \(urls.count) 个文件："
                  + urls.map { $0.lastPathComponent }.joined(separator: "、")
                  + (fromPickerCopy ? "（asCopy 沙盒副本）" : "（外部打开）"))
        // 立即开启安全域授权（回调当下、主线程），所有权移交后台拷贝；
        // asCopy 副本已在沙盒内，无需授权。
        let granted: [(url: URL, scoped: Bool)] = urls.map {
            ($0, fromPickerCopy ? false : $0.startAccessingSecurityScopedResource())
        }
        isImporting = true
        importMessage = nil
        importStage = "准备导入…"
        let existingKeys = Set(entries.map {
            "\($0.packageName)|\($0.originalName)|\($0.fileBytes)"
        })
        importQueue.async { [weak self] in
            guard let self = self else {
                granted.forEach {
                    if $0.scoped { $0.url.stopAccessingSecurityScopedResource() }
                }
                return
            }
            var newEntries: [FontEntry] = []
            var seen: [String] = []
            var seenKeys = existingKeys
            var firstParsed: ParsedFont? = nil
            var firstFileName: String? = nil
            let tmpRoot = FileManager.default.temporaryDirectory
                .appendingPathComponent("ifont-import-\(UUID().uuidString)",
                                        isDirectory: true)
            try? FileManager.default.createDirectory(
                at: tmpRoot, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: tmpRoot) }

            for (index, item) in granted.enumerated() {
                let url = item.url
                let name = url.lastPathComponent
                self.setImportStage(granted.count > 1
                    ? "拷贝中（\(index + 1)/\(granted.count)）：\(name)"
                    : "拷贝中：\(name)")
                // iCloud 未下载文件：先触发下载并等待，超时明确报错。
                if let waitError = self.waitForUbiquitousDownload(url) {
                    seen.append(name + "(\(waitError))")
                    if item.scoped { url.stopAccessingSecurityScopedResource() }
                    continue
                }
                // NSFileCoordinator 协调拷贝到临时目录（文件夹整目录拷贝）。
                let dest = tmpRoot.appendingPathComponent(
                    "\(index)-\(name.isEmpty ? "import" : name)")
                let copyError = self.coordinatedCopy(from: url, to: dest)
                // 拷贝完成（或失败）后立即释放授权，后续只用临时副本。
                if item.scoped { url.stopAccessingSecurityScopedResource() }
                if let copyError = copyError {
                    seen.append(name + "(拷贝失败：\(copyError))")
                    self.logImport("拷贝失败：\(name) — \(copyError)")
                    continue
                }
                self.logImport("拷贝完成，开始解析：\(name)")
                self.setImportStage("解析中：\(name)")
                var isDir: ObjCBool = false
                if FileManager.default.fileExists(atPath: dest.path,
                                                  isDirectory: &isDir),
                   isDir.boolValue {
                    // 导入整个文件夹：递归找字体（如系统字体包解压后的目录）。
                    // 先只读文件头魔数，非字体/zip 的大文件不整份读入。
                    if let en = FileManager.default.enumerator(
                        at: dest, includingPropertiesForKeys: nil) {
                        for case let f as URL in en {
                            var fIsDir: ObjCBool = false
                            guard FileManager.default.fileExists(
                                atPath: f.path, isDirectory: &fIsDir),
                                !fIsDir.boolValue else { continue }
                            guard Self.hasFontOrZipMagic(f) else {
                                seen.append(f.lastPathComponent)
                                continue
                            }
                            if let d = try? Data(contentsOf: f,
                                                  options: [.mappedIfSafe]) {
                                self.collectFontData(
                                    d, name: f.lastPathComponent,
                                    package: name, depth: 0,
                                    seen: &seen, seenKeys: &seenKeys,
                                    newEntries: &newEntries,
                                    firstParsed: &firstParsed,
                                    firstFileName: &firstFileName)
                            } else {
                                seen.append(f.lastPathComponent + "(读取失败)")
                            }
                        }
                    }
                    continue
                }
                guard let data = try? Data(contentsOf: dest,
                                           options: [.mappedIfSafe]) else {
                    seen.append(name + "(读取失败)")
                    continue
                }
                self.collectFontData(
                    data, name: name, package: name, depth: 0,
                    seen: &seen, seenKeys: &seenKeys,
                    newEntries: &newEntries,
                    firstParsed: &firstParsed, firstFileName: &firstFileName)
            }
            DispatchQueue.main.async {
                self.isImporting = false
                self.importStage = ""
                if !newEntries.isEmpty {
                    self.entries.insert(contentsOf: newEntries, at: 0)
                    self.saveIndex()
                    self.importMessage = "已导入 \(newEntries.count) 个字体面"
                    self.logImport("导入成功：\(newEntries.count) 个字体面")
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
                } else {
                    // 失败必须明确弹错，绝不静默无反应。
                    let list = seen.isEmpty ? "（无）"
                        : seen.prefix(8).joined(separator: "、")
                    let message =
                        "没有导入到字体。看到的文件: \(list)。支持 ttf/otf/ttc 及 zip 包（rar/7z 请先解压或转 zip）；iCloud 文件请先在「文件」App 里下载完成再导入"
                    self.importMessage = message
                    self.errorMessage = message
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

    /// NSFileCoordinator 协调读取拷贝；协调失败时回退直接拷贝。
    /// 返回 nil 表示成功，否则为错误描述。
    private func coordinatedCopy(from src: URL, to dest: URL) -> String? {
        var coordError: NSError? = nil
        var copyError: Error? = nil
        NSFileCoordinator().coordinate(
            readingItemAt: src, options: [.withoutChanges],
            error: &coordError) { readURL in
            do {
                try FileManager.default.copyItem(at: readURL, to: dest)
            } catch {
                copyError = error
            }
        }
        if copyError == nil && coordError == nil { return nil }
        // 回退：授权仍在有效期内，直接拷贝一次。
        try? FileManager.default.removeItem(at: dest)
        do {
            try FileManager.default.copyItem(at: src, to: dest)
            return nil
        } catch {
            return (copyError ?? coordError ?? error).localizedDescription
        }
    }

    /// iCloud 文件未下载时触发下载并等待（后台队列轮询，上限约 120 秒）。
    /// 非 iCloud 文件直接返回 nil；超时/失败返回错误描述。
    private func waitForUbiquitousDownload(_ url: URL) -> String? {
        let keys: Set<URLResourceKey> = [.isUbiquitousItemKey,
                                         .ubiquitousItemDownloadingStatusKey,
                                         .ubiquitousItemIsDownloadingKey]
        guard let values = try? url.resourceValues(forKeys: keys),
              values.isUbiquitousItem == true else { return nil }
        if values.ubiquitousItemDownloadingStatus == .current { return nil }
        setImportStage("等待 iCloud 下载：\(url.lastPathComponent)")
        do {
            try FileManager.default.startDownloadingUbiquitousItem(at: url)
        } catch {
            return "iCloud 下载失败：\(error.localizedDescription)"
        }
        let deadline = Date().addingTimeInterval(120)
        while Date() < deadline {
            Thread.sleep(forTimeInterval: 0.5)
            guard let v = try? url.resourceValues(forKeys: keys) else { continue }
            if v.ubiquitousItemDownloadingStatus == .current { return nil }
            if v.ubiquitousItemIsDownloading != true
                && v.ubiquitousItemDownloadingStatus == .notDownloaded {
                // 下载未真正开始（可能需在文件 App 手动点下载）。
                try? FileManager.default.startDownloadingUbiquitousItem(at: url)
            }
        }
        return "iCloud 文件下载超时，请先在「文件」App 里点开下载完成再导入"
    }

    /// 只读前 4 字节判断字体/zip 魔数，文件夹导入时跳过无关大文件。
    private static func hasFontOrZipMagic(_ url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else {
            return false
        }
        defer { try? handle.close() }
        let head = [UInt8](handle.readData(ofLength: 4))
        if head.count >= 2 && head[0] == 0x50 && head[1] == 0x4B { return true }
        guard head.count == 4 else { return false }
        return head == [0x00, 0x01, 0x00, 0x00]
            || head == Array("OTTO".utf8)
            || head == Array("ttcf".utf8)
            || head == Array("true".utf8)
            || head == Array("typ1".utf8)
    }

    /// 按文件头魔数识别，不依赖扩展名；zip 递归（含嵌套 zip，上限 3 层）。
    /// package 为最外层导入来源名（zip/文件夹/单文件名），递归时原样传递，
    /// 嵌套 zip 内的字体也归到最外层包名下分组。
    private func collectFontData(_ data: Data, name: String, package: String,
                                 depth: Int,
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
                collectFontData(entry.data, name: entry.path, package: package,
                                depth: depth + 1,
                                seen: &seen, seenKeys: &seenKeys,
                                newEntries: &newEntries,
                                firstParsed: &firstParsed,
                                firstFileName: &firstFileName)
            }
            return
        }
        if isFont {
            let n = addFontEntries(data: data, sourceName: name, package: package,
                                   seenKeys: &seenKeys, newEntries: &newEntries,
                                   firstParsed: &firstParsed,
                                   firstFileName: &firstFileName)
            if n == 0 { seen.append(name + "(字体解析失败或已在库中)") }
            return
        }
        seen.append((name as NSString).lastPathComponent)
    }

    /// 解析字体并生成条目（TTC 每面一条、共享文件）；同名同大小视为已在库中跳过。
    private func addFontEntries(data: Data, sourceName: String, package: String,
                                seenKeys: inout Set<String>,
                                newEntries: inout [FontEntry],
                                firstParsed: inout ParsedFont?,
                                firstFileName: inout String?) -> Int {
        let key = "\(package)|\(sourceName)|\(data.count)"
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
                postScriptName: face.postscriptName.isEmpty ? nil : face.postscriptName,
                sourcePackage: package))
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
        if parsingFileName == entry.fileName { return }
        parsingFileName = entry.fileName
        CFFOutlines.clearCache()
        let url = Self.fontsURL.appendingPathComponent(entry.fileName)
        let fileName = entry.fileName
        queue.async { [weak self] in
            guard let self = self else { return }
            do {
                let data = try Data(contentsOf: url, options: [.mappedIfSafe])
                let parsedFont = try FontBinary.parse(data: data)
                DispatchQueue.main.async {
                    if self.parsingFileName == fileName { self.parsingFileName = nil }
                    guard self.selectedEntry?.fileName == fileName else { return }
                    self.parsed = parsedFont
                    self.parsedFileName = fileName
                    self.parsedEntryID = self.selectedID
                    self.parsedVersion += 1
                    self.refreshMissing()
                }
            } catch {
                DispatchQueue.main.async {
                    if self.parsingFileName == fileName { self.parsingFileName = nil }
                    self.errorMessage = "读取字体失败：\(error.localizedDescription)"
                }
            }
        }
    }

    /// 进入预览/转换页时调用：选中字体尚未解析才后台解析（启动不解析）。
    func ensureParsed() {
        guard let entry = selectedEntry else { return }
        if parsed != nil && parsedFileName == entry.fileName {
            refreshMissing()
            return
        }
        select(id: entry.id)
    }

    func delete(id: String) {
        delete(ids: [id])
    }

    /// 删除（单删 / 整组 / 多选共用同一条简化路径，0.4.4 重做）：
    /// 0.4.3 的延迟删除+后台删文件+清缓存真机仍闪退，改为最简做法——
    /// 只从 entries/index 移除条目并保存，当场不删文件（孤儿文件
    /// 下次启动 cleanupOrphanFiles 清理）、不触发字形预览/解析/
    /// 缓存清理、禁用动画且换 libraryRevision 让列表整表重建、
    /// 当前选中被删只清选中不自动选下一个。
    func delete(ids: Set<String>) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { self.delete(ids: ids) }
            return
        }
        let targets = entries.filter { ids.contains($0.id) }
        guard !targets.isEmpty else { return }
        let fileNames = Set(targets.map { $0.fileName })
        let removedIDs = Set(entries.filter { fileNames.contains($0.fileName) }
            .map { $0.id })
        // 先让在途字形请求失效：0.4.4 崩溃日志显示删除后列表重建
        // 触发的 glyph 队列 extractFace 断言，排队中的已删字体
        // 请求必须在读文件前就放弃（见 FontRender.requestFont）。
        for name in fileNames { FontRender.invalidate(fileName: name) }
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            if let selected = selectedID, removedIDs.contains(selected) {
                selectedID = nil
            }
            if let parsedName = parsedFileName,
               fileNames.contains(parsedName) {
                parsed = nil
                parsedEntryID = nil
                parsedFileName = nil
                missingReport = nil
            }
            if let parsing = parsingFileName,
               fileNames.contains(parsing) {
                parsingFileName = nil
            }
            entries = entries.filter { !fileNames.contains($0.fileName) }
            libraryRevision += 1
        }
        saveIndex()
    }

    /// 整组删除某个导入包的全部字体面。
    func deletePackage(_ packageName: String) {
        delete(ids: Set(entries.filter { $0.packageName == packageName }
            .map { $0.id }))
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
        guard let parsed = parsed, let entry = selectedEntry else {
            missingReport = nil
            return
        }
        let faceIndex = selectedFaceIndex
        let key = "\(entry.fileName)|\(faceIndex)"
        if let cached = missingCache[key] {
            missingReport = cached
            return
        }
        missingReport = nil
        queue.async { [weak self] in
            let report = FontEngine.checkMissing(parsed: parsed, faceIndex: faceIndex)
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.missingCache[key] = report
                if self.selectedEntry?.fileName == entry.fileName
                    && self.selectedFaceIndex == faceIndex {
                    self.missingReport = report
                }
            }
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
