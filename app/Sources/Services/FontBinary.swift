import Foundation

/// SFNT（TTF/OTF/TTC）二进制解析与重组。
/// 移植自 Python 核心 core/ifont_core（convert.py / embolden.py / templates.py），
/// 但不依赖 fontTools：直接操作表字节，预览与转换共用同一管线。

enum FontError: LocalizedError {
    case message(String)
    var errorDescription: String? {
        switch self { case .message(let s): return s }
    }
}

// MARK: - 字节读写工具

func u16be(_ b: [UInt8], _ off: Int) -> Int {
    guard off >= 0, off + 1 < b.count else { return 0 }
    return (Int(b[off]) << 8) | Int(b[off + 1])
}

func i16be(_ b: [UInt8], _ off: Int) -> Int {
    let v = u16be(b, off)
    return v >= 0x8000 ? v - 0x10000 : v
}

func u32be(_ b: [UInt8], _ off: Int) -> UInt32 {
    guard off >= 0, off + 3 < b.count else { return 0 }
    return (UInt32(b[off]) << 24) | (UInt32(b[off + 1]) << 16)
        | (UInt32(b[off + 2]) << 8) | UInt32(b[off + 3])
}

func tagString(_ b: [UInt8], _ off: Int) -> String {
    guard off >= 0, off + 3 < b.count else { return "" }
    return String(bytes: b[off..<(off + 4)], encoding: .isoLatin1) ?? ""
}

extension Data {
    mutating func appendU16BE(_ v: Int) {
        append(UInt8((v >> 8) & 0xFF))
        append(UInt8(v & 0xFF))
    }
    mutating func appendI16BE(_ v: Int) {
        appendU16BE(v & 0xFFFF)
    }
    mutating func appendU32BE(_ v: UInt32) {
        append(UInt8((v >> 24) & 0xFF))
        append(UInt8((v >> 16) & 0xFF))
        append(UInt8((v >> 8) & 0xFF))
        append(UInt8(v & 0xFF))
    }
    mutating func setU16BE(_ v: Int, at off: Int) {
        guard off + 1 < count else { return }
        self[off] = UInt8((v >> 8) & 0xFF)
        self[off + 1] = UInt8(v & 0xFF)
    }
    mutating func setI16BE(_ v: Int, at off: Int) { setU16BE(v & 0xFFFF, at: off) }
    mutating func setU32BE(_ v: UInt32, at off: Int) {
        guard off + 3 < count else { return }
        self[off] = UInt8((v >> 24) & 0xFF)
        self[off + 1] = UInt8((v >> 16) & 0xFF)
        self[off + 2] = UInt8((v >> 8) & 0xFF)
        self[off + 3] = UInt8(v & 0xFF)
    }
    func u16BE(at off: Int) -> Int {
        guard off >= 0, off + 1 < count else { return 0 }
        return (Int(self[off]) << 8) | Int(self[off + 1])
    }
    func i16BE(at off: Int) -> Int {
        let v = u16BE(at: off)
        return v >= 0x8000 ? v - 0x10000 : v
    }
}

/// 表数据块（引用类型，TTC 组装时按身份去重，避免对大表反复哈希）。
final class TableBlob {
    let data: Data
    init(_ data: Data) { self.data = data }
}

// MARK: - cmap

struct Cmap {
    var format: Int = -1
    var offset: Int = 0          // 子表在文件中的偏移
    // format 4
    var segCount: Int = 0
    var endCodes: [Int] = []
    var startCodes: [Int] = []
    var idDeltas: [Int] = []
    var idRangeOffsets: [Int] = []
    var idRangeOffsetBase: Int = 0   // idRangeOffset 数组在文件中的偏移
    // format 12
    var groups: [(start: UInt32, end: UInt32, gid: UInt32)] = []
    // format 6
    var firstCode: Int = 0
    var glyphIds6: [Int] = []

    func glyphID(for scalar: UInt32, bytes: [UInt8]) -> Int {
        switch format {
        case 12:
            var lo = 0, hi = groups.count - 1
            while lo <= hi {
                let mid = (lo + hi) / 2
                let g = groups[mid]
                if scalar < g.start { hi = mid - 1 }
                else if scalar > g.end { lo = mid + 1 }
                else { return Int(g.gid + (scalar - g.start)) }
            }
            return 0
        case 4:
            guard scalar <= 0xFFFF else { return 0 }
            let code = Int(scalar)
            var lo = 0, hi = segCount - 1, seg = -1
            while lo <= hi {
                let mid = (lo + hi) / 2
                if code > endCodes[mid] { lo = mid + 1 }
                else { seg = mid; hi = mid - 1 }
            }
            guard seg >= 0, code >= startCodes[seg] else { return 0 }
            if idRangeOffsets[seg] == 0 {
                return (code + idDeltas[seg]) & 0xFFFF
            }
            let glyphIndexOff = idRangeOffsetBase + seg * 2 + idRangeOffsets[seg]
                + (code - startCodes[seg]) * 2
            let gid = u16be(bytes, glyphIndexOff)
            if gid == 0 { return 0 }
            return (gid + idDeltas[seg]) & 0xFFFF
        case 6:
            let idx = Int(scalar) - firstCode
            guard idx >= 0, idx < glyphIds6.count else { return 0 }
            return glyphIds6[idx]
        case 0:
            guard scalar < 256 else { return 0 }
            let off = offset + 6 + Int(scalar)
            guard off < bytes.count else { return 0 }
            return Int(bytes[off])
        default:
            return 0
        }
    }

    func contains(_ scalar: UInt32, bytes: [UInt8]) -> Bool {
        glyphID(for: scalar, bytes: bytes) != 0
    }
}

// MARK: - 字体面信息

struct VariationAxis {
    let tag: String
    let minValue: Double
    let defaultValue: Double
    let maxValue: Double
}

