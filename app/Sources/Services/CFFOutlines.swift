import Foundation

/// CFF（Type2 charstring）轮廓解析与转 glyf。
///
/// 原作者 iFont 的「粗细」只是改 OS/2 usWeightClass 元数据 + 预览描边
/// 模拟，字形本身不变；本实现把 CFF 三次贝塞尔轮廓真实解析出来，
/// 细分逼近为二次贝塞尔（glyf 格式），再走与 glyf 字体完全相同的
/// embolden 外扩/内缩管线，预览与转换所见即所得，不做描边模拟。
///
/// 支持：CFF 1.0 header/INDEX/Top DICT、charset 格式 0/1/2、
/// CID（ROS/FDArray/FDSelect 格式 0/3）与非 CID、String INDEX、
/// GlobalSubr/LocalSubr、Type2 全部轮廓算子与 flex 系列、
/// hintmask/cntrmask 跳过、255 定点数、旧式 seac（ASCII 范围）。
/// 不支持：CFF2（可变 CFF）——明确报错，不模拟。

enum CFFOutlines {

    // MARK: - 对外入口

    struct GlyfBuild {
        var glyf: Data
        var loca: Data
        var maxPoints: Int
        var maxContours: Int
    }

    /// 把 CFF 面转成 glyf+loca 并应用粗细偏移。
    /// onlyGIDs 为 nil 时全字形转换（转换管线），否则只处理集合内字形、
    /// 其余字形留空（预览子集：cmap 仍指向原 gid，展示字形有轮廓即可）。
    static func buildGlyf(bytes: [UInt8], face: FontFace, strength: Double,
                          onlyGIDs: Set<Int>?,
                          progress: ((Double) -> Void)? = nil) throws -> GlyfBuild {
        guard let cffRange = face.tables["CFF "] else {
            throw FontError.message("缺少 CFF 表，无法转换轮廓")
        }
        let font = try parsedCFF(bytes: bytes, range: cffRange,
                                 numGlyphs: face.numGlyphs, unitsPerEm: face.unitsPerEm)
        var glyf = Data()
        var loca = Data()
        loca.reserveCapacity((face.numGlyphs + 1) * 4)
        var maxPoints = 0
        var maxContours = 0
        for gid in 0..<face.numGlyphs {
            loca.appendU32BE(UInt32(glyf.count))
            let shouldProcess = onlyGIDs?.contains(gid) ?? true
            if shouldProcess {
                let outline = try font.outline(gid: gid, cmap: face.cmap, bytes: bytes)
                if !outline.points.isEmpty {
                    var points = outline.points
                    if strength != 0 {
                        points = FontBinary.emboldenPoints(points, endPts: outline.endPts,
                                                           strength: strength)
                    }
                    glyf.append(FontBinary.encodeSimpleGlyph(points: points,
                                                             endPts: outline.endPts))
                    while glyf.count % 4 != 0 { glyf.append(0) }   // 字形 4 字节对齐
                    maxPoints = max(maxPoints, points.count)
                    maxContours = max(maxContours, outline.endPts.count)
                }
            }
            if let progress = progress, gid % 512 == 0, face.numGlyphs > 0 {
                progress(Double(gid) / Double(face.numGlyphs))
            }
        }
        loca.appendU32BE(UInt32(glyf.count))
        return GlyfBuild(glyf: glyf, loca: loca,
                         maxPoints: maxPoints, maxContours: maxContours)
    }

    /// maxp 0.5（CFF）→ 1.0（glyf）补齐字段。
    static func patchedMaxp(_ original: Data?, numGlyphs: Int,
                            maxPoints: Int, maxContours: Int) -> Data {
        var maxp = Data(count: 32)
        if let original = original {
            maxp.replaceSubrange(0..<min(32, original.count),
                                 with: original.prefix(min(32, original.count)))
        }
        maxp.setU32BE(0x00010000, at: 0)          // version 1.0
        maxp.setU16BE(numGlyphs, at: 4)
        maxp.setU16BE(min(65535, maxPoints), at: 6)
        maxp.setU16BE(min(65535, maxContours), at: 8)
        maxp.setU16BE(0, at: 10)                  // maxCompositePoints（已展开为简单字形）
        maxp.setU16BE(0, at: 12)                  // maxCompositeContours
        maxp.setU16BE(1, at: 14)                  // maxZones
        // 16...30 hinting 相关清零（丢弃指令）
        for off in stride(from: 16, through: 30, by: 2) { maxp.setU16BE(0, at: off) }
        return maxp
    }

