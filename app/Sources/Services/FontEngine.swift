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
    var sizePct: Double = 0             // -60...80
    var linePct: Double = 0             // -80...200
    var emboldenPermille: Double = 0    // -thinCap...cap（负值真实内缩变细，动态钳制）
    var previewText: String = "我爱的小字体预览 Abc123"

    var weightMode: WeightMode { WeightMode(rawValue: mode) ?? .dual }

    var compat: CompatLayer {
        compatAuto ? CompatLayer.forCurrentSystem()
            : (CompatLayer(rawValue: compatManual) ?? .ios9_17)
    }
}

extension ConvertOptions {
    /// 旧版 index.json 可能缺字段：逐字段容错解码，缺失用默认值，
    /// 不能因为一个字段让整个字体库解码失败。
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        mode = try c.decodeIfPresent(String.self, forKey: .mode) ?? WeightMode.dual.rawValue
        compatAuto = try c.decodeIfPresent(Bool.self, forKey: .compatAuto) ?? true
        compatManual = try c.decodeIfPresent(String.self, forKey: .compatManual)
            ?? CompatLayer.ios9_17.rawValue
        sizePct = try c.decodeIfPresent(Double.self, forKey: .sizePct) ?? 0
        linePct = try c.decodeIfPresent(Double.self, forKey: .linePct) ?? 0
        emboldenPermille = try c.decodeIfPresent(Double.self, forKey: .emboldenPermille) ?? 0
        previewText = try c.decodeIfPresent(String.self, forKey: .previewText)
            ?? "我爱的小字体预览 Abc123"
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
    static let pseudoLightPermille: Double = 8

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
        -> (tables: [(String, TableBlob)], sfVersion: UInt32, convertedCFF: Bool) {
        let face = parsed.faces[faceIndex]
        // 静态化：去掉签名与可变字体表（转换产物是静态 PingFang 模板面）
        let dropped: Set<String> = ["STAT", "DSIG", "fvar", "gvar", "avar",
                                    "HVAR", "VVAR", "MVAR", "cvar"]
        var tables: [String: Data] = [:]
        for (tag, range) in face.tables where !dropped.contains(tag) {
            tables[tag] = Data(parsed.bytes[range])
        }

        var sfVersion = face.sfVersion
        var convertedCFF = false
        if emboldenPermille != 0 {
            guard face.weightAdjustableOutline else {
                throw FontError.message(face.isCFF2
                    ? "CFF2 可变字体暂不支持真实加粗/变细，请把粗细滑杆归零后再转换"
                    : "该字体轮廓类型不支持真实加粗/变细，请把粗细滑杆归零后再转换")
            }
            // 粗细范围校验：超出该面可调幅度明确报错，不模拟、不硬缩崩坏
            if emboldenPermille > face.emboldenCapPermille && !face.isVariable {
                throw FontError.message(
                    "加粗幅度超出范围（该字体最多外扩 \(Int(face.emboldenCapPermille))‰），请调小后再转换")
            }
            if emboldenPermille < -face.thinCapPermille {
                throw FontError.message(
                    "变细幅度超出范围（该字体最多内缩 \(Int(face.thinCapPermille))‰），请调小后再转换")
            }
            let strength = emboldenPermille / 1000.0 * Double(face.unitsPerEm)
            if face.outlineType == "CFF" {
                // CFF 真实粗细：Type2 轮廓转 glyf 后走同一外扩/内缩管线
                let built = try CFFOutlines.buildGlyf(
                    bytes: parsed.bytes, face: face, strength: strength,
                    onlyGIDs: nil, progress: progress)
                tables["glyf"] = built.glyf
                tables["loca"] = built.loca
                tables.removeValue(forKey: "CFF ")
                tables.removeValue(forKey: "CFF2")
                tables.removeValue(forKey: "VORG")
                tables["maxp"] = CFFOutlines.patchedMaxp(
                    tables["maxp"], numGlyphs: face.numGlyphs,
                    maxPoints: built.maxPoints, maxContours: built.maxContours)
                if var post = tables["post"], post.count >= 4 {
                    post.setU32BE(0x00030000, at: 0)   // post 3.0 无字形名
                    tables["post"] = post
                }
                sfVersion = 0x00010000
                convertedCFF = true
            } else {
                let rebuilt = FontBinary.rebuildGlyf(bytes: parsed.bytes, face: face,
                                                     strength: strength, onlyGIDs: nil,
                                                     progress: progress)
                tables["glyf"] = rebuilt.glyf
                tables["loca"] = rebuilt.loca
            }
            if var head = tables["head"] {
                head.setI16BE(1, at: 50)   // indexToLocFormat = long
                head.setI16BE(0, at: 52)   // glyphDataFormat
                // 全局 bbox 按强度外扩；内缩时保留原 bbox（偏大安全，不裁切）
                let expand = strength > 0 ? Int(strength.rounded()) + 1 : 0
                head.setI16BE(head.i16BE(at: 36) - expand, at: 36)
                head.setI16BE(head.i16BE(at: 38) - expand, at: 38)
                head.setI16BE(head.i16BE(at: 40) + expand, at: 40)
                head.setI16BE(head.i16BE(at: 42) + expand, at: 42)
                tables["head"] = head
            }
        }
        // 大小/行距度量同步：改 UPM 时垂直度量与 bbox 按 UPM 比例缩放，
        // 否则行盒相对 em 变矮、字形上下被裁（原作者只改 UPM 不动度量，
        // 低 UPM 字体如黄白熊 256→366 时 ascent 仅剩 0.63em，裁切明显）。
        applySizeLineMetrics(tables: &tables, oldUPM: face.unitsPerEm,
                             sizePct: sizePct, linePct: linePct)
        if var head = tables["head"] {
            head.setU32BE(0, at: 8)   // checkSumAdjustment（TTC 内不使用）
            tables["head"] = head
        }
        return (tables.map { ($0.key, TableBlob($0.value)) }, sfVersion, convertedCFF)
    }

