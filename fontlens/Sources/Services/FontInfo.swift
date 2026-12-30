import Foundation

/// 单个字体面（TTC 中每一面一条）的元信息。
struct FontFaceInfo {
    var family: String = ""
    var subfamily: String = ""
    var fullName: String = ""
    var postScriptName: String = ""
    var weight: Int = 400
    var glyphCount: Int = 0
    var unitsPerEm: Int = 1000
}

/// 简化版 SFNT/TTC 解析：只读 name / OS/2 / head / maxp 表。
enum FontInfoParser {

    static func parseFaces(data: Data) -> [FontFaceInfo] {
        let b = [UInt8](data)
        guard b.count >= 12 else { return [] }
        let tag = String(bytes: Array(b[0..<4]), encoding: .ascii) ?? ""
        if tag == "ttcf" {
            let num = Int(u32(b, 8))
            guard num > 0, num < 512 else { return [] }
            var faces: [FontFaceInfo] = []
            for i in 0..<num {
                let off = Int(u32(b, 12 + i * 4))
                if let f = parseFace(b, offset: off) { faces.append(f) }
            }
            return faces
        }
        if let f = parseFace(b, offset: 0) { return [f] }
        return []
    }

    /// TTC 中指定面的表目录偏移（供单面提取用）。
    static func faceOffset(data: Data, faceIndex: Int) -> Int {
        let b = [UInt8](data)
        guard b.count >= 12 else { return 0 }
        let tag = String(bytes: Array(b[0..<4]), encoding: .ascii) ?? ""
        if tag == "ttcf" {
            let num = Int(u32(b, 8))
            if faceIndex >= 0 && faceIndex < num {
                return Int(u32(b, 12 + faceIndex * 4))
            }
        }
        return 0
    }

    private static func parseFace(_ b: [UInt8], offset: Int) -> FontFaceInfo? {
        guard offset + 12 <= b.count else { return nil }
        let numTables = Int(u16(b, offset + 4))
        guard numTables > 0, numTables < 256 else { return nil }
        var tables: [String: (off: Int, len: Int)] = [:]
        for i in 0..<numTables {
            let rec = offset + 12 + i * 16
            guard rec + 16 <= b.count else { break }
            let name = String(bytes: Array(b[rec..<rec + 4]), encoding: .ascii) ?? ""
            tables[name] = (Int(u32(b, rec + 8)), Int(u32(b, rec + 12)))
        }
        var info = FontFaceInfo()
        if let t = tables["name"] { parseName(b, off: t.off, len: t.len, into: &info) }
        if let t = tables["OS/2"], t.off + 6 <= b.count {
            info.weight = Int(u16(b, t.off + 4))
        }
        if let t = tables["head"], t.off + 20 <= b.count {
            info.unitsPerEm = Int(u16(b, t.off + 18))
        }
        if let t = tables["maxp"], t.off + 6 <= b.count {
            info.glyphCount = Int(u16(b, t.off + 4))
        }
        if info.family.isEmpty { info.family = info.fullName }
        if info.fullName.isEmpty {
            info.fullName = info.subfamily.isEmpty ? info.family
                : info.family + " " + info.subfamily
        }
        return info
    }

    private static func parseName(_ b: [UInt8], off: Int, len: Int,
                                  into info: inout FontFaceInfo) {
        guard off + 6 <= b.count else { return }
        let count = Int(u16(b, off + 2))
        let storage = off + Int(u16(b, off + 4))
        // nameID -> (优先级, 字符串)，优先 Windows UTF-16，其次 Unicode，最后 Mac
        var best: [Int: (Int, String)] = [:]
        for i in 0..<count {
            let rec = off + 6 + i * 12
            guard rec + 12 <= b.count else { break }
            let platform = Int(u16(b, rec))
            let encoding = Int(u16(b, rec + 2))
            let nameID = Int(u16(b, rec + 6))
            let length = Int(u16(b, rec + 8))
            let strOff = storage + Int(u16(b, rec + 10))
            guard [1, 2, 4, 6, 16, 17].contains(nameID) else { continue }
            guard strOff + length <= b.count, length > 0 else { continue }
            let bytes = Array(b[strOff..<strOff + length])
            var text: String? = nil
            var priority = 0
            if platform == 3 && (encoding == 1 || encoding == 10) {
                text = decodeUTF16BE(bytes); priority = 3
            } else if platform == 0 {
                text = decodeUTF16BE(bytes); priority = 2
            } else if platform == 1 {
                text = String(bytes: bytes, encoding: .macOSRoman); priority = 1
            }
            guard let value = text?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !value.isEmpty else { continue }
            if let old = best[nameID], old.0 >= priority { continue }
            best[nameID] = (priority, value)
        }
        info.family = best[16]?.1 ?? best[1]?.1 ?? ""
        info.subfamily = best[17]?.1 ?? best[2]?.1 ?? ""
        info.fullName = best[4]?.1 ?? ""
        info.postScriptName = best[6]?.1 ?? ""
    }

    private static func decodeUTF16BE(_ bytes: [UInt8]) -> String? {
        var units: [UInt16] = []
        var i = 0
        while i + 1 < bytes.count {
            units.append(UInt16(bytes[i]) << 8 | UInt16(bytes[i + 1]))
            i += 2
        }
        return String(utf16CodeUnits: units, count: units.count)
    }

    static func u16(_ b: [UInt8], _ off: Int) -> UInt16 {
        guard off + 2 <= b.count else { return 0 }
        return UInt16(b[off]) << 8 | UInt16(b[off + 1])
    }

    static func u32(_ b: [UInt8], _ off: Int) -> UInt32 {
        guard off + 4 <= b.count else { return 0 }
        return UInt32(b[off]) << 24 | UInt32(b[off + 1]) << 16
            | UInt32(b[off + 2]) << 8 | UInt32(b[off + 3])
    }
}