    // MARK: - 解析缓存（预览拖动时避免反复解析 INDEX）

    private static let cacheLock = NSLock()
    private static var cachedKey: String = ""
    private static var cachedFont: CFFFont? = nil

    /// 切换/删除字体时释放缓存的 CFF 表副本（单份上限，防常驻几十 MB）。
    static func clearCache() {
        cacheLock.lock()
        cachedKey = ""
        cachedFont = nil
        cacheLock.unlock()
    }

    private static func parsedCFF(bytes: [UInt8], range: Range<Int>,
                                  numGlyphs: Int, unitsPerEm: Int) throws -> CFFFont {
        // 指纹：表位置/长度 + 头尾采样，避免不同字体误命中
        var sample: [UInt8] = []
        for i in stride(from: range.lowerBound, to: min(range.lowerBound + 64, range.upperBound), by: 1) {
            sample.append(bytes[i])
        }
        let tailStart = max(range.lowerBound, range.upperBound - 64)
        for i in tailStart..<range.upperBound { sample.append(bytes[i]) }
        let key = "\(range.lowerBound)|\(range.count)|\(numGlyphs)|"
            + sample.map { String($0) }.joined(separator: ",")
        cacheLock.lock()
        if key == cachedKey, let font = cachedFont {
            cacheLock.unlock()
            return font
        }
        cacheLock.unlock()
        let font = try CFFFont(bytes: Array(bytes[range]),
                               numGlyphs: numGlyphs, unitsPerEm: unitsPerEm)
        cacheLock.lock()
        cachedKey = key
        cachedFont = font
        cacheLock.unlock()
        return font
    }
}

// MARK: - CFF 结构解析

private final class CFFFont {
    let bytes: [UInt8]                 // CFF 表字节
    let numGlyphs: Int
    let unitsPerEm: Int
    let charStrings: [Range<Int>]
    let globalSubrs: [Range<Int>]
    /// 每个 FD 的 LocalSubr（非 CID 时只有一个元素）
    let fdLocalSubrs: [[Range<Int>]]
    /// 每个 FD 的坐标缩放（FontMatrix 与 head UPM 不一致时修正）
    let fdScale: [Double]
    let fdSelect: [Int]?               // CID 时 gid -> FD 索引
    let sidByGID: [Int]                // charset（非 CID 时 gid -> SID，seac 用）

