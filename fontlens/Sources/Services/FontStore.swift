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

    /// 导入用户选中的文件（字体或 zip），返回新增面数。
    @discardableResult
    func importFiles(_ urls: [URL]) -> Int {
        var added = 0
        var seen: [String] = []
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
                // 导入整个文件夹: 递归找字体 (如系统字体包解压后的目录)
                if let en = FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil) {
                    for case let f as URL in en {
                        if let d = try? Data(contentsOf: f) {
                            added += importData(d, name: f.lastPathComponent, depth: 0, seen: &seen)
                        }
                    }
                }
                continue
            }
            guard let data = try? Data(contentsOf: url) else {
                seen.append(url.lastPathComponent + "(读取失败)"); continue
            }
            added += importData(data, name: url.lastPathComponent, depth: 0, seen: &seen)
        }
        if added > 0 {
            entries.sort(by: { $0.displayName < $1.displayName })
            save()
            if selectedID == nil { selectedID = entries.first?.id }
            message = "已导入 \(added) 个字体面"
        } else {
            let list = seen.prefix(8).joined(separator: "、")
            message = "没有识别到字体。看到的文件: \(list.isEmpty ? "无" : list)。支持 ttf/otf/ttc 及 zip 包（rar/7z 请先解压或转 zip）"
        }
        return added
    }

    /// 按文件头魔数识别，不依赖扩展名；zip 递归（含嵌套 zip）。
    private func importData(_ data: Data, name: String, depth: Int, seen: inout [String]) -> Int {
        if data.isEmpty { seen.append((name as NSString).lastPathComponent); return 0 }
        let head = [UInt8](data.prefix(4))
        let isZip = head.count >= 2 && head[0] == 0x50 && head[1] == 0x4B
        let isFont = head.count == 4 && (
            head == [0x00, 0x01, 0x00, 0x00] ||           // TrueType
            head == Array("OTTO".utf8) ||                  // CFF OpenType
            head == Array("ttcf".utf8) ||                  // TTC
            head == Array("true".utf8) || head == Array("typ1".utf8))
        if isZip && depth < 3 {
            var added = 0
            let entriesInZip = ZipReader.entries(in: data)
            if entriesInZip.isEmpty { seen.append(name + "(zip 解析为空)") }
            for entry in entriesInZip {
                added += importData(entry.data, name: entry.path, depth: depth + 1, seen: &seen)
            }
            return added
        }
        if isFont {
            let n = addFont(data: data, sourceName: name)
            if n == 0 { seen.append(name + "(字体解析失败)") }
            return n
        }
        seen.append((name as NSString).lastPathComponent)
        return 0
    }

    private func addFont(data: Data, sourceName: String) -> Int {
        let faces = FontInfoParser.parseFaces(data: data)
        guard !faces.isEmpty else { return 0 }
        let ext = (sourceName as NSString).pathExtension.lowercased()
        let stored = UUID().uuidString + "." + (ext.isEmpty ? "ttf" : ext)
        let dest = fontsDir.appendingPathComponent(stored)
        do { try data.write(to: dest) } catch { return 0 }
        for (i, face) in faces.enumerated() {
            entries.append(FontEntry(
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
    static var fontsAndZip: [UTType] {
        var types: [UTType] = [.zip, .data, .item, .folder]
        for ext in ["ttf", "otf", "ttc", "otc"] {
            if let t = UTType(filenameExtension: ext) { types.append(t) }
        }
        return types
    }
}