struct FontFace {
    var sfVersion: UInt32 = 0
    var tables: [String: Range<Int>] = [:]
    var family: String = ""
    var subfamily: String = "Regular"
    var fullName: String = ""
    var postscriptName: String = ""
    var unitsPerEm: Int = 1000
    var numGlyphs: Int = 0
    var weightClass: Int = 400
    var isBoldFlag: Bool = false
    var outlineType: String = "other"   // glyf / CFF / other
    var isCFF2: Bool = false            // CFF2 可变轮廓（不支持转 glyf）

    /// 粗细可真实调整：glyf 轮廓外扩/内缩，或 CFF 转 glyf 后同一管线。
    var weightAdjustableOutline: Bool {
        outlineType == "glyf" || (outlineType == "CFF" && !isCFF2)
    }
    var isVariable: Bool = false
    var axes: [VariationAxis] = []
    var hasColorGlyphs: Bool = false
    var cmap = Cmap()
    var indexToLocFormat: Int = 0
    var locaOffsets: [Int] = []         // 相对 glyf 表起始的偏移，numGlyphs+1 个

    var wghtAxis: VariationAxis? { axes.first { $0.tag == "wght" } }

    /// 加粗安全值（em 千分比）：超过后孔洞可能糊死，界面提示但不禁用。
    /// 样本字体（字重 400、UPM 256 的粗圆体）实测安全上限约 +16~+20‰。
    var emboldenSafeCapPermille: Double {
        if !weightAdjustableOutline && !isVariable { return 0 }
        var cap: Double
        switch weightClass {
        case 800...: cap = 10
        case 700...: cap = 12
        case 600...: cap = 16
        case 500...: cap = 20
        default: cap = 24
        }
        if unitsPerEm < 512 { cap = min(cap, 18) }
        return cap
    }

    /// 粗细滑杆动态上限（em 千分比）：在安全值基础上大幅放宽
    /// （最高 56‰，各档同比上调），给用户更大调节空间；
    /// 超过安全值由界面提示孔洞糊死风险，不硬禁用。
    var emboldenCapPermille: Double {
        if !weightAdjustableOutline && !isVariable { return 0 }
        var cap: Double
        switch weightClass {
        case 800...: cap = 25
        case 700...: cap = 32
        case 600...: cap = 40
        case 500...: cap = 48
        default: cap = 56
        }
        if unitsPerEm < 512 { cap = min(cap, 42) }
        if isVariable, let axis = wghtAxis {
            // 可变字体上限由 wght 轴范围决定（每 12.5‰ ≈ +400 字重，映射同步放大）
            let headroom = (axis.maxValue - axis.defaultValue) / 12.5
            cap = max(0, min(72, headroom))
        }
        return cap
    }

    /// 变细下限幅度（em 千分比，正数表示可内缩多少）。
    /// 轮廓内缩与加粗同一管线（负偏移）；越细的字体笔画越薄、
    /// 内缩越容易自交崩坏，故按字重动态限制，最大 24‰；
    /// 单轮廓包围盒 35% 钳制与面积回退保留防崩（大幅内缩时
    /// 细笔画轮廓自动少缩/回退，不会崩坏字形）。
    var thinCapPermille: Double {
        if !weightAdjustableOutline && !isVariable { return 0 }
        if isVariable, let axis = wghtAxis {
            return max(0, min(24, (axis.defaultValue - axis.minValue) / 12.5))
        }
        var cap: Double
        switch weightClass {
        case ..<300: cap = 12
        case ..<400: cap = 15
        case ..<500: cap = 18
        case ..<600: cap = 21
        default: cap = 24
        }
        if unitsPerEm < 512 { cap = min(cap, 18) }
        return cap
    }
}

struct ParsedFont {
    let bytes: [UInt8]
    let faces: [FontFace]
    let isCollection: Bool

    /// 主面：优先非隐藏家族的 Regular，否则第一个非隐藏面，否则第一面。
    var primaryFaceIndex: Int {
        var firstPublic: Int? = nil
        for (i, f) in faces.enumerated() where !f.family.hasPrefix(".") {
            if firstPublic == nil { firstPublic = i }
            if FontBinary.classifyWeight(f.subfamily) == "regular" { return i }
        }
        return firstPublic ?? 0
    }

    func tableData(_ face: FontFace, _ tag: String) -> Data? {
        guard let r = face.tables[tag] else { return nil }
        return Data(bytes[r])
    }
}

// MARK: - 解析

enum FontBinary {

    static func parse(data: Data) throws -> ParsedFont {
        let bytes = [UInt8](data)
        guard bytes.count > 12 else { throw FontError.message("文件太小，不是有效字体") }
        let magic = tagString(bytes, 0)
        var faceOffsets: [Int] = []
        var isCollection = false
        if magic == "ttcf" {
            isCollection = true
            let num = Int(u32be(bytes, 8))
            guard num > 0, num < 512 else { throw FontError.message("TTC 面数异常") }
            for i in 0..<num {
                faceOffsets.append(Int(u32be(bytes, 12 + i * 4)))
            }
        } else {
            faceOffsets = [0]
        }
        var faces: [FontFace] = []
        for off in faceOffsets {
            faces.append(try parseFace(bytes: bytes, offset: off))
        }
        guard !faces.isEmpty else { throw FontError.message("没有可用的字体面") }
        return ParsedFont(bytes: bytes, faces: faces, isCollection: isCollection)
    }