    init(bytes: [UInt8], numGlyphs: Int, unitsPerEm: Int) throws {
        self.bytes = bytes
        self.numGlyphs = numGlyphs
        self.unitsPerEm = unitsPerEm
        guard bytes.count > 4 else { throw FontError.message("CFF 表过小") }
        guard bytes[0] == 1 else {
            throw FontError.message("仅支持 CFF 1.0，CFF2 可变字体暂不支持真实粗细调整")
        }
        let headerSize = Int(bytes[2])
        var pos = headerSize
        let (_, afterName) = Self.parseIndex(bytes, pos); pos = afterName
        let (topDicts, afterTop) = Self.parseIndex(bytes, pos); pos = afterTop
        let (_, afterString) = Self.parseIndex(bytes, pos); pos = afterString
        let (gsubrs, _) = Self.parseIndex(bytes, pos)
        self.globalSubrs = gsubrs
        guard let topRange = topDicts.first else {
            throw FontError.message("CFF 缺少 Top DICT")
        }
        let top = Self.parseDict(bytes, topRange)
        guard let csOff = top[17]?.first else {
            throw FontError.message("CFF 缺少 CharStrings")
        }
        let (charStrings, _) = Self.parseIndex(bytes, Int(csOff))
        guard !charStrings.isEmpty else { throw FontError.message("CFF CharStrings 为空") }
        self.charStrings = charStrings

        // charset（格式 0/1/2；预定义 0/1/2 跳过映射）
        var sids = [Int](repeating: 0, count: max(numGlyphs, charStrings.count))
        if let charsetOff = top[15]?.first, Int(charsetOff) > 2 {
            sids = Self.parseCharset(bytes, offset: Int(charsetOff),
                                     count: sids.count)
        }
        self.sidByGID = sids

        let isCID = top[1230] != nil    // ROS
        if isCID, let fdArrayOff = top[1236]?.first {
            let (fdDicts, _) = Self.parseIndex(bytes, Int(fdArrayOff))
            var allSubrs: [[Range<Int>]] = []
            var scales: [Double] = []
            for fdRange in fdDicts {
                let fd = Self.parseDict(bytes, fdRange)
                scales.append(Self.scale(fontMatrix: fd[1207]?.first,
                                         unitsPerEm: unitsPerEm))
                allSubrs.append(Self.localSubrs(bytes, dict: fd))
            }
            self.fdLocalSubrs = allSubrs.isEmpty ? [[]] : allSubrs
            self.fdScale = scales.isEmpty ? [1] : scales
            if let fdSelectOff = top[1237]?.first {
                self.fdSelect = Self.parseFDSelect(bytes, offset: Int(fdSelectOff),
                                                   numGlyphs: numGlyphs)
            } else {
                self.fdSelect = nil
            }
        } else {
            self.fdLocalSubrs = [Self.localSubrs(bytes, dict: top)]
            self.fdScale = [Self.scale(fontMatrix: top[1207]?.first,
                                       unitsPerEm: unitsPerEm)]
            self.fdSelect = nil
        }
    }

    private static func scale(fontMatrix first: Double?, unitsPerEm: Int) -> Double {
        guard let m = first, m > 0 else { return 1 }
        // glyf 坐标 = charstring 坐标 × FontMatrix[0] × UPM
        let factor = m * Double(unitsPerEm)
        return (factor > 0.25 && factor < 4) ? factor : 1
    }

    private static func localSubrs(_ bytes: [UInt8], dict: [Int: [Double]]) -> [Range<Int>] {
        guard let priv = dict[18], priv.count >= 2 else { return [] }
        let size = Int(priv[0]), off = Int(priv[1])
        guard off >= 0, off + size <= bytes.count, size > 0 else { return [] }
        let privDict = parseDict(bytes, off..<(off + size))
        guard let subrsOff = privDict[19]?.first else { return [] }
        let (subrs, _) = parseIndex(bytes, off + Int(subrsOff))
        return subrs
    }

    /// INDEX：返回各条目字节范围与 INDEX 结束位置。
    static func parseIndex(_ bytes: [UInt8], _ offset: Int) -> ([Range<Int>], Int) {
        guard offset >= 0, offset + 2 <= bytes.count else { return ([], offset) }
        let count = u16be(bytes, offset)
        if count == 0 { return ([], offset + 2) }
        guard offset + 3 <= bytes.count else { return ([], offset) }
        let offSize = Int(bytes[offset + 2])
        guard offSize >= 1, offSize <= 4 else { return ([], offset) }
        var offsets: [Int] = []
        var p = offset + 3
        for _ in 0...(count) {
            guard p + offSize <= bytes.count else { return ([], offset) }
            var v = 0
            for j in 0..<offSize { v = (v << 8) | Int(bytes[p + j]) }
            offsets.append(v)
            p += offSize
        }
        let base = p - 1
        var items: [Range<Int>] = []
        items.reserveCapacity(count)
        for i in 0..<count {
            let start = base + offsets[i]
            let end = base + offsets[i + 1]
            guard start >= 0, start <= end, end <= bytes.count else {
                items.append(0..<0)
                continue
            }
            items.append(start..<end)
        }
        return (items, base + (offsets.last ?? 1))
    }

