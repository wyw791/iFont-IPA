import Foundation

/// 转换引擎：Python 核心 core/ifont_core 的 Swift 移植。
/// 大小/行距百分比、真实轮廓加粗、双兼容层真正切换模板、
/// 预览与转换共用同一字形管线（FontBinary.rebuildGlyf）。

enum WeightMode: String, CaseIterable {
    case single   // 全局统配
    case dual     // 粗细分离
    case triple   // 三阶层次

    var displayName: String {
        switch self {
        case .single: return "全局统配"
        case .dual: return "粗细分离"
        case .triple: return "三阶层次"
        }
    }
}

struct ConvertOptions: Codable, Equatable {
    var mode: String = WeightMode.dual.rawValue
    var compatAuto: Bool = true
    var compatManual: String = CompatLayer.ios9_17.rawValue
    var sizePct: Double = 0             // -30...30
    var linePct: Double = 0             // -50...100
    var emboldenPermille: Double = 0    // 0...cap（动态上限）
    var previewText: String = "我爱的小字体预览 Abc123"

    var weightMode: WeightMode { WeightMode(rawValue: mode) ?? .dual }
    var compat: CompatLayer {
        compatAuto ? CompatLayer.forCurrentSystem()
            : (CompatLayer(rawValue: compatManual) ?? .ios9_17)
    }
}

struct MissingReport {
    var gb2312Total: Int = 0
    var gb2312Covered: Int = 0
    var missingHanziCount: Int = 0
    var missingHanziSample: String = ""
    var missingAscii: String = ""
    var missingPunct: String = ""
    var coveragePct: Double {
        gb2312Total > 0 ? 100.0 * Double(gb2312Covered) / Double(gb2312Total) : 0
    }
}

struct ConvertReport {
    var faceCount: Int = 0
    var outputName: String = ""
    var outputBytes: Int = 0
    var sourceWeights: [String] = []
    var pseudoWeights: [String] = []
    var notes: [String] = []
}

enum FontEngine {
    // 单字重伪字重加粗强度（em 千分比，与 convert.py 一致）
    static let pseudoMediumPermille: Double = 10
    static let pseudoBoldPermille: Double = 18

    // MARK: 缺字检测（missing.py 移植）

    static func checkMissing(parsed: ParsedFont, faceIndex: Int) -> MissingReport {
        let face = parsed.faces[faceIndex]
        var report = MissingReport()
        var missing: [Character] = []
        var total = 0
        for ch in GB2312.hanzi {
            total += 1
            if let scalar = ch.unicodeScalars.first,
               !face.cmap.contains(scalar.value, bytes: parsed.bytes) {
                missing.append(ch)
            }
        }
        report.gb2312Total = total
        report.gb2312Covered = total - missing.count
        report.missingHanziCount = missing.count
        report.missingHanziSample = String(missing.prefix(100))
        var missingAscii = ""
        for code in 0x20...0x7E where !face.cmap.contains(UInt32(code), bytes: parsed.bytes) {
            if let scalar = UnicodeScalar(UInt32(code)) {
                missingAscii.append(Character(scalar))
            }
        }
        report.missingAscii = missingAscii
        let punct = "，。！？；：、·…—「」『』“”‘’《》〈〉（）［］｛｝￥％＠＃＆＊＋－＝／＼｜～＾＿｀"
        report.missingPunct = String(punct.filter { ch in
            guard let scalar = ch.unicodeScalars.first else { return false }
            return !face.cmap.contains(scalar.value, bytes: parsed.bytes)
        })
        return report
    }

    // MARK: 变体准备（convert.py prepare_variant 移植）