    private static func parseFace(bytes: [UInt8], offset: Int) throws -> FontFace {
        guard offset + 12 <= bytes.count else { throw FontError.message("字体面偏移越界") }
        var face = FontFace()
        face.sfVersion = u32be(bytes, offset)
        let numTables = u16be(bytes, offset + 4)
        guard numTables > 0, numTables < 256 else { throw FontError.message("表数量异常") }
        for i in 0..<numTables {
            let rec = offset + 12 + i * 16
            let tag = tagString(bytes, rec)
            let tableOff = Int(u32be(bytes, rec + 8))
            let length = Int(u32be(bytes, rec + 12))
            guard tableOff >= 0, length >= 0, tableOff + length <= bytes.count else { continue }
            face.tables[tag] = tableOff..<(tableOff + length)
        }
        guard face.tables["head"] != nil, face.tables["maxp"] != nil else {
            throw FontError.message("缺少 head/maxp 表，不是有效字体")
        }
        if let head = face.tables["head"] {
            face.unitsPerEm = u16be(bytes, head.lowerBound + 18)
            face.indexToLocFormat = i16be(bytes, head.lowerBound + 50)
        }
        if let maxp = face.tables["maxp"] {
            face.numGlyphs = u16be(bytes, maxp.lowerBound + 4)
        }
        if let os2 = face.tables["OS/2"] {
            face.weightClass = u16be(bytes, os2.lowerBound + 4)
            face.isBoldFlag = (u16be(bytes, os2.lowerBound + 62) & 0x20) != 0
        }
        face.outlineType = face.tables["glyf"] != nil ? "glyf"
            : (face.tables["CFF "] != nil || face.tables["CFF2"] != nil ? "CFF" : "other")
        face.isCFF2 = face.tables["CFF "] == nil && face.tables["CFF2"] != nil
        face.hasColorGlyphs = face.tables["COLR"] != nil
        face.isVariable = face.tables["fvar"] != nil
        if let fvar = face.tables["fvar"] {
            let base = fvar.lowerBound
            let axesOffset = u16be(bytes, base + 4)
            let axisCount = u16be(bytes, base + 8)
            let axisSize = u16be(bytes, base + 10)
            for i in 0..<axisCount {
                let a = base + axesOffset + i * axisSize
                guard a + 20 <= bytes.count else { break }
                func fixed(_ off: Int) -> Double {
                    Double(Int32(bitPattern: u32be(bytes, off))) / 65536.0
                }
                face.axes.append(VariationAxis(
                    tag: tagString(bytes, a),
                    minValue: fixed(a + 4),
                    defaultValue: fixed(a + 8),
                    maxValue: fixed(a + 12)))
            }
        }
        // name 表
        let names = parseNames(bytes: bytes, face: face)
        face.family = names[16] ?? names[1] ?? ""
        face.subfamily = names[17] ?? names[2] ?? "Regular"
        face.fullName = names[4] ?? (face.family + " " + face.subfamily)
        face.postscriptName = names[6] ?? ""
        // cmap
        face.cmap = parseCmap(bytes: bytes, face: face)
        // loca
        if face.outlineType == "glyf", let loca = face.tables["loca"] {
            var offsets: [Int] = []
            offsets.reserveCapacity(face.numGlyphs + 1)
            if face.indexToLocFormat == 0 {
                for i in 0...face.numGlyphs {
                    offsets.append(u16be(bytes, loca.lowerBound + i * 2) * 2)
                }
            } else {
                for i in 0...face.numGlyphs {
                    offsets.append(Int(u32be(bytes, loca.lowerBound + i * 4)))
                }
            }
            face.locaOffsets = offsets
        }
        return face
    }

    /// name 表解析：优先 (3,1) UTF-16BE，其次 (0,*)，最后 (1,0) Mac Roman。
    private static func parseNames(bytes: [UInt8], face: FontFace) -> [Int: String] {
        guard let name = face.tables["name"] else { return [:] }
        let base = name.lowerBound
        let count = u16be(bytes, base + 2)
        let storage = base + u16be(bytes, base + 4)
        var best: [Int: (score: Int, value: String)] = [:]
        for i in 0..<count {
            let rec = base + 6 + i * 12
            guard rec + 12 <= bytes.count else { break }
            let platform = u16be(bytes, rec)
            let encoding = u16be(bytes, rec + 2)
            let language = u16be(bytes, rec + 4)
            let nameID = u16be(bytes, rec + 6)
            let length = u16be(bytes, rec + 8)
            let off = storage + u16be(bytes, rec + 10)
            guard off >= 0, off + length <= bytes.count, length > 0 else { continue }
            var score = 0
            var value: String? = nil
            if platform == 3 && encoding == 1 {
                score = language == 0x409 ? 100 : 60
                value = decodeUTF16BE(bytes, off, length)
            } else if platform == 0 {
                score = 80
                value = decodeUTF16BE(bytes, off, length)
            } else if platform == 1 && encoding == 0 {
                score = 40
                value = String(bytes: bytes[off..<(off + length)], encoding: .macOSRoman)
            }
            if let value = value, !value.isEmpty {
                if best[nameID] == nil || score > best[nameID]!.score {
                    best[nameID] = (score, value)
                }
            }
        }
        var out: [Int: String] = [:]
        for (k, v) in best { out[k] = v.value }
        return out
    }

    private static func decodeUTF16BE(_ bytes: [UInt8], _ off: Int, _ length: Int) -> String? {
        var units: [UInt16] = []
        var i = off
        while i + 1 < off + length {
            units.append(UInt16(u16be(bytes, i)))
            i += 2
        }
        return String(utf16CodeUnits: units, count: units.count)
    }