    /// DICT 解析：操作数栈 + 算子（12 xx 编码为 1200+xx）。
    static func parseDict(_ bytes: [UInt8], _ range: Range<Int>) -> [Int: [Double]] {
        var ops: [Int: [Double]] = [:]
        var stack: [Double] = []
        var i = range.lowerBound
        while i < range.upperBound {
            let v = Int(bytes[i])
            if v <= 21 {
                var op = v
                i += 1
                if op == 12, i < range.upperBound {
                    op = 1200 + Int(bytes[i])
                    i += 1
                }
                ops[op] = stack
                stack = []
            } else if v == 28, i + 2 < range.upperBound {
                stack.append(Double(i16be(bytes, i + 1))); i += 3
            } else if v == 29, i + 4 < range.upperBound {
                stack.append(Double(Int32(bitPattern: u32be(bytes, i + 1)))); i += 5
            } else if v == 30 {
                i += 1
                var s = ""
                var done = false
                while i < range.upperBound && !done {
                    let byte = bytes[i]; i += 1
                    for nib in [byte >> 4, byte & 0x0F] {
                        switch nib {
                        case 0...9: s += String(nib)
                        case 10: s += "."
                        case 11: s += "E"
                        case 12: s += "E-"
                        case 14: s += "-"
                        case 15: done = true
                        default: break
                        }
                    }
                }
                stack.append(Double(s) ?? 0)
            } else if (32...246).contains(v) {
                stack.append(Double(v - 139)); i += 1
            } else if (247...250).contains(v), i + 1 < range.upperBound {
                stack.append(Double((v - 247) * 256 + Int(bytes[i + 1]) + 108)); i += 2
            } else if (251...254).contains(v), i + 1 < range.upperBound {
                stack.append(Double(-(v - 251) * 256 - Int(bytes[i + 1]) - 108)); i += 2
            } else {
                i += 1
            }
        }
        return ops
    }

    private static func parseCharset(_ bytes: [UInt8], offset: Int, count: Int) -> [Int] {
        var sids = [Int](repeating: 0, count: count)
        guard offset < bytes.count, count > 1 else { return sids }
        let format = Int(bytes[offset])
        var gid = 1
        switch format {
        case 0:
            var p = offset + 1
            while gid < count, p + 2 <= bytes.count {
                sids[gid] = u16be(bytes, p); p += 2; gid += 1
            }
        case 1, 2:
            var p = offset + 1
            while gid < count, p + 3 <= bytes.count {
                let first = u16be(bytes, p); p += 2
                let nLeft: Int
                if format == 1 {
                    nLeft = Int(bytes[p]); p += 1
                } else {
                    guard p + 2 <= bytes.count else { break }
                    nLeft = u16be(bytes, p); p += 2
                }
                for k in 0...nLeft where gid < count {
                    sids[gid] = first + k
                    gid += 1
                }
            }
        default:
            break
        }
        return sids
    }

    private static func parseFDSelect(_ bytes: [UInt8], offset: Int,
                                      numGlyphs: Int) -> [Int] {
        var select = [Int](repeating: 0, count: numGlyphs)
        guard offset < bytes.count else { return select }
        let format = Int(bytes[offset])
        if format == 0 {
            for gid in 0..<numGlyphs where offset + 1 + gid < bytes.count {
                select[gid] = Int(bytes[offset + 1 + gid])
            }
        } else if format == 3 {
            let nRanges = u16be(bytes, offset + 1)
            var p = offset + 3
            var ranges: [(first: Int, fd: Int)] = []
            for _ in 0..<nRanges {
                guard p + 3 <= bytes.count else { break }
                ranges.append((u16be(bytes, p), Int(bytes[p + 2])))
                p += 3
            }
            let sentinel = u16be(bytes, p)
            for (i, range) in ranges.enumerated() {
                let end = i + 1 < ranges.count ? ranges[i + 1].first : sentinel
                for gid in range.first..<min(end, numGlyphs) where gid >= 0 {
                    select[gid] = range.fd
                }
            }
        }
        return select
    }

    // MARK: 字形轮廓

    func outline(gid: Int, cmap: Cmap, bytes fontBytes: [UInt8]) throws
        -> (points: [GlyphPoint], endPts: [Int]) {
        guard gid >= 0, gid < charStrings.count else { return ([], []) }
        let fd = fdSelect.flatMap { gid < $0.count ? $0[gid] : nil } ?? 0
        let localSubrs = fd < fdLocalSubrs.count ? fdLocalSubrs[fd] : []
        let scale = fd < fdScale.count ? fdScale[fd] : 1
        let interp = Type2Interpreter(cff: self, localSubrs: localSubrs,
                                      scale: scale, cmap: cmap, fontBytes: fontBytes)
        try interp.run(charStrings[gid], depth: 0)
        return interp.result()
    }

