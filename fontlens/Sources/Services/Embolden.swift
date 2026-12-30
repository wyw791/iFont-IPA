import Foundation
import CoreText
import CoreGraphics

/// 真实轮廓加粗预览（移植自 iFont 的 FontBinary/PreviewEngine 管线，只取所需部分）。
/// - 静态 glyf：只对预览文本字形做真实轮廓外扩，子集重建后交给 CoreText；
/// - 可变字体：wght 轴实例化；
/// - CFF：原字形渲染，粗细不可调（界面明确提示）。禁止描边模拟。

// MARK: - 字节读写工具（大端，字体表用）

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
    var isVariable: Bool = false
    var axes: [VariationAxis] = []
    var hasColorGlyphs: Bool = false
    var cmap = Cmap()
    var indexToLocFormat: Int = 0
    var locaOffsets: [Int] = []         // 相对 glyf 表起始的偏移，numGlyphs+1 个

    var wghtAxis: VariationAxis? { axes.first { $0.tag == "wght" } }

    /// 粗细滑杆动态上限（em 千分比）。样本字体（字重 400、UPM 256 的粗圆体）
    /// 实测安全上限约 +16~+20‰，+36‰ 起孔洞糊死；已粗的字体上限更低。
    var emboldenCapPermille: Double {
        if outlineType != "glyf" && !isVariable { return 0 }
        var cap: Double
        switch weightClass {
        case 800...: cap = 10
        case 700...: cap = 12
        case 600...: cap = 16
        case 500...: cap = 20
        default: cap = 24
        }
        if unitsPerEm < 512 { cap = min(cap, 18) }
        if isVariable, let axis = wghtAxis {
            // 可变字体上限由 wght 轴范围决定（每 20‰ ≈ +400 字重）
            let headroom = (axis.maxValue - axis.defaultValue) / 20.0
            cap = max(0, min(30, headroom))
        }
        return cap
    }
}

// MARK: - 单面解析（只取加粗需要的字段）

struct ParsedFace {
    let bytes: [UInt8]
    let face: FontFace
}

enum FontBinary {

    /// 解析指定面（TTC 按 faceIndex 取面，单字体忽略 faceIndex）。
    static func parseFace(data: Data, faceIndex: Int) -> ParsedFace? {
        let bytes = [UInt8](data)
        guard bytes.count > 12 else { return nil }
        var offset = 0
        if tagString(bytes, 0) == "ttcf" {
            let num = Int(u32be(bytes, 8))
            guard num > 0, num < 512, faceIndex >= 0, faceIndex < num else { return nil }
            offset = Int(u32be(bytes, 12 + faceIndex * 4))
        }
        guard offset + 12 <= bytes.count else { return nil }
        var face = FontFace()
        face.sfVersion = u32be(bytes, offset)
        let numTables = u16be(bytes, offset + 4)
        guard numTables > 0, numTables < 256 else { return nil }
        for i in 0..<numTables {
            let rec = offset + 12 + i * 16
            let tag = tagString(bytes, rec)
            let tableOff = Int(u32be(bytes, rec + 8))
            let length = Int(u32be(bytes, rec + 12))
            guard tableOff >= 0, length >= 0, tableOff + length <= bytes.count else { continue }
            face.tables[tag] = tableOff..<(tableOff + length)
        }
        guard face.tables["head"] != nil, face.tables["maxp"] != nil else { return nil }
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
        face.cmap = parseCmap(bytes: bytes, face: face)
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
        return ParsedFace(bytes: bytes, face: face)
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

    /// 确保 hhea/OS2 垂直度量覆盖 head 全局 bbox（只扩不缩，与合并版
    /// FontEngine.ensureMetricCoverage 一致）。源字体/转换产物度量可能
    /// 比 bbox 紧（黄白熊 descent -63 < yMin -88），行盒按度量算时
    /// 字形上下会被裁，预览前先撑开到 bbox。
    static func ensureMetricCoverage(head: Data, hhea: inout Data?, os2: inout Data?) {
        guard head.count >= 44 else { return }
        let yMin = head.i16BE(at: 38)
        let yMax = head.i16BE(at: 42)
        if var h = hhea, h.count >= 10 {
            if h.i16BE(at: 4) < yMax { h.setI16BE(yMax, at: 4) }          // ascent
            if h.i16BE(at: 6) > yMin { h.setI16BE(yMin, at: 6) }          // descent
            hhea = h
        }
        if var o = os2, o.count >= 78 {
            if o.i16BE(at: 68) < yMax { o.setI16BE(yMax, at: 68) }        // sTypoAscender
            if o.i16BE(at: 70) > yMin { o.setI16BE(yMin, at: 70) }        // sTypoDescender
            if o.u16BE(at: 74) < yMax { o.setU16BE(max(0, yMax), at: 74) } // usWinAscent
            if o.u16BE(at: 76) < -yMin { o.setU16BE(max(0, -yMin), at: 76) } // usWinDescent
            os2 = o
        }
    }

    /// 生成单面 SFNT 预览数据。permille=0 或 CFF/可变时返回原面数据；
    /// glyf 时只加粗 text 涉及字形（真实轮廓外扩，与 iFont 同管线）。
    static func previewFontData(parsed: ParsedFace,
                                emboldenPermille: Double, text: String) -> Data {
        let face = parsed.face
        var tables: [(String, Data)] = face.tables.map {
            ($0.key, Data(parsed.bytes[$0.value]))
        }
        if emboldenPermille != 0 && face.outlineType == "glyf" && !face.isVariable {
            let strength = emboldenPermille / 1000.0 * Double(face.unitsPerEm)
            let gids = glyphIDs(for: text, bytes: parsed.bytes, face: face)
            let rebuilt = rebuildGlyf(bytes: parsed.bytes, face: face,
                                      strength: strength, onlyGIDs: gids)
            tables = tables.map { (tag, data) in
                if tag == "glyf" { return (tag, rebuilt.glyf) }
                if tag == "loca" { return (tag, rebuilt.loca) }
                if tag == "head" {
                    var head = data
                    head.setI16BE(1, at: 50)  // indexToLocFormat=long
                    return (tag, head)
                }
                return (tag, data)
            }
        }
        // 预览防裁切：度量撑开到覆盖 bbox（转换产物/源字体度量偏紧时，
        // SwiftUI 按 ascent+descent 算行盒会切掉字形上下）。
        if let head = tables.first(where: { $0.0 == "head" })?.1 {
            var hhea = tables.first(where: { $0.0 == "hhea" })?.1
            var os2 = tables.first(where: { $0.0 == "OS/2" })?.1
            ensureMetricCoverage(head: head, hhea: &hhea, os2: &os2)
            tables = tables.map { (tag, data) in
                if tag == "hhea", let hhea = hhea { return (tag, hhea) }
                if tag == "OS/2", let os2 = os2 { return (tag, os2) }
                return (tag, data)
            }
        }
        return assembleSFNT(sfVersion: face.sfVersion, tables: tables)
    }
}

// MARK: - glyf 轮廓与真实加粗（iFont embolden 管线移植）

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