    private static func parseCmap(bytes: [UInt8], face: FontFace) -> Cmap {
        var cmap = Cmap()
        guard let table = face.tables["cmap"] else { return cmap }
        let base = table.lowerBound
        let num = u16be(bytes, base + 2)
        var bestScore = -1
        var bestOffset = 0
        for i in 0..<num {
            let rec = base + 4 + i * 8
            guard rec + 8 <= bytes.count else { break }
            let platform = u16be(bytes, rec)
            let encoding = u16be(bytes, rec + 2)
            let subOff = base + Int(u32be(bytes, rec + 4))
            guard subOff + 2 <= bytes.count else { continue }
            let format = u16be(bytes, subOff)
            guard [0, 4, 6, 12].contains(format) else { continue }
            var score = 0
            switch (platform, encoding) {
            case (3, 10): score = 100
            case (0, 6): score = 95
            case (0, 4): score = 90
            case (3, 1): score = 80
            case (0, 3): score = 70
            case (0, 1): score = 60
            case (1, 0): score = 10
            default: score = 30
            }
            if format == 12 { score += 5 }
            if score > bestScore {
                bestScore = score
                bestOffset = subOff
            }
        }
        guard bestScore >= 0 else { return cmap }
        cmap.offset = bestOffset
        cmap.format = u16be(bytes, bestOffset)
        switch cmap.format {
        case 4:
            let segCount = u16be(bytes, bestOffset + 6) / 2
            cmap.segCount = segCount
            let endBase = bestOffset + 14
            let startBase = endBase + segCount * 2 + 2
            let deltaBase = startBase + segCount * 2
            let rangeBase = deltaBase + segCount * 2
            cmap.idRangeOffsetBase = rangeBase
            for i in 0..<segCount {
                cmap.endCodes.append(u16be(bytes, endBase + i * 2))
                cmap.startCodes.append(u16be(bytes, startBase + i * 2))
                cmap.idDeltas.append(i16be(bytes, deltaBase + i * 2))
                cmap.idRangeOffsets.append(u16be(bytes, rangeBase + i * 2))
            }
        case 12:
            let nGroups = Int(u32be(bytes, bestOffset + 12))
            var groups: [(UInt32, UInt32, UInt32)] = []
            groups.reserveCapacity(min(nGroups, 200000))
            for i in 0..<nGroups {
                let g = bestOffset + 16 + i * 12
                guard g + 12 <= bytes.count else { break }
                groups.append((u32be(bytes, g), u32be(bytes, g + 4), u32be(bytes, g + 8)))
            }
            cmap.groups = groups.map { (start: $0.0, end: $0.1, gid: $0.2) }
        case 6:
            cmap.firstCode = u16be(bytes, bestOffset + 6)
            let count = u16be(bytes, bestOffset + 8)
            for i in 0..<count {
                cmap.glyphIds6.append(u16be(bytes, bestOffset + 10 + i * 2))
            }
        default:
            break
        }
        return cmap
    }

    // MARK: 字重分类（与 convert.py WEIGHT_KW 一致）

    static func classifyWeight(_ subfamily: String) -> String {
        let s = subfamily.lowercased()
        let keywords: [(String, String)] = [
            ("ultralight", "ultralight"), ("extralight", "ultralight"),
            ("thin", "thin"), ("light", "light"),
            ("semibold", "semibold"), ("demibold", "semibold"),
            ("medium", "medium"), ("bold", "bold"),
            ("heavy", "heavy"), ("extrabold", "heavy"), ("black", "heavy"),
            ("regular", "regular"), ("default", "regular"),
        ]
        for (kw, cat) in keywords where s.contains(kw) { return cat }
        return "regular"
    }

    static let weightFallback: [String: [String]] = [
        "ultralight": ["thin", "light", "regular"],
        "thin": ["ultralight", "light", "regular"],
        "light": ["thin", "regular", "ultralight"],
        "regular": ["medium", "light", "thin"],
        "medium": ["regular", "semibold", "light"],
        "semibold": ["bold", "medium", "heavy", "regular"],
        "bold": ["semibold", "heavy", "medium", "regular"],
        "heavy": ["bold", "semibold", "medium", "regular"],
    ]
}

// MARK: - glyf 轮廓与真实加粗（embolden.py 移植）

struct GlyphPoint {
    var x: Double
    var y: Double
    var onCurve: Bool
}

enum GlyphOutline {
    case empty
    case simple(points: [GlyphPoint], endPts: [Int])
    case composite(componentGIDs: [Int])
}

extension FontBinary {

    static func glyphRange(face: FontFace, gid: Int) -> Range<Int>? {
        guard let glyf = face.tables["glyf"],
              gid >= 0, gid + 1 < face.locaOffsets.count else { return nil }
        let start = glyf.lowerBound + face.locaOffsets[gid]
        let end = glyf.lowerBound + face.locaOffsets[gid + 1]
        guard start <= end, end <= glyf.upperBound else { return nil }
        return start..<end
    }