    fileprivate func subrBias(_ count: Int) -> Int {
        count < 1240 ? 107 : (count < 33900 ? 1131 : 32768)
    }
}

// MARK: - Type2 charstring 解释器

private final class Type2Interpreter {
    private let cff: CFFFont
    private let localSubrs: [Range<Int>]
    private let scale: Double
    private let cmap: Cmap
    private let fontBytes: [UInt8]

    private var stack: [Double] = []
    private var contours: [[GlyphPoint]] = []
    private var current: [GlyphPoint]? = nil
    private var x = 0.0
    private var y = 0.0
    private var widthConsumed = false
    private var stemCount = 0
    private var ended = false

    init(cff: CFFFont, localSubrs: [Range<Int>], scale: Double,
         cmap: Cmap, fontBytes: [UInt8]) {
        self.cff = cff
        self.localSubrs = localSubrs
        self.scale = scale
        self.cmap = cmap
        self.fontBytes = fontBytes
    }

    func result() -> (points: [GlyphPoint], endPts: [Int]) {
        closeContour()
        var points: [GlyphPoint] = []
        var endPts: [Int] = []
        for contour in contours where contour.count >= 2 {
            points.append(contentsOf: contour)
            endPts.append(points.count - 1)
        }
        return (points, endPts)
    }

    private func closeContour() {
        guard var contour = current else { return }
        current = nil
        // 去掉与起点重合的闭合点（glyf 轮廓隐式闭合）
        if contour.count > 1, let first = contour.first, let last = contour.last,
           abs(last.x - first.x) < 0.5, abs(last.y - first.y) < 0.5 {
            contour.removeLast()
        }
        if contour.count >= 2 { contours.append(contour) }
    }

    private func moveTo(_ nx: Double, _ ny: Double) {
        closeContour()
        x = nx; y = ny
        current = [GlyphPoint(x: nx * scale, y: ny * scale, onCurve: true)]
    }

    private func lineTo(_ nx: Double, _ ny: Double) {
        if current == nil { moveTo(x, y) }
        x = nx; y = ny
        current?.append(GlyphPoint(x: nx * scale, y: ny * scale, onCurve: true))
    }

    /// 三次贝塞尔 → 二次细分逼近：误差超阈值（约 2/1000 em）时对半细分。
    private func curveTo(_ x1: Double, _ y1: Double,
                         _ x2: Double, _ y2: Double,
                         _ x3: Double, _ y3: Double) {
        if current == nil { moveTo(x, y) }
        let tol = max(1.0, Double(cff.unitsPerEm) * 0.002) / max(scale, 0.0001)
        appendCubic(p0: (x, y), p1: (x1, y1), p2: (x2, y2), p3: (x3, y3),
                    tol: tol, depth: 0)
        x = x3; y = y3
    }

    private func appendCubic(p0: (Double, Double), p1: (Double, Double),
                             p2: (Double, Double), p3: (Double, Double),
                             tol: Double, depth: Int) {
        // 二次控制点取使中点重合的解：q = (3(p1+p2) - p0 - p3) / 4
        let q = ((3 * (p1.0 + p2.0) - p0.0 - p3.0) / 4,
                 (3 * (p1.1 + p2.1) - p0.1 - p3.1) / 4)
        // 在 t=0.25/0.75 处比较三次与二次曲线偏差
        func cubic(_ t: Double) -> (Double, Double) {
            let u = 1 - t
            return (u*u*u*p0.0 + 3*u*u*t*p1.0 + 3*u*t*t*p2.0 + t*t*t*p3.0,
                    u*u*u*p0.1 + 3*u*u*t*p1.1 + 3*u*t*t*p2.1 + t*t*t*p3.1)
        }
        func quad(_ t: Double) -> (Double, Double) {
            let u = 1 - t
            return (u*u*p0.0 + 2*u*t*q.0 + t*t*p3.0,
                    u*u*p0.1 + 2*u*t*q.1 + t*t*p3.1)
        }
        var maxErr = 0.0
        for t in [0.25, 0.75] {
            let c = cubic(t), d = quad(t)
            maxErr = max(maxErr, hypot(c.0 - d.0, c.1 - d.1))
        }
        if maxErr > tol && depth < 6 {
            func mid(_ a: (Double, Double), _ b: (Double, Double)) -> (Double, Double) {
                ((a.0 + b.0) / 2, (a.1 + b.1) / 2)
            }
            let ab = mid(p0, p1), bc = mid(p1, p2), cd = mid(p2, p3)
            let abc = mid(ab, bc), bcd = mid(bc, cd), m = mid(abc, bcd)
            appendCubic(p0: p0, p1: ab, p2: abc, p3: m, tol: tol, depth: depth + 1)
            appendCubic(p0: m, p1: bcd, p2: cd, p3: p3, tol: tol, depth: depth + 1)
            return
        }
        current?.append(GlyphPoint(x: q.0 * scale, y: q.1 * scale, onCurve: false))
        current?.append(GlyphPoint(x: p3.0 * scale, y: p3.1 * scale, onCurve: true))
    }