    /// 提取源面表并应用大小/行距/真实加粗，返回表池条目。
    /// 变体表只构建一次，232 面靠 TableBlob 身份去重共享。
    static func prepareVariant(parsed: ParsedFont, faceIndex: Int,
                               sizePct: Double, linePct: Double,
                               emboldenPermille: Double,
                               progress: ((Double) -> Void)? = nil) throws
        -> [(String, TableBlob)] {
        let face = parsed.faces[faceIndex]
        // 静态化：去掉签名与可变字体表（转换产物是静态 PingFang 模板面）
        let dropped: Set<String> = ["STAT", "DSIG", "fvar", "gvar", "avar",
                                    "HVAR", "VVAR", "MVAR", "cvar"]
        var tables: [String: Data] = [:]
        for (tag, range) in face.tables where !dropped.contains(tag) {
            tables[tag] = Data(parsed.bytes[range])
        }

        if emboldenPermille != 0 {
            guard face.outlineType == "glyf" else {
                throw FontError.message("CFF 轮廓字体不支持真实加粗，请把粗细滑杆归零后再转换")
            }
            let strength = emboldenPermille / 1000.0 * Double(face.unitsPerEm)
            let rebuilt = FontBinary.rebuildGlyf(bytes: parsed.bytes, face: face,
                                                 strength: strength, onlyGIDs: nil,
                                                 progress: progress)
            tables["glyf"] = rebuilt.glyf
            tables["loca"] = rebuilt.loca
            if var head = tables["head"] {
                head.setI16BE(1, at: 50)   // indexToLocFormat = long
                // 全局 bbox 按强度外扩
                let expand = Int(strength.rounded()) + 1
                head.setI16BE(head.i16BE(at: 36) - expand, at: 36)
                head.setI16BE(head.i16BE(at: 38) - expand, at: 38)
                head.setI16BE(head.i16BE(at: 40) + expand, at: 40)
                head.setI16BE(head.i16BE(at: 42) + expand, at: 42)
                tables["head"] = head
            }
        }
        if sizePct != 0, var head = tables["head"] {
            let upm = max(16, Int((Double(face.unitsPerEm) / (1 + sizePct / 100)).rounded()))
            head.setU16BE(upm, at: 18)
            tables["head"] = head
        }
        if linePct != 0 {
            let k = 1 + linePct / 100
            if var os2 = tables["OS/2"], os2.count >= 78 {
                os2.setI16BE(Int((Double(os2.i16BE(at: 68)) * k).rounded()), at: 68)  // sTypoAscender
                os2.setI16BE(Int((Double(os2.i16BE(at: 70)) * k).rounded()), at: 70)  // sTypoDescender
                os2.setI16BE(Int((Double(os2.i16BE(at: 72)) * k).rounded()), at: 72)  // sTypoLineGap
                os2.setU16BE(Int((Double(os2.u16BE(at: 74)) * k).rounded()), at: 74)  // usWinAscent
                os2.setU16BE(Int((Double(os2.u16BE(at: 76)) * k).rounded()), at: 76)  // usWinDescent
                tables["OS/2"] = os2
            }
            if var hhea = tables["hhea"], hhea.count >= 10 {
                hhea.setI16BE(Int((Double(hhea.i16BE(at: 4)) * k).rounded()), at: 4)   // ascent
                hhea.setI16BE(Int((Double(hhea.i16BE(at: 6)) * k).rounded()), at: 6)   // descent
                hhea.setI16BE(Int((Double(hhea.i16BE(at: 8)) * k).rounded()), at: 8)   // lineGap
                tables["hhea"] = hhea
            }
        }
        if var head = tables["head"] {
            head.setU32BE(0, at: 8)   // checkSumAdjustment（TTC 内不使用）
            tables["head"] = head
        }
        return tables.map { ($0.key, TableBlob($0.value)) }
    }

    /// OS/2 字重补丁（convert.py _patch_os2 移植）。
    static func patchOS2(_ data: Data, weightClass: Int, fsType: Int = 4) -> Data {
        var b = data
        guard b.count >= 64 else { return b }
        b.setU16BE(max(1, min(1000, weightClass)), at: 4)   // usWeightClass
        b.setU16BE(fsType, at: 8)                            // fsType
        var fsSelection = b.u16BE(at: 62)
        if weightClass >= 600 { fsSelection |= 0x20 } else { fsSelection &= ~0x20 }
        b.setU16BE(fsSelection, at: 62)
        return b
    }