    static func parseGlyph(bytes: [UInt8], face: FontFace, gid: Int) -> GlyphOutline {
        guard let range = glyphRange(face: face, gid: gid), range.count >= 10 else {
            return .empty
        }
        let base = range.lowerBound
        let contours = i16be(bytes, base)
        if contours < 0 {
            var components: [Int] = []
            var p = base + 10
            var more = true
            var guardCount = 0
            while more && p + 4 <= range.upperBound && guardCount < 64 {
                let flags = u16be(bytes, p)
                components.append(u16be(bytes, p + 2))
                p += 4
                p += (flags & 0x0001) != 0 ? 4 : 2   // ARG_1_AND_2_ARE_WORDS
                if (flags & 0x0008) != 0 { p += 2 }        // WE_HAVE_A_SCALE
                else if (flags & 0x0040) != 0 { p += 4 }   // X_AND_Y_SCALE
                else if (flags & 0x0080) != 0 { p += 8 }   // 2_BY_2
                more = (flags & 0x0020) != 0               // MORE_COMPONENTS
                guardCount += 1
            }
            return .composite(componentGIDs: components)
        }
        guard contours > 0 else { return .empty }
        var endPts: [Int] = []
        for i in 0..<contours {
            endPts.append(u16be(bytes, base + 10 + i * 2))
        }
        guard let totalPoints = endPts.last.map({ $0 + 1 }), totalPoints > 0,
              totalPoints < 100000 else { return .empty }
        var p = base + 10 + contours * 2
        let instructionLength = u16be(bytes, p)
        p += 2 + instructionLength
        var flags: [Int] = []
        flags.reserveCapacity(totalPoints)
        while flags.count < totalPoints && p < range.upperBound {
            let flag = Int(bytes[p]); p += 1
            flags.append(flag)
            if (flag & 0x08) != 0 && p < range.upperBound {
                let repeatCount = Int(bytes[p]); p += 1
                for _ in 0..<repeatCount { flags.append(flag) }
            }
        }
        guard flags.count >= totalPoints else { return .empty }
        var xs: [Int] = []
        var x = 0
        for i in 0..<totalPoints {
            let flag = flags[i]
            if (flag & 0x02) != 0 {          // x-short
                guard p < range.upperBound else { return .empty }
                let v = Int(bytes[p]); p += 1
                x += (flag & 0x10) != 0 ? v : -v
            } else if (flag & 0x10) == 0 {   // int16 delta
                x += i16be(bytes, p); p += 2
            }
            xs.append(x)
        }
        var points: [GlyphPoint] = []
        var y = 0
        for i in 0..<totalPoints {
            let flag = flags[i]
            if (flag & 0x04) != 0 {          // y-short
                guard p < range.upperBound else { return .empty }
                let v = Int(bytes[p]); p += 1
                y += (flag & 0x20) != 0 ? v : -v
            } else if (flag & 0x20) == 0 {
                y += i16be(bytes, p); p += 2
            }
            points.append(GlyphPoint(x: Double(xs[i]), y: Double(y),
                                     onCurve: (flag & 0x01) != 0))
        }
        return .simple(points: points, endPts: endPts)
    }

    /// 沿角度平分线偏移轮廓点（与 embolden.py embolden_coords 一致）：
    /// strength>0 外扩加粗，strength<0 内缩变细，同一管线。
    /// 内缩安全钳制：单轮廓内缩量不超过其包围盒短边的 35%
    /// （细笔画轮廓短边≈笔画宽，防两侧交叉）；偏移后轮廓面积
    /// 符号翻转或塌缩到不足原面积 10% 时整轮廓回退原样，不崩坏。
    static func emboldenPoints(_ points: [GlyphPoint], endPts: [Int],
                               strength: Double) -> [GlyphPoint] {
        var out = points
        var start = 0
        for end in endPts {
            let n = end - start + 1
            if n >= 3 && strength != 0 {
                var area = 0.0
                var minX = Double.greatestFiniteMagnitude, maxX = -Double.greatestFiniteMagnitude
                var minY = Double.greatestFiniteMagnitude, maxY = -Double.greatestFiniteMagnitude
                for i in 0..<n {
                    let a = points[start + i]
                    let b = points[start + (i + 1) % n]
                    area += a.x * b.y - b.x * a.y
                    minX = min(minX, a.x); maxX = max(maxX, a.x)
                    minY = min(minY, a.y); maxY = max(maxY, a.y)
                }
                area /= 2
                // glyf 外轮廓顺时针（area<0），外法线取左法线；孔洞反之
                let sign = area < 0 ? 1.0 : -1.0
                var effStrength = strength
                if strength < 0 {
                    let shortSide = min(maxX - minX, maxY - minY)
                    effStrength = -min(-strength, shortSide * 0.35)
                }
                var contour = Array(points[start...end])
                for i in 0..<n {
                    let prev = points[start + (i - 1 + n) % n]
                    let cur = points[start + i]
                    let next = points[start + (i + 1) % n]
                    var normals: [(Double, Double)] = []
                    for (dx, dy) in [(cur.x - prev.x, cur.y - prev.y),
                                     (next.x - cur.x, next.y - cur.y)] {
                        let length = (dx * dx + dy * dy).squareRoot()
                        if length > 0 {
                            normals.append((sign * -dy / length, sign * dx / length))
                        }
                    }
                    if normals.isEmpty { continue }
                    let bx = normals.reduce(0) { $0 + $1.0 }
                    let by = normals.reduce(0) { $0 + $1.1 }
                    let bl = (bx * bx + by * by).squareRoot()
                    if bl < 1e-6 { continue }
                    let cosHalf = max(0.35, bl / Double(normals.count))
                    // 符号感知钳制：负强度时 min() 会反向放大位移，必须按幅度钳
                    let magnitude = min(abs(effStrength) / cosHalf, abs(effStrength) * 2.5)
                    let dist = effStrength < 0 ? -magnitude : magnitude
                    contour[i] = GlyphPoint(x: cur.x + bx / bl * dist,
                                            y: cur.y + by / bl * dist,
                                            onCurve: cur.onCurve)
                }
                // 内缩后校验：面积符号翻转或塌缩则回退原轮廓
                var newArea = 0.0
                for i in 0..<n {
                    let a = contour[i]
                    let b = contour[(i + 1) % n]
                    newArea += a.x * b.y - b.x * a.y
                }
                newArea /= 2
                let collapsed = strength < 0
                    && (newArea * area <= 0 || abs(newArea) < abs(area) * 0.1)
                if !collapsed {
                    for i in 0..<n { out[start + i] = contour[i] }
                }
            }
            start = end + 1
        }
        return out
    }