    /// 首个消费栈的算子可能带 width 参数：按参数奇偶判定并丢弃。
    private func consumeWidth(parity: Int) {
        guard !widthConsumed else { return }
        widthConsumed = true
        if stack.count % 2 == parity, !stack.isEmpty {
            stack.removeFirst()
        }
    }

    private func consumeStems() {
        consumeWidth(parity: 1)
        stemCount += stack.count / 2
        stack.removeAll()
    }

    func run(_ range: Range<Int>, depth: Int) throws {
        guard depth < 32 else { throw FontError.message("CFF 子程序嵌套过深") }
        let bytes = cff.bytes
        var i = range.lowerBound
        while i < range.upperBound && !ended {
            let v = Int(bytes[i])
            switch v {
            case 28:
                guard i + 2 < range.upperBound else { return }
                stack.append(Double(i16be(bytes, i + 1))); i += 3
            case 32...246:
                stack.append(Double(v - 139)); i += 1
            case 247...250:
                guard i + 1 < range.upperBound else { return }
                stack.append(Double((v - 247) * 256 + Int(bytes[i + 1]) + 108)); i += 2
            case 251...254:
                guard i + 1 < range.upperBound else { return }
                stack.append(Double(-(v - 251) * 256 - Int(bytes[i + 1]) - 108)); i += 2
            case 255:
                guard i + 4 < range.upperBound else { return }
                stack.append(Double(Int32(bitPattern: u32be(bytes, i + 1))) / 65536.0)
                i += 5
            case 19, 20:
                // hintmask / cntrmask：栈中可能有隐含 vstem 参数，其后是掩码字节
                if !stack.isEmpty { consumeStems() }
                i += 1 + (stemCount + 7) / 8
            case 12:
                guard i + 1 < range.upperBound else { return }
                let op2 = Int(bytes[i + 1])
                i += 2
                try escape(op2)
            case 11:
                return   // return
            default:
                i += 1
                try op(v, depth: depth)
            }
        }
    }