    /// 沿角度平分线外扩轮廓点（与 embolden.py embolden_coords 完全一致）。
    static func emboldenPoints(_ points: [GlyphPoint], endPts: [Int],
                               strength: Double) -> [GlyphPoint] {
        var out = points
        var start = 0
        for end in endPts {
            let n = end - start + 1
            if n >= 3 && strength != 0 {
                var area = 0.0
                for i in 0..<n {
                    let a = points[start + i]
                    let b = points[start + (i + 1) % n]
                    area += a.x * b.y - b.x * a.y
                }
                area /= 2
                // glyf 外轮廓顺时针（area<0），外法线取左法线；孔洞反之
                let sign = area < 0 ? 1.0 : -1.0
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
                    let dist = min(strength / cosHalf, strength * 2.5)
                    out[start + i] = GlyphPoint(x: cur.x + bx / bl * dist,
                                                y: cur.y + by / bl * dist,
                                                onCurve: cur.onCurve)
                }
            }
            start = end + 1
        }
        return out
    }

    /// 把简单字形编码回 glyf 字节（丢弃 hinting 指令，加粗后指令已不适用）。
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
        for p in points { data.append(p.onCurve ? 1 : 0) }
        var prevX = 0
        for v in xs { data.appendI16BE(v - prevX); prevX = v }
        var prevY = 0
        for v in ys { data.appendI16BE(v - prevY); prevY = v }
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
        glyf.reserveCapacity(face.tables["glyf"]?.count ?? 0)
        var loca = Data()
        loca.reserveCapacity((face.numGlyphs + 1) * 4)
        for gid in 0..<face.numGlyphs {
            loca.appendU32BE(UInt32(glyf.count))
            guard let range = glyphRange(face: face, gid: gid), !range.isEmpty else {
                continue
            }
            let shouldProcess = onlyGIDs?.contains(gid) ?? true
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

// MARK: - SFNT 组装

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
}

// MARK: - 预览字体提供者（节流重建，拖滑杆实时预览）

/// 当前选中字体的预览 CTFont（基准字号 30，视图按需缩放）。
/// 粗细变化 60ms 节流、0.5‰ 量化后在后台重建子集字形。
final class PreviewFontProvider: ObservableObject {
    @Published private(set) var ctFont: CTFont? = nil
    @Published private(set) var outlineType: String = "other"
    @Published private(set) var isVariable: Bool = false
    @Published private(set) var emboldenCap: Double = 0