    // MARK: 端到端转换（convert.py convert 移植）

    /// 同步执行（调用方放后台队列），progress 回调 0...1 与阶段文案。
    static func convert(parsed: ParsedFont, options: ConvertOptions,
                        progress: @escaping (Double, String) -> Void) throws
        -> (data: Data, report: ConvertReport) {
        let compat = options.compat
        let mode = options.weightMode
        guard (-30...30).contains(options.sizePct) else {
            throw FontError.message("大小超出范围 [-30%, 30%]")
        }
        guard (-50...100).contains(options.linePct) else {
            throw FontError.message("行距超出范围 [-50%, 100%]")
        }

        // 源字重分类：TTC 跳过隐藏家族（与 Python 核心一致）
        let hasPublic = parsed.faces.contains { !$0.family.hasPrefix(".") }
        var sources: [String: Int] = [:]   // 类别 -> 面索引
        for (i, face) in parsed.faces.enumerated() {
            if hasPublic && face.family.hasPrefix(".") { continue }
            let cat = FontBinary.classifyWeight(face.subfamily)
            if sources[cat] == nil { sources[cat] = i }
        }
        guard !sources.isEmpty else { throw FontError.message("没有可用的源字体面") }

        var report = ConvertReport()
        report.sourceWeights = sources.keys.sorted()
        report.outputName = compat.outputName

        func mappedCategory(targetSubfamily: String) -> String {
            let target = FontBinary.classifyWeight(targetSubfamily)
            switch mode {
            case .single:
                return "regular"
            case .dual:
                return ["medium", "semibold", "bold", "heavy"].contains(target)
                    ? "medium" : "regular"
            case .triple:
                if ["medium", "semibold", "bold", "heavy"].contains(target) {
                    return "bold"
                } else if ["ultralight", "thin", "light"].contains(target) {
                    return "light"
                }
                return "regular"
            }
        }

        func pickSourceCat(targetSubfamily: String) -> String {
            let mapped = mappedCategory(targetSubfamily: targetSubfamily)
            for cat in [mapped] + (FontBinary.weightFallback[mapped] ?? []) {
                if sources[cat] != nil { return cat }
            }
            return sources.keys.first ?? "regular"
        }

        let baseCat = pickSourceCat(targetSubfamily: "Regular")
        let baseFaceIndex = sources[baseCat] ?? parsed.primaryFaceIndex
        let baseFace = parsed.faces[baseFaceIndex]
        if options.emboldenPermille != 0 && baseFace.outlineType != "glyf" {
            throw FontError.message("CFF 轮廓字体不支持真实加粗，请把粗细滑杆归零后再转换")
        }
        if baseFace.isVariable {
            report.notes.append("可变字体已按默认字重静态化转换")
        }

        // 变体缓存：类别 -> 表池条目
        var variants: [String: [(String, TableBlob)]] = [:]
        var variantSfVersion: [String: UInt32] = [:]
        func getVariant(_ cat: String) throws -> (UInt32, [(String, TableBlob)]) {
            if let cached = variants[cat], let sf = variantSfVersion[cat] {
                return (sf, cached)
            }
            progress(0.05, "准备 \(cat) 字重变体…")
            let faceIndex: Int
            var embolden = options.emboldenPermille
            if let idx = sources[cat] {
                faceIndex = idx
            } else if cat == "medium" || cat == "bold" {
                faceIndex = baseFaceIndex
                let pseudo = cat == "medium" ? pseudoMediumPermille : pseudoBoldPermille
                if baseFace.outlineType == "glyf" {
                    embolden += pseudo
                    report.pseudoWeights.append(cat)
                } else {
                    report.notes.append("CFF 字体无法生成伪\(cat == "medium" ? "中黑" : "粗体")，已用原字重代替")
                }
            } else {
                // light 等无源类别回退 base（变细未实现，不模拟）
                faceIndex = baseFaceIndex
                report.notes.append("缺少 \(cat) 字重源，已用常规字重代替（不变细模拟）")
            }
            let tables = try prepareVariant(
                parsed: parsed, faceIndex: faceIndex,
                sizePct: options.sizePct, linePct: options.linePct,
                emboldenPermille: embolden,
                progress: { p in progress(0.05 + p * 0.7, "真实加粗字形…") })
            variants[cat] = tables
            variantSfVersion[cat] = parsed.faces[faceIndex].sfVersion
            return (parsed.faces[faceIndex].sfVersion, tables)
        }

        let templates = PingFangTemplates.templates(for: compat)
        var faces: [(sfVersion: UInt32, tables: [(String, TableBlob)])] = []
        faces.reserveCapacity(templates.count)
        for (i, tpl) in templates.enumerated() {
            let mappedCat = mappedCategory(targetSubfamily: tpl.subfamily)
            let cat: String
            if sources[mappedCat] != nil || mappedCat == "medium" || mappedCat == "bold" {
                cat = mappedCat
            } else {
                cat = pickSourceCat(targetSubfamily: tpl.subfamily)
            }
            let (sfVersion, tables) = try getVariant(cat)
            var faceTables: [(String, TableBlob)] = []
            var hasName = false
            for (tag, blob) in tables {
                if tag == "name" {
                    hasName = true
                    faceTables.append((tag, TableBlob(PingFangTemplates.nameTable(for: tpl))))
                } else if tag == "OS/2" {
                    faceTables.append((tag, TableBlob(patchOS2(blob.data,
                                                                weightClass: tpl.weightClass))))
                } else {
                    faceTables.append((tag, blob))
                }
            }
            if !hasName {
                faceTables.append(("name", TableBlob(PingFangTemplates.nameTable(for: tpl))))
            }
            faces.append((sfVersion, faceTables))
            if i % 32 == 0 {
                progress(0.75 + 0.2 * Double(i) / Double(max(1, templates.count)),
                         "组装 \(compat.displayName) 模板面…")
            }
        }

        progress(0.97, "写入 TTC…")
        let data = FontBinary.buildTTC(faces: faces)
        report.faceCount = faces.count
        report.outputBytes = data.count
        progress(1.0, "完成")
        return (data, report)
    }