    private func op(_ v: Int, depth: Int) throws {
        let s = stack
        switch v {
        case 1, 3, 18, 23:            // hstem / vstem / hstemhm / vstemhm
            consumeStems()
        case 21:                      // rmoveto
            consumeWidth(parity: 1)
            guard stack.count >= 2 else { break }
            let dx = stack[stack.count - 2], dy = stack[stack.count - 1]
            stack.removeAll()
            moveTo(x + dx, y + dy)
        case 22:                      // hmoveto
            consumeWidth(parity: 0)
            guard let dx = stack.last else { break }
            stack.removeAll()
            moveTo(x + dx, y)
        case 4:                       // vmoveto
            consumeWidth(parity: 0)
            guard let dy = stack.last else { break }
            stack.removeAll()
            moveTo(x, y + dy)
        case 5:                       // rlineto
            var j = 0
            while j + 1 < s.count {
                lineTo(x + s[j], y + s[j + 1]); j += 2
            }
            stack.removeAll()
        case 6, 7:                    // hlineto / vlineto 交替
            var horizontal = (v == 6)
            for d in s {
                if horizontal { lineTo(x + d, y) } else { lineTo(x, y + d) }
                horizontal.toggle()
            }
            stack.removeAll()
        case 8:                       // rrcurveto
            var j = 0
            while j + 5 < s.count {
                curve6(s, j); j += 6
            }
            stack.removeAll()
        case 27:                      // hhcurveto
            var j = 0
            var dy1 = 0.0
            if s.count % 4 == 1 { dy1 = s[0]; j = 1 }
            while j + 3 < s.count {
                let (cx, cy) = (x, y)
                curveTo(cx + s[j], cy + dy1,
                        cx + s[j] + s[j + 1], cy + dy1 + s[j + 2],
                        cx + s[j] + s[j + 1] + s[j + 3], cy + dy1 + s[j + 2])
                dy1 = 0; j += 4
            }
            stack.removeAll()
        case 26:                      // vvcurveto
            var j = 0
            var dx1 = 0.0
            if s.count % 4 == 1 { dx1 = s[0]; j = 1 }
            while j + 3 < s.count {
                let (cx, cy) = (x, y)
                curveTo(cx + dx1, cy + s[j],
                        cx + dx1 + s[j + 1], cy + s[j] + s[j + 2],
                        cx + dx1 + s[j + 1], cy + s[j] + s[j + 2] + s[j + 3])
                dx1 = 0; j += 4
            }
            stack.removeAll()
        case 30, 31:                  // vhcurveto / hvcurveto
            var horizontal = (v == 31)
            var j = 0
            while j + 3 < s.count {
                let last = (j + 5 == s.count)
                let extra = last ? s[j + 4] : 0
                let (cx, cy) = (x, y)
                if horizontal {
                    curveTo(cx + s[j], cy,
                            cx + s[j] + s[j + 1], cy + s[j + 2],
                            cx + s[j] + s[j + 1], cy + s[j + 2] + s[j + 3] + extra)
                } else {
                    curveTo(cx, cy + s[j],
                            cx + s[j + 1], cy + s[j] + s[j + 2],
                            cx + s[j + 1] + s[j + 3] + extra, cy + s[j] + s[j + 2])
                }
                horizontal.toggle()
                j += 4
                if last { break }
            }
            stack.removeAll()
        case 24:                      // rcurveline
            var j = 0
            while j + 5 < s.count - 2 {
                curve6(s, j); j += 6
            }
            if s.count >= 2 { lineTo(x + s[s.count - 2], y + s[s.count - 1]) }
            stack.removeAll()
        case 25:                      // rlinecurve
            var j = 0
            while j + 1 < s.count - 6 {
                lineTo(x + s[j], y + s[j + 1]); j += 2
            }
            if j + 5 < s.count { curve6(s, j) }
            stack.removeAll()
        case 10:                      // callsubr
            guard let n = stack.popLast() else { break }
            let idx = Int(n) + cff.subrBias(localSubrs.count)
            guard idx >= 0, idx < localSubrs.count else {
                throw FontError.message("CFF LocalSubr 索引越界")
            }
            try run(localSubrs[idx], depth: depth + 1)
        case 29:                      // callgsubr
            guard let n = stack.popLast() else { break }
            let idx = Int(n) + cff.subrBias(cff.globalSubrs.count)
            guard idx >= 0, idx < cff.globalSubrs.count else {
                throw FontError.message("CFF GlobalSubr 索引越界")
            }
            try run(cff.globalSubrs[idx], depth: depth + 1)
        case 14:                      // endchar（可能带 seac 参数）
            try endChar()
        default:
            stack.removeAll()
        }
    }

    private func curve6(_ s: [Double], _ j: Int) {
        let (cx, cy) = (x, y)
        curveTo(cx + s[j], cy + s[j + 1],
                cx + s[j] + s[j + 2], cy + s[j + 1] + s[j + 3],
                cx + s[j] + s[j + 2] + s[j + 4], cy + s[j + 1] + s[j + 3] + s[j + 5])
    }