    // MARK: 大小/行距度量同步（防字形上下裁切）

    private static func clampI16(_ v: Double) -> Int {
        max(-32768, min(32767, Int(v.rounded())))
    }
    private static func clampU16(_ v: Double) -> Int {
        max(0, min(65535, Int(v.rounded())))
    }

    /// 确保 hhea/OS2 垂直度量覆盖 head 全局 bbox（只扩不缩）。
    /// 源字体度量本身就可能比 bbox 紧（黄白熊 descent -63 < yMin -88），
    /// 行盒按度量算时下降部字形会被裁，转换与预览都先撑开到 bbox。
    static func ensureMetricCoverage(head: Data, hhea: inout Data?, os2: inout Data?,
                                     glyphYMin: Int? = nil, glyphYMax: Int? = nil) {
        guard head.count >= 44 else { return }
        // 覆盖目标是真实字形范围：大小调整后 head bbox 已按 UPM 缩放，
        // 字形坐标未动，故调用方传入缩放前的 bbox，避免行盒被撑过头。
        let yMin = glyphYMin ?? head.i16BE(at: 38)
        let yMax = glyphYMax ?? head.i16BE(at: 42)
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

    /// 大小调整改 UPM、行距调整改行盒度量，统一在此同步：
    /// 1. sizePct：newUPM = oldUPM/(1+sizePct%)，垂直度量（hhea ascent/descent/
    ///    lineGap、OS/2 typo/win、cap/x-height）与 head bbox 按 newUPM/oldUPM
    ///    同比缩放，保持 em 相对值不变；水平度量（advance/LSB/hmtx）不动。
    ///    bbox 缩放后仍须覆盖真实字形范围（只扩不缩），防渲染器按 bbox 裁切。
    /// 2. linePct：行盒度量按 (1+linePct%) 缩放，但 ascent/descent/win 不得
    ///    缩到 bbox 以内（负行距再大也不裁字，超出部分只压 lineGap）。
    /// 3. 最后无条件 ensureMetricCoverage 兜底。
    static func applySizeLineMetrics(tables: inout [String: Data], oldUPM: Int,
                                     sizePct: Double, linePct: Double) {
        var head = tables["head"]
        var hhea = tables["hhea"]
        var os2 = tables["OS/2"]
        let glyphYMin = (head != nil && head!.count >= 44) ? head!.i16BE(at: 38) : nil
        let glyphYMax = (head != nil && head!.count >= 44) ? head!.i16BE(at: 42) : nil

        if sizePct != 0, var hd = head, hd.count >= 44, oldUPM > 0 {
            let newUPM = max(16, Int((Double(oldUPM) / (1 + sizePct / 100)).rounded()))
            let r = Double(newUPM) / Double(oldUPM)
            hd.setU16BE(newUPM, at: 18)
            // head bbox 同比缩放，但不缩到真实字形范围以内
            let xMin = hd.i16BE(at: 36), yMin = hd.i16BE(at: 38)
            let xMax = hd.i16BE(at: 40), yMax = hd.i16BE(at: 42)
            hd.setI16BE(min(xMin, clampI16(Double(xMin) * r)), at: 36)
            hd.setI16BE(min(yMin, clampI16(Double(yMin) * r)), at: 38)
            hd.setI16BE(max(xMax, clampI16(Double(xMax) * r)), at: 40)
            hd.setI16BE(max(yMax, clampI16(Double(yMax) * r)), at: 42)
            head = hd
            if var h = hhea, h.count >= 10 {
                h.setI16BE(clampI16(Double(h.i16BE(at: 4)) * r), at: 4)
                h.setI16BE(clampI16(Double(h.i16BE(at: 6)) * r), at: 6)
                h.setI16BE(clampI16(Double(h.i16BE(at: 8)) * r), at: 8)
                hhea = h
            }
            if var o = os2, o.count >= 78 {
                o.setI16BE(clampI16(Double(o.i16BE(at: 68)) * r), at: 68)
                o.setI16BE(clampI16(Double(o.i16BE(at: 70)) * r), at: 70)
                o.setI16BE(clampI16(Double(o.i16BE(at: 72)) * r), at: 72)
                o.setU16BE(clampU16(Double(o.u16BE(at: 74)) * r), at: 74)
                o.setU16BE(clampU16(Double(o.u16BE(at: 76)) * r), at: 76)
                if o.count >= 90 {   // sxHeight / sCapHeight（OS/2 v2+）
                    o.setI16BE(clampI16(Double(o.i16BE(at: 86)) * r), at: 86)
                    o.setI16BE(clampI16(Double(o.i16BE(at: 88)) * r), at: 88)
                }
                os2 = o
            }
        }

        if linePct != 0 {
            let k = 1 + linePct / 100
            if var h = hhea, h.count >= 10 {
                h.setI16BE(clampI16(Double(h.i16BE(at: 4)) * k), at: 4)
                h.setI16BE(clampI16(Double(h.i16BE(at: 6)) * k), at: 6)
                h.setI16BE(clampI16(Double(h.i16BE(at: 8)) * k), at: 8)
                hhea = h
            }
            if var o = os2, o.count >= 78 {
                o.setI16BE(clampI16(Double(o.i16BE(at: 68)) * k), at: 68)
                o.setI16BE(clampI16(Double(o.i16BE(at: 70)) * k), at: 70)
                o.setI16BE(clampI16(Double(o.i16BE(at: 72)) * k), at: 72)
                o.setU16BE(clampU16(Double(o.u16BE(at: 74)) * k), at: 74)
                o.setU16BE(clampU16(Double(o.u16BE(at: 76)) * k), at: 76)
                os2 = o
            }
        }

        if let hd = head {
            ensureMetricCoverage(head: hd, hhea: &hhea, os2: &os2,
                                 glyphYMin: glyphYMin, glyphYMax: glyphYMax)
        }
        if let head = head { tables["head"] = head }
        if let hhea = hhea { tables["hhea"] = hhea }
        if let os2 = os2 { tables["OS/2"] = os2 }
    }

    /// OS/2 字重补丁（convert.py _patch_os2 移植）。
    static func patchOS2(_ data: Data, weightClass: Int, fsType: Int = 4) -> Data {
        var b = data
        guard b.count >= 64 else { return b }
        b.setU16BE(max(1, min(1000, weightClass)), at: 4)   // usWeightClass
        b.setU16BE(fsType, at: 8)                            // fsType
        // 与原作者 modifyOS2 一致：只改 usWeightClass/fsType，不动 fsSelection，
        // 避免与模板 name 表的字重声明不一致导致系统匹配不到面、部分界面不显示。
        return b
    }

    // MARK: 端到端转换（convert.py convert 移植）

    /// 同步执行（调用方放后台队列），progress 回调 0...1 与阶段文案。
    static func convert(parsed: ParsedFont, options: ConvertOptions,
                        progress: @escaping (Double, String) -> Void) throws
        -> (data: Data, report: ConvertReport) {
        let compat = options.compat
        let mode = options.weightMode
        guard (-60...80).contains(options.sizePct) else {
            throw FontError.message("大小超出范围 [-60%, 80%]")
        }
        guard (-80...200).contains(options.linePct) else {
            throw FontError.message("行距超出范围 [-80%, 200%]")
        }
        guard options.emboldenPermille >= -24 else {
            throw FontError.message("变细幅度超出范围（最多内缩 24‰），请调小后再转换")
        }
        guard options.emboldenPermille <= 72 else {
            throw FontError.message("加粗幅度超出范围（最多外扩 72‰），请调小后再转换")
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
                if baseFace.weightAdjustableOutline {
                    embolden = min(baseFace.emboldenCapPermille, embolden + pseudo)
                    report.pseudoWeights.append(cat)
                } else {
                    report.notes.append("该轮廓类型无法生成伪\(cat == "medium" ? "中黑" : "粗体")，已用原字重代替")
                }
            } else if cat == "light" && baseFace.weightAdjustableOutline {
                // 无 light 源：真实内缩生成伪细体（总幅度钳制在安全下限内）
                faceIndex = baseFaceIndex
                embolden = max(-baseFace.thinCapPermille, embolden - pseudoLightPermille)
                report.pseudoWeights.append(cat)
            } else {
                faceIndex = baseFaceIndex
                report.notes.append("缺少 \(cat) 字重源，已用常规字重代替")
            }
            let prepared = try prepareVariant(
                parsed: parsed, faceIndex: faceIndex,
                sizePct: options.sizePct, linePct: options.linePct,
                emboldenPermille: embolden,
                progress: { p in progress(0.05 + p * 0.7, "真实调整字形粗细…") })
            if prepared.convertedCFF
                && !report.notes.contains(where: { $0.contains("CFF 已转 glyf") }) {
                report.notes.append("CFF 轮廓已转 glyf 并真实调整粗细（非元数据/描边模拟）")
            }
            variants[cat] = prepared.tables
            variantSfVersion[cat] = prepared.sfVersion
            return (prepared.sfVersion, prepared.tables)
        }

        let templates = try PingFangTemplates.templates(for: compat)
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
                                                                weightClass: tpl.weightClass,
                                                                fsType: tpl.fsType))))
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
    /// emboldenPermille=0 或可变时返回原面数据；glyf/CFF 时只处理 text
    /// 涉及字形（CFF 子集转 glyf 后同一外扩/内缩管线，所见即所得）。
    static func previewFontData(parsed: ParsedFont, faceIndex: Int,
                                emboldenPermille: Double, text: String) -> Data {
        let face = parsed.faces[faceIndex]
        // 预览只需渲染相关表：丢弃 GSUB/GPOS 等大表，避免每帧复制几十 MB。
        let keep: Set<String> = ["head", "hhea", "maxp", "hmtx", "cmap", "name",
                                 "OS/2", "post", "glyf", "loca", "CFF ", "CFF2",
                                 "fvar", "gvar", "HVAR", "COLR", "CPAL", "VORG",
                                 "vhea", "vmtx", "sbix", "CBDT", "CBLC"]
        var tables: [(String, Data)] = face.tables
            .filter { keep.contains($0.key) }
            .map { ($0.key, Data(parsed.bytes[$0.value])) }
        var sfVersion = face.sfVersion
        // 粗细为 0 也走子集：只保留预览字形轮廓，产物从几十 MB 降到几百 KB，
        // 滑杆拖动不再每帧复制整面字体（可变字体需完整 gvar，保持原样）。
        if face.weightAdjustableOutline && !face.isVariable {
            let strength = emboldenPermille / 1000.0 * Double(face.unitsPerEm)
            let gids = FontBinary.glyphIDs(for: text, bytes: parsed.bytes, face: face)
            if face.outlineType == "CFF" {
                if let built = try? CFFOutlines.buildGlyf(
                    bytes: parsed.bytes, face: face, strength: strength,
                    onlyGIDs: gids) {
                    tables = tables.filter {
                        !["CFF ", "CFF2", "VORG"].contains($0.0)
                    }.map { (tag, data) in
                        if tag == "head" {
                            var head = data
                            head.setI16BE(1, at: 50)
                            head.setI16BE(0, at: 52)
                            return (tag, head)
                        }
                        if tag == "maxp" {
                            return (tag, CFFOutlines.patchedMaxp(
                                data, numGlyphs: face.numGlyphs,
                                maxPoints: built.maxPoints,
                                maxContours: built.maxContours))
                        }
                        if tag == "post", data.count >= 4 {
                            var post = data
                            post.setU32BE(0x00030000, at: 0)
                            return (tag, post)
                        }
                        return (tag, data)
                    }
                    tables.append(("glyf", built.glyf))
                    tables.append(("loca", built.loca))
                    sfVersion = 0x00010000
                }
            } else {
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
        }
        // 预览防裁切：度量撑开到覆盖 bbox（转换产物/源字体度量偏紧时，
        // SwiftUI 按 ascent+descent 算行盒会切掉字形上下，见转换后预览截图）。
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
        return FontBinary.assembleSFNT(sfVersion: sfVersion, tables: tables)
    }
}