    // MARK: 预览字体数据（与转换共用管线，只处理预览字形子集）

    /// 生成单面 SFNT 数据供 CoreText 渲染。
    /// emboldenPermille=0 或 CFF/可变时返回原面数据；glyf 时只加粗 text 涉及字形。
    static func previewFontData(parsed: ParsedFont, faceIndex: Int,
                                emboldenPermille: Double, text: String) -> Data {
        let face = parsed.faces[faceIndex]
        var tables: [(String, Data)] = face.tables.map {
            ($0.key, Data(parsed.bytes[$0.value]))
        }
        if emboldenPermille != 0 && face.outlineType == "glyf" && !face.isVariable {
            let strength = emboldenPermille / 1000.0 * Double(face.unitsPerEm)
            let gids = FontBinary.glyphIDs(for: text, bytes: parsed.bytes, face: face)
            let rebuilt = FontBinary.rebuildGlyf(bytes: parsed.bytes, face: face,
                                                 strength: strength, onlyGIDs: gids)
            tables = tables.map { (tag, data) in
                if tag == "glyf" { return (tag, rebuilt.glyf) }
                if tag == "loca" { return (tag, rebuilt.loca) }
                if tag == "head" {
                    var head = data
                    head.setI16BE(1, at: 50)
                    return (tag, head)
                }
                return (tag, data)
            }
        }
        return FontBinary.assembleSFNT(sfVersion: face.sfVersion, tables: tables)
    }
}