    private func endChar() throws {
        consumeWidth(parity: 1)
        if stack.count >= 4 {
            // 旧式 seac：adx ady bchar achar（StandardEncoding 码）
            let adx = stack[stack.count - 4], ady = stack[stack.count - 3]
            let bchar = Int(stack[stack.count - 2])
            let achar = Int(stack[stack.count - 1])
            stack.removeAll()
            try appendSeacComponent(code: bchar, dx: 0, dy: 0)
            try appendSeacComponent(code: achar, dx: adx, dy: ady)
        }
        stack.removeAll()
        closeContour()
        ended = true
    }

    /// seac 组件：按 StandardEncoding 码取字形（ASCII 范围经 cmap 定位），
    /// 平移后并入当前轮廓集。现代 CID 字体不使用 seac。
    private func appendSeacComponent(code: Int, dx: Double, dy: Double) throws {
        guard (32...126).contains(code) else {
            throw FontError.message("CFF seac 组件码 \(code) 超出支持范围")
        }
        let gid = cmap.glyphID(for: UInt32(code), bytes: fontBytes)
        guard gid > 0 else { return }
        let sub = try cff.outline(gid: gid, cmap: cmap, bytes: fontBytes)
        var start = 0
        for end in sub.endPts {
            var contour: [GlyphPoint] = []
            for i in start...end {
                let p = sub.points[i]
                contour.append(GlyphPoint(x: p.x + dx * scale,
                                          y: p.y + dy * scale,
                                          onCurve: p.onCurve))
            }
            if contour.count >= 2 { contours.append(contour) }
            start = end + 1
        }
    }

    private func escape(_ op2: Int) throws {
        let s = stack
        switch op2 {
        case 34:                      // hflex：7 参数
            guard s.count >= 7 else { break }
            let (cx, cy) = (x, y)
            curveTo(cx + s[0], cy,
                    cx + s[0] + s[1], cy + s[2],
                    cx + s[0] + s[1] + s[3], cy + s[2])
            let (mx, my) = (x, y)
            curveTo(mx + s[4], my,
                    mx + s[4] + s[5], my - s[2],
                    mx + s[4] + s[5] + s[6], my - s[2])
            stack.removeAll()
        case 35:                      // flex：12 参数 + flexDepth
            guard s.count >= 12 else { break }
            flexCurves(s, count: 6)
            stack.removeAll()
        case 36:                      // hflex1：9 参数
            guard s.count >= 9 else { break }
            let (cx, cy) = (x, y)
            curveTo(cx + s[0], cy + s[1],
                    cx + s[0] + s[2], cy + s[1] + s[3],
                    cx + s[0] + s[2] + s[4], cy + s[1] + s[3])
            let (mx, my) = (x, y)
            curveTo(mx + s[5], my,
                    mx + s[5] + s[6], my + s[7],
                    mx + s[5] + s[6] + s[8], cy)
            stack.removeAll()
        case 37:                      // flex1：10 参数 + d
            guard s.count >= 11 else { break }
            var pts: [(Double, Double)] = []
            var (cx, cy) = (x, y)
            for j in stride(from: 0, to: 10, by: 2) {
                cx += s[j]; cy += s[j + 1]
                pts.append((cx, cy))
            }
            let d = s[10]
            let end: (Double, Double) = abs(pts[4].0 - x) > abs(pts[4].1 - y)
                ? (pts[4].0 + d, y) : (x, pts[4].1 + d)
            curveTo(pts[0].0, pts[0].1, pts[1].0, pts[1].1, pts[2].0, pts[2].1)
            curveTo(pts[3].0, pts[3].1, pts[4].0, pts[4].1, end.0, end.1)
            stack.removeAll()
        default:
            // 算术/条件算子等不影响轮廓的逃逸算子：清栈忽略
            stack.removeAll()
        }
    }

    private func flexCurves(_ s: [Double], count: Int) {
        var pts: [(Double, Double)] = []
        var (cx, cy) = (x, y)
        for j in stride(from: 0, to: count * 2, by: 2) {
            cx += s[j]; cy += s[j + 1]
            pts.append((cx, cy))
        }
        curveTo(pts[0].0, pts[0].1, pts[1].0, pts[1].1, pts[2].0, pts[2].1)
        curveTo(pts[3].0, pts[3].1, pts[4].0, pts[4].1, pts[5].0, pts[5].1)
    }
}