    /// 把简单字形编码回 glyf 字节（丢弃 hinting 指令，加粗后指令已不适用）。
    /// 使用 short/same/repeat 紧凑标志编码，CFF 转 glyf 的大字形集体积可控。
    static func encodeSimpleGlyph(points: [GlyphPoint], endPts: [Int]) -> Data {
        var data = Data()
        let xs = points.map { Int($0.x.rounded()) }
        let ys = points.map { Int($0.y.rounded()) }
        data.appendI16BE(endPts.count)
        data.appendI16BE(xs.min() ?? 0)
        data.appendI16BE(ys.min() ?? 0)
        data.appendI16BE(xs.max() ?? 0)
        data.appendI16BE(ys.max() ?? 0)
        for end in endPts { data.appendU16BE(end) }
        data.appendU16BE(0)  // instructionLength
        // 每点标志与 x/y 增量编码
        var flags: [UInt8] = []
        var xBytes = Data()
        var yBytes = Data()
        var prevX = 0, prevY = 0
        for (i, p) in points.enumerated() {
            var flag: UInt8 = p.onCurve ? 0x01 : 0
            let dx = xs[i] - prevX; prevX = xs[i]
            let dy = ys[i] - prevY; prevY = ys[i]
            if dx == 0 {
                flag |= 0x10                       // x-same
            } else if dx > 0 && dx <= 255 {
                flag |= 0x02 | 0x10                // x-short, positive
                xBytes.append(UInt8(dx))
            } else if dx < 0 && dx >= -255 {
                flag |= 0x02                       // x-short, negative
                xBytes.append(UInt8(-dx))
            } else {
                xBytes.appendI16BE(dx)
            }
            if dy == 0 {
                flag |= 0x20                       // y-same
            } else if dy > 0 && dy <= 255 {
                flag |= 0x04 | 0x20                // y-short, positive
                yBytes.append(UInt8(dy))
            } else if dy < 0 && dy >= -255 {
                flag |= 0x04                       // y-short, negative
                yBytes.append(UInt8(-dy))
            } else {
                yBytes.appendI16BE(dy)
            }
            flags.append(flag)
        }
        // repeat 压缩连续相同标志
        var i = 0
        while i < flags.count {
            var run = 1
            while i + run < flags.count && flags[i + run] == flags[i] && run < 256 {
                run += 1
            }
            if run > 1 {
                data.append(flags[i] | 0x08)
                data.append(UInt8(run - 1))
                i += run
            } else {
                data.append(flags[i])
                i += 1
            }
        }
        data.append(xBytes)
        data.append(yBytes)
        while data.count % 4 != 0 { data.append(0) }
        return data
    }

    /// 重建 glyf+loca：onlyGIDs 为 nil 时全字形加粗（转换），
    /// 否则只处理集合内字形（预览子集，其余原样拷贝）。
    /// 复合字形原样保留，其组件字形被加粗后效果自动传导。
    static func rebuildGlyf(bytes: [UInt8], face: FontFace, strength: Double,
                            onlyGIDs: Set<Int>?,
                            progress: ((Double) -> Void)? = nil)
        -> (glyf: Data, loca: Data) {
        var glyf = Data()
        if onlyGIDs == nil {
            glyf.reserveCapacity(face.tables["glyf"]?.count ?? 0)
        }
        var loca = Data()
        loca.reserveCapacity((face.numGlyphs + 1) * 4)
        for gid in 0..<face.numGlyphs {
            loca.appendU32BE(UInt32(glyf.count))
            guard let range = glyphRange(face: face, gid: gid), !range.isEmpty else {
                continue
            }
            let shouldProcess = onlyGIDs?.contains(gid) ?? true
            // 预览子集：集合外字形留空，不再整表拷贝（大字体每帧几十 MB）。
            if onlyGIDs != nil && !shouldProcess { continue }
            if shouldProcess, strength != 0,
               case .simple(let points, let endPts) = parseGlyph(bytes: bytes, face: face, gid: gid) {
                let emboldened = emboldenPoints(points, endPts: endPts, strength: strength)
                glyf.append(encodeSimpleGlyph(points: emboldened, endPts: endPts))
            } else {
                glyf.append(contentsOf: bytes[range])
                while glyf.count % 4 != 0 { glyf.append(0) }
            }
            if let progress = progress, gid % 512 == 0, face.numGlyphs > 0 {
                progress(Double(gid) / Double(face.numGlyphs))
            }
        }
        loca.appendU32BE(UInt32(glyf.count))
        return (glyf, loca)
    }

    /// 收集预览文本涉及的字形 ID（含复合字形的组件，递归展开）。
    static func glyphIDs(for text: String, bytes: [UInt8], face: FontFace) -> Set<Int> {
        var result: Set<Int> = [0]
        var queue: [Int] = []
        for scalar in text.unicodeScalars {
            let gid = face.cmap.glyphID(for: scalar.value, bytes: bytes)
            if gid > 0 && !result.contains(gid) {
                result.insert(gid)
                queue.append(gid)
            }
        }
        var depth = 0
        while !queue.isEmpty && depth < 4 {
            var next: [Int] = []
            for gid in queue {
                if case .composite(let components) = parseGlyph(bytes: bytes, face: face, gid: gid) {
                    for c in components where !result.contains(c) {
                        result.insert(c)
                        next.append(c)
                    }
                }
            }
            queue = next
            depth += 1
        }
        return result
    }
}

// MARK: - SFNT / TTC 组装（convert.py build_ttc 移植）

extension FontBinary {

    static func checksum(_ data: Data) -> UInt32 {
        var total: UInt32 = 0
        var i = 0
        while i < data.count {
            var word: UInt32 = 0
            for j in 0..<4 {
                word <<= 8
                if i + j < data.count { word |= UInt32(data[i + j]) }
            }
            total = total &+ word
            i += 4
        }
        return total
    }

    private static func searchParams(numTables: Int) -> (UInt16, UInt16, UInt16) {
        var p2 = 1, lg = 0
        while p2 * 2 <= numTables { p2 *= 2; lg += 1 }
        return (UInt16(p2 * 16), UInt16(lg), UInt16(numTables * 16 - p2 * 16))
    }