    static let baseSize: CGFloat = 30

    private let queue = DispatchQueue(label: "fontlens.preview", qos: .userInitiated)
    private var pendingWork: DispatchWorkItem? = nil
    private var generation = 0
    private var lastKey: String = ""
    private var cachedEntryID: String? = nil
    private var cachedParsed: ParsedFace? = nil
    private var pendingParams: (entryID: String, permille: Double, text: String)? = nil

    var weightAdjustable: Bool { emboldenCap > 0 }

    /// entry 变化时调用：后台读文件并解析（大 TTC 不卡界面）。
    func load(entry: FontEntry?, store: FontStore) {
        generation += 1
        let gen = generation
        lastKey = ""
        guard let entry = entry else {
            ctFont = nil
            cachedEntryID = nil
            cachedParsed = nil
            return
        }
        if cachedEntryID == entry.id, cachedParsed != nil { return }
        queue.async { [weak self] in
            guard let self = self else { return }
            let parsed = store.data(for: entry).flatMap {
                FontBinary.parseFace(data: $0, faceIndex: entry.faceIndex)
            }
            DispatchQueue.main.async {
                guard self.generation == gen else { return }
                self.cachedEntryID = entry.id
                self.cachedParsed = parsed
                self.outlineType = parsed?.face.outlineType ?? "other"
                self.isVariable = parsed?.face.isVariable ?? false
                self.emboldenCap = parsed?.face.emboldenCapPermille ?? 0
                self.lastKey = ""
                if let pending = self.pendingParams, pending.entryID == entry.id {
                    self.update(entryID: pending.entryID,
                                emboldenPermille: pending.permille,
                                text: pending.text)
                }
            }
        }
    }

    /// 请求更新预览。text 应包含所有场景展示的字符，保证子集加粗全覆盖。
    func update(entryID: String?, emboldenPermille: Double, text: String) {
        guard let entryID = entryID else { return }
        pendingParams = (entryID, emboldenPermille, text)
        guard cachedEntryID == entryID, let parsed = cachedParsed else { return }
        let rounded = (emboldenPermille * 2).rounded() / 2
        let key = "\(entryID)|\(rounded)|\(text.hashValue)"
        guard key != lastKey else { return }
        lastKey = key
        generation += 1
        let gen = generation
        pendingWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            let face = parsed.face
            var font: CTFont? = nil
            if face.isVariable, let axis = face.wghtAxis {
                // 可变字体：wght 轴（每 20‰ ≈ +400 字重，钳制在轴范围内）
                let data = FontBinary.previewFontData(
                    parsed: parsed, emboldenPermille: 0, text: text)
                if let base = Self.makeCTFont(data: data, size: Self.baseSize) {
                    let target = min(axis.maxValue,
                                     max(axis.minValue,
                                         axis.defaultValue + rounded * 20))
                    font = Self.variationFont(base: base, wght: target,
                                              size: Self.baseSize) ?? base
                }
            } else {
                let data = FontBinary.previewFontData(
                    parsed: parsed, emboldenPermille: rounded, text: text)
                font = Self.makeCTFont(data: data, size: Self.baseSize)
            }
            DispatchQueue.main.async {
                guard self.generation == gen else { return }
                self.ctFont = font
            }
        }
        pendingWork = work
        queue.asyncAfter(deadline: .now() + 0.06, execute: work)
    }

    static func makeCTFont(data: Data, size: CGFloat) -> CTFont? {
        guard let provider = CGDataProvider(data: data as CFData),
              let cgFont = CGFont(provider) else { return nil }
        return CTFontCreateWithGraphicsFont(cgFont, size, nil, nil)
    }

    /// wght 轴实例化：kCTFontVariationAttribute，轴 ID 为 'wght' 的 FourCC。
    static func variationFont(base: CTFont, wght: Double, size: CGFloat) -> CTFont? {
        let axisID: UInt32 = 0x77676874  // 'wght'
        let variation: [UInt32: Double] = [axisID: wght]
        let attributes: [CFString: Any] = [kCTFontVariationAttribute: variation]
        let descriptor = CTFontDescriptorCreateWithAttributes(attributes as CFDictionary)
        return CTFontCreateCopyWithAttributes(base, size, nil, descriptor)
    }

    /// 缩放到指定字号（保留变体属性）。
    static func scaled(_ font: CTFont, size: CGFloat) -> CTFont {
        CTFontCreateCopyWithAttributes(font, size, nil, nil)
    }
}
