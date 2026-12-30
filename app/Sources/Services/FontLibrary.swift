import Foundation
import SwiftUI

/// 字体库条目（持久化到 Documents/Fonts/index.json，字体文件同目录）。
struct FontEntry: Codable, Identifiable, Equatable {
    var id: String
    var fileName: String          // 沙盒内文件名
    var originalName: String      // 导入时的文件名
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
}

/// 全局状态：字体库、当前选中字体、缺字报告、转换进度与产物。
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

    /// 当前选中字体的解析结果（内存缓存，含原始字节）。
    private(set) var parsed: ParsedFont? = nil
    private(set) var parsedEntryID: String? = nil

    private let queue = DispatchQueue(label: "ifont.work", qos: .userInitiated)

    var selectedEntry: FontEntry? {
        entries.first { $0.id == selectedID }
    }

    var selectedFace: FontFace? {
        guard let parsed = parsed else { return nil }
        return parsed.faces[parsed.primaryFaceIndex]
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

    // MARK: 导入 / 选择 / 删除

    /// 从文件选择器导入（处理安全作用域），解析后存入字体库并选中。
    func importFont(from url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: url)
            try importFont(data: data, originalName: url.lastPathComponent)
        } catch {
            errorMessage = "导入失败：\(error.localizedDescription)"
        }
    }

    func importFont(data: Data, originalName: String) throws {
        let parsedFont = try FontBinary.parse(data: data)
        let face = parsedFont.faces[parsedFont.primaryFaceIndex]
        // 同名同大小视为同一字体，直接选中已有条目
        if let existing = entries.first(where: {
            $0.originalName == originalName && $0.fileBytes == data.count
        }) {
            select(id: existing.id)
            return
        }
        let ext = (originalName as NSString).pathExtension.lowercased()
        let safeExt = ["ttf", "otf", "ttc", "otc"].contains(ext) ? ext : "ttf"
        let id = UUID().uuidString
        let fileName = "\(id).\(safeExt)"
        try data.write(to: Self.fontsURL.appendingPathComponent(fileName), options: .atomic)
        let display = face.fullName.isEmpty
            ? (originalName as NSString).deletingPathExtension : face.fullName
        let entry = FontEntry(
            id: id, fileName: fileName, originalName: originalName,
            displayName: display, family: face.family, subfamily: face.subfamily,
            weightClass: face.weightClass, numGlyphs: face.numGlyphs,
            unitsPerEm: face.unitsPerEm, outlineType: face.outlineType,
            isVariable: face.isVariable, faceCount: parsedFont.faces.count,
            fileBytes: data.count, addedAt: Date(), options: ConvertOptions())
        entries.insert(entry, at: 0)
        saveIndex()
        parsed = parsedFont
        parsedEntryID = id
        selectedID = id
        refreshMissing()
    }

    func select(id: String) {
        guard let entry = entries.first(where: { $0.id == id }) else { return }
        selectedID = id
        lastResultURL = nil
        lastReport = nil
        if parsedEntryID == id && parsed != nil {
            refreshMissing()
            return
        }
        let url = Self.fontsURL.appendingPathComponent(entry.fileName)
        queue.async { [weak self] in
            guard let self = self else { return }
            do {
                let data = try Data(contentsOf: url)
                let parsedFont = try FontBinary.parse(data: data)
                DispatchQueue.main.async {
                    guard self.selectedID == id else { return }
                    self.parsed = parsedFont
                    self.parsedEntryID = id
                    self.objectWillChange.send()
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
        if let entry = entries.first(where: { $0.id == id }) {
            try? FileManager.default.removeItem(
                at: Self.fontsURL.appendingPathComponent(entry.fileName))
        }
        entries.removeAll { $0.id == id }
        saveIndex()
        if selectedID == id {
            parsed = nil
            parsedEntryID = nil
            missingReport = nil
            selectedID = nil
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
        let faceIndex = parsed.primaryFaceIndex
        queue.async { [weak self] in
            let report = FontEngine.checkMissing(parsed: parsed, faceIndex: faceIndex)
            DispatchQueue.main.async { self?.missingReport = report }
        }
    }

    // MARK: 转换

    func startConvert(options: ConvertOptions) {
        guard !isConverting else { return }
        guard let parsed = parsed, let entry = selectedEntry else {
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
                    _ = entry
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