    /// 组装单面 SFNT（预览注册 / 提取 TTC 单面用）。
    static func assembleSFNT(sfVersion: UInt32, tables: [(String, Data)]) -> Data {
        let sorted = tables.sorted { $0.0 < $1.0 }
        let numTables = sorted.count
        var offset = 12 + numTables * 16
        var offsets: [Int] = []
        for (_, data) in sorted {
            offset = (offset + 3) & ~3
            offsets.append(offset)
            offset += data.count
        }
        var out = Data(count: offset)
        out.setU32BE(sfVersion, at: 0)
        out.setU16BE(numTables, at: 4)
        let (searchRange, entrySelector, rangeShift) = searchParams(numTables: numTables)
        out.setU16BE(Int(searchRange), at: 6)
        out.setU16BE(Int(entrySelector), at: 8)
        out.setU16BE(Int(rangeShift), at: 10)
        for (i, (tag, data)) in sorted.enumerated() {
            let rec = 12 + i * 16
            out.replaceSubrange(rec..<(rec + 4), with: Array(tag.utf8.prefix(4)))
            // head 表校验和按 checkSumAdjustment=0 计算
            var tableForChecksum = data
            if tag == "head" && tableForChecksum.count >= 12 {
                tableForChecksum.setU32BE(0, at: 8)
            }
            out.setU32BE(checksum(tableForChecksum), at: rec + 4)
            out.setU32BE(UInt32(offsets[i]), at: rec + 8)
            out.setU32BE(UInt32(data.count), at: rec + 12)
            out.replaceSubrange(offsets[i]..<(offsets[i] + data.count), with: data)
        }
        // head.checkSumAdjustment
        if let headIndex = sorted.firstIndex(where: { $0.0 == "head" }) {
            let headOff = offsets[headIndex]
            out.setU32BE(0, at: headOff + 8)
            let adjustment = UInt32(0xB1B0AFBA) &- checksum(out)
            out.setU32BE(adjustment, at: headOff + 8)
        }
        return out
    }

    /// 组装 TTC，表池按 TableBlob 身份去重（同一变体表只存一份）。
    static func buildTTC(faces: [(sfVersion: UInt32, tables: [(String, TableBlob)])]) -> Data {
        var pool: [TableBlob] = []
        var poolIndex: [ObjectIdentifier: Int] = [:]
        func idx(of blob: TableBlob) -> Int {
            let key = ObjectIdentifier(blob)
            if let existing = poolIndex[key] { return existing }
            poolIndex[key] = pool.count
            pool.append(blob)
            return pool.count - 1
        }
        var faceRefs: [(UInt32, [(String, Int, Int)])] = []
        for face in faces {
            let refs = face.tables
                .map { (tag: $0.0, pool: idx(of: $0.1), length: $0.1.data.count) }
                .sorted { $0.tag < $1.tag }
                .map { ($0.tag, $0.pool, $0.length) }
            faceRefs.append((face.sfVersion, refs))
        }
        let numFaces = faces.count
        var offset = 12 + 4 * numFaces
        var dirOffsets: [Int] = []
        for (_, refs) in faceRefs {
            dirOffsets.append(offset)
            offset += 12 + 16 * refs.count
        }
        offset = (offset + 3) & ~3
        var poolOffsets: [Int] = []
        for blob in pool {
            poolOffsets.append(offset)
            offset += (blob.data.count + 3) & ~3
        }
        var out = Data(count: offset)
        out.replaceSubrange(0..<4, with: Array("ttcf".utf8))
        out.setU16BE(1, at: 4)   // majorVersion 1.0（Python 核心写 2.0 但无 DSIG 字段区，iOS 可能更严格，改 1.0）
        out.setU16BE(0, at: 6)
        out.setU32BE(UInt32(numFaces), at: 8)
        for (i, dirOff) in dirOffsets.enumerated() {
            out.setU32BE(UInt32(dirOff), at: 12 + i * 4)
        }
        let checksums = pool.map { checksum($0.data) }
        for (faceIdx, (sfVersion, refs)) in faceRefs.enumerated() {
            let dirOff = dirOffsets[faceIdx]
            out.setU32BE(sfVersion, at: dirOff)
            out.setU16BE(refs.count, at: dirOff + 4)
            let (searchRange, entrySelector, rangeShift) = searchParams(numTables: refs.count)
            out.setU16BE(Int(searchRange), at: dirOff + 6)
            out.setU16BE(Int(entrySelector), at: dirOff + 8)
            out.setU16BE(Int(rangeShift), at: dirOff + 10)
            for (ti, (tag, poolIdx, length)) in refs.enumerated() {
                let rec = dirOff + 12 + ti * 16
                out.replaceSubrange(rec..<(rec + 4), with: Array(tag.utf8.prefix(4)))
                out.setU32BE(checksums[poolIdx], at: rec + 4)
                out.setU32BE(UInt32(poolOffsets[poolIdx]), at: rec + 8)
                out.setU32BE(UInt32(length), at: rec + 12)
            }
        }
        for (i, blob) in pool.enumerated() {
            out.replaceSubrange(poolOffsets[i]..<(poolOffsets[i] + blob.data.count),
                                with: blob.data)
        }
        return out
    }

    /// 程序化生成 name 表（templates.py build_name_table_bytes 移植，
    /// 不含 Apple 版权串）。
    static func buildNameTable(records: [(nameID: Int, value: String)],
                               zhSubfamily: String?) -> Data {
        struct Rec {
            let platform: Int, encoding: Int, language: Int, nameID: Int, data: Data
        }
        var recs: [Rec] = []
        for (nameID, value) in records {
            var utf16 = Data()
            for unit in value.utf16 { utf16.appendU16BE(Int(unit)) }
            recs.append(Rec(platform: 3, encoding: 1, language: 0x409, nameID: nameID, data: utf16))
            recs.append(Rec(platform: 0, encoding: 3, language: 0, nameID: nameID, data: utf16))
            let mac = Data(value.unicodeScalars.map { $0.value < 128 ? UInt8($0.value) : UInt8(0x3F) })
            recs.append(Rec(platform: 1, encoding: 0, language: 0, nameID: nameID, data: mac))
        }
        if let zh = zhSubfamily {
            var utf16 = Data()
            for unit in zh.utf16 { utf16.appendU16BE(Int(unit)) }
            recs.append(Rec(platform: 3, encoding: 1, language: 0x804, nameID: 17, data: utf16))
        }
        recs.sort {
            ($0.platform, $0.encoding, $0.language, $0.nameID)
                < ($1.platform, $1.encoding, $1.language, $1.nameID)
        }
        var out = Data()
        out.appendU16BE(0)
        out.appendU16BE(recs.count)
        out.appendU16BE(6 + recs.count * 12)
        var storage = Data()
        for rec in recs {
            out.appendU16BE(rec.platform)
            out.appendU16BE(rec.encoding)
            out.appendU16BE(rec.language)
            out.appendU16BE(rec.nameID)
            out.appendU16BE(rec.data.count)
            out.appendU16BE(storage.count)
            storage.append(rec.data)
        }
        out.append(storage)
        return out
    }
}

// MARK: - PingFang 模板清单（templates.py 移植）

struct FaceTemplate {
    let family: String
    let typoFamily: String
    let subfamily: String
    let weightClass: Int
    var postscriptName: String {
        family.replacingOccurrences(of: " ", with: "") + "-" + subfamily
    }
}

enum CompatLayer: String, CaseIterable {
    case ios9_17 = "ios9-17"
    case ios18_27 = "ios18-27"

    var outputName: String {
        switch self {
        case .ios9_17: return "PingFang.ttc"
        case .ios18_27: return "PingFangUI.ttc"
        }
    }
    var displayName: String {
        switch self {
        case .ios9_17: return "iOS 9–17"
        case .ios18_27: return "iOS 18–27"
        }
    }
    static func forCurrentSystem() -> CompatLayer {
        ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 18
            ? .ios18_27 : .ios9_17
    }
}

enum PingFangTemplates {
    private static let subfamilies: [String: [(String, Int)]] = [
        "ui": [("Regular", 400), ("Ultralight", 100), ("Thin", 200), ("Light", 300),
               ("Medium", 500), ("Semibold", 600), ("Bold", 700), ("Heavy", 800),
               ("Default", 400)],
        "plain": [("Regular", 400), ("Ultralight", 100), ("Thin", 200), ("Light", 300),
                  ("Medium", 500), ("Semibold", 600)],
        "dot": [("Regular", 400), ("Ultralight", 100), ("Thin", 200), ("Light", 300),
                ("Medium", 500), ("Semibold", 600), ("Bold", 700), ("Heavy", 800)],
    ]

    private static let subfamilyZH: [String: String] = [
        "Regular": "常规体", "Ultralight": "极细体", "Thin": "纤细体",
        "Light": "细体", "Medium": "中黑体", "Semibold": "中粗体",
        "Bold": "粗体", "Heavy": "特粗体", "Default": "常规体",
    ]

    private static func modernFamilies() -> [(String, String, String)] {
        var families: [(String, String, String)] = []
        for kind in ["UI Text", "UI Display", "UI Watch Text", "UI Watch Display"] {
            for (region, typo) in [("SC", "SC"), ("TC", "TC"), ("HK", "HK"), ("MO", "TC")] {
                families.append((".PingFang \(kind) \(region)", ".PingFang \(typo)", "ui"))
            }
        }
        for (region, typo) in [("SC", "SC"), ("TC", "TC"), ("HK", "HK"), ("MO", "TC")] {
            families.append(("PingFang \(region)", "PingFang \(typo)", "plain"))
        }
        for (region, typo) in [("SC", "SC"), ("TC", "TC"), ("HK", "HK"), ("MO", "TC")] {
            families.append((".PingFang \(region)", ".PingFang \(typo)", "dot"))
        }
        for (region, typo) in [("SC", "SC"), ("TC", "TC"), ("HK", "HK"), ("MO", "TC")] {
            families.append((".PingFang Watch \(region)", ".PingFang \(typo)", "dot"))
        }
        return families
    }

    private static let legacyFamilies: [(String, String, String)] = [
        ("PingFang SC", "PingFang SC", "plain"),
        ("PingFang TC", "PingFang TC", "plain"),
        ("PingFang HK", "PingFang HK", "plain"),
        (".PingFang SC", ".PingFang SC", "dot"),
        (".PingFang TC", ".PingFang TC", "dot"),
        (".PingFang HK", ".PingFang HK", "dot"),
    ]

    static func templates(for compat: CompatLayer) -> [FaceTemplate] {
        let families = compat == .ios9_17 ? legacyFamilies : modernFamilies()
        var out: [FaceTemplate] = []
        for (family, typo, kind) in families {
            for (sub, weight) in subfamilies[kind] ?? [] {
                out.append(FaceTemplate(family: family, typoFamily: typo,
                                        subfamily: sub, weightClass: weight))
            }
        }
        return out
    }

    static func nameTable(for tpl: FaceTemplate) -> Data {
        FontBinary.buildNameTable(records: [
            (1, tpl.family),
            (2, tpl.subfamily),
            (3, "\(tpl.family) \(tpl.subfamily); iFont-IPA rebuilt"),
            (4, "\(tpl.family) \(tpl.subfamily)"),
            (5, "1.000;iFont-IPA"),
            (6, tpl.postscriptName),
            (16, tpl.typoFamily),
            (17, tpl.subfamily),
        ], zhSubfamily: subfamilyZH[tpl.subfamily] ?? tpl.subfamily)
    }
}
