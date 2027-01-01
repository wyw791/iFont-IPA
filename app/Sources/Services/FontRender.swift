import Foundation
import CoreText
import CoreGraphics
import UIKit
import SwiftUI

/// 从字体数据直接创建 CTFont（不注册系统），TTC 提取单面重组 SFNT。
/// 合并自 FontLens；字节读取改用 iFont FontBinary 的 u16be/u32be，不再依赖 FontInfoParser。
enum FontRender {
    /// 有界 LRU 缓存（fileName|face）：每份 CTFont 背后是整面字体数据，
    /// 无上限缓存几十个面会把内存吃爆（启动闪退主因之一）。
    private static var cache: [String: CTFont] = [:]
    private static var order: [String] = []
    private static var inFlight: Set<String> = []
    /// 每文件代次：删除时递增，在途请求完成后若代次已变则不写回缓存。
    private static var generations: [String: Int] = [:]
    private static let lock = NSLock()
    private static let maxCached = 12
    private static let queue = DispatchQueue(label: "ifont.glyph", qos: .utility)

    private static func key(_ entry: FontEntry) -> String {
        "\(entry.fileName)|\(entry.faceIndexValue)"
    }

    static func invalidate(entryID: String) {}

    static func invalidate(fileName: String) {
        lock.lock()
        generations[fileName, default: 0] += 1
        let keys = cache.keys.filter { $0.hasPrefix(fileName + "|") }
        for k in keys { cache.removeValue(forKey: k) }
        order.removeAll { $0.hasPrefix(fileName + "|") }
        lock.unlock()
    }

    private static func cached(_ k: String) -> CTFont? {
        lock.lock(); defer { lock.unlock() }
        guard let f = cache[k] else { return nil }
        order.removeAll { $0 == k }
        order.append(k)
        return f
    }

    private static func store(_ k: String, _ f: CTFont) {
        lock.lock()
        cache[k] = f
        order.removeAll { $0 == k }
        order.append(k)
        while order.count > maxCached {
            cache.removeValue(forKey: order.removeFirst())
        }
        lock.unlock()
    }

    /// 同步只查缓存（主线程安全）：未命中返回 nil，绝不在主线程读大文件。
    static func cachedFont(entry: FontEntry, size: CGFloat) -> CTFont? {
        guard let base = cached(key(entry)) else { return nil }
        return CTFontCreateCopyWithAttributes(base, size, nil, nil)
    }

    /// 后台异步生成字形预览字体：同文件多面共享一次读盘、去重在途请求，
    /// 完成后主线程回调。列表滚动只触发未缓存项。
    static func requestFont(entry: FontEntry, fileURL: URL,
                            completion: @escaping (CTFont?) -> Void) {
        let k = key(entry)
        if let base = cached(k) {
            completion(base)
            return
        }
        lock.lock()
        if inFlight.contains(k) { lock.unlock(); return }
        inFlight.insert(k)
        let generation = generations[entry.fileName, default: 0]
        lock.unlock()
        queue.async {
            var result: CTFont? = nil
            // 排队期间字体已被删除：直接放弃，不再读文件/提取字形。
            lock.lock()
            let queuedValid = generations[entry.fileName, default: 0] == generation
            lock.unlock()
            if queuedValid,
               let data = try? Data(contentsOf: fileURL, options: [.mappedIfSafe]) {
                result = makeFont(entry: entry, data: data)
            }
            lock.lock()
            inFlight.remove(k)
            // 请求期间字体被删除：不写回缓存、不把已删字形交回视图。
            let stillValid = generations[entry.fileName, default: 0] == generation
            lock.unlock()
            if !stillValid { result = nil }
            if let result = result { store(k, result) }
            DispatchQueue.main.async { completion(result) }
        }
    }

    private static func makeFont(entry: FontEntry, data: Data) -> CTFont? {
        let faceData = entry.faceCount > 1
            ? extractFace(data: data, faceIndex: entry.faceIndexValue) : data
        guard !faceData.isEmpty,
              let provider = CGDataProvider(data: faceData as CFData),
              let cgFont = CGFont(provider) else { return nil }
        return CTFontCreateWithGraphicsFont(cgFont, 100, nil, nil)
    }

    /// TTC 中指定面的表目录偏移（单面提取用；原 FontLens FontInfoParser 逻辑）。
    static func faceOffset(data: Data, faceIndex: Int) -> Int {
        let b = [UInt8](data.prefix(12 + 512 * 4))
        guard b.count >= 12 else { return 0 }
        if tagString(b, 0) == "ttcf" {
            let num = Int(u32be(b, 8))
            if faceIndex >= 0 && faceIndex < num {
                return Int(u32be(b, 12 + faceIndex * 4))
            }
        }
        return 0
    }

    /// 离线比对等后台场景用（调用方已在后台队列）：走同一有界缓存。
    static func ctFont(entry: FontEntry, data: Data, size: CGFloat) -> CTFont? {
        if let base = cached(key(entry)) {
            return CTFontCreateCopyWithAttributes(base, size, nil, nil)
        }
        guard let base = makeFont(entry: entry, data: data) else { return nil }
        store(key(entry), base)
        return CTFontCreateCopyWithAttributes(base, size, nil, nil)
    }

    /// 把 TTC 的某一面重组成独立 SFNT（表数据原样拷贝，偏移重排）。
    static func extractFace(data: Data, faceIndex: Int) -> Data {
        // 只拷贝表目录字节，不整份拷贝大文件（内存映射 + 切片）。
        // data 可能是切片（startIndex 非 0），所有下标须加 base；
        // 表目录不合法时返回空数据让调用方放弃，绝不把整份 TTC
        // 当单面喂给 CGFont，也不再走可能断言的切片追加路径
        //（0.4.4 真机崩溃日志：ifont.glyph 队列 extractFace 内
        // Data.InlineSlice.append 触发 EXC_BREAKPOINT）。
        let base = data.startIndex
        let offset = faceOffset(data: data, faceIndex: faceIndex)
        guard offset >= 0, offset + 12 <= data.count else { return Data() }
        let head = [UInt8](data[(base + offset)..<(base + offset + 12)])
        let numTables = u16be(head, 4)
        guard numTables > 0, numTables < 256,
              offset + 12 + numTables * 16 <= data.count else { return Data() }
        let b = [UInt8](data[(base + offset)..<(base + offset + 12 + numTables * 16)])
        struct Rec { let tag: [UInt8]; let checksum: UInt32; let off: Int; let len: Int }
        var allRecs: [Rec] = []
        for i in 0..<numTables {
            let r = 12 + i * 16
            allRecs.append(Rec(tag: Array(b[r..<r + 4]),
                               checksum: u32be(b, r + 4),
                               off: Int(u32be(b, r + 8)),
                               len: Int(u32be(b, r + 12))))
        }
        // 字形预览只需渲染表，丢弃 GSUB/GPOS 等大表减小内存。
        let keep: Set<String> = ["head", "hhea", "maxp", "hmtx", "cmap", "name",
                                 "OS/2", "post", "glyf", "loca", "CFF ", "CFF2",
                                 "fvar", "gvar", "COLR", "CPAL", "VORG", "vhea", "vmtx"]
        // 表记录必须完整落在文件内且长度合理；任一保留表越界
        // 说明面偏移/条目对不上，整面放弃而不是截断拼接。
        let recs = allRecs.filter {
            keep.contains(String(bytes: $0.tag, encoding: .isoLatin1) ?? "")
        }
        guard !recs.isEmpty,
              recs.allSatisfy({ $0.off >= 0 && $0.len >= 0
                  && $0.off <= data.count && $0.len <= data.count - $0.off })
        else { return Data() }
        var out = Data()
        func append16(_ v: Int) {
            out.append(UInt8((v >> 8) & 0xff)); out.append(UInt8(v & 0xff))
        }
        func append32(_ v: UInt32) {
            out.append(UInt8((v >> 24) & 0xff)); out.append(UInt8((v >> 16) & 0xff))
            out.append(UInt8((v >> 8) & 0xff)); out.append(UInt8(v & 0xff))
        }
        // sfntVersion 原样保留（TrueType 0x00010000 或 OTTO）
        out.append(contentsOf: b[0..<4])
        let keptTables = recs.count
        var pow2 = 1
        var log2 = 0
        while pow2 * 2 <= keptTables { pow2 *= 2; log2 += 1 }
        append16(keptTables)
        append16(pow2 * 16)                    // searchRange
        append16(log2)                         // entrySelector
        append16(keptTables * 16 - pow2 * 16)   // rangeShift
        var tableData = Data()
        tableData.reserveCapacity(recs.reduce(0) { $0 + ($1.len + 3) / 4 * 4 })
        var dataOffset = 12 + keptTables * 16
        for rec in recs {
            appendBytes(&out, rec.tag)
            append32(rec.checksum)
            append32(UInt32(dataOffset))
            append32(UInt32(rec.len))
            // 用原始字节拷贝，不 append Data 切片：0.4.4 崩溃正是
            // 空 Data（InlineSlice）追加映射文件切片时断言。
            if rec.len > 0 {
                data.withUnsafeBytes { raw in
                    if let start = raw.baseAddress {
                        tableData.append(start.advanced(by: rec.off).assumingMemoryBound(to: UInt8.self), count: rec.len)
                    }
                }
            }
            let padded = (rec.len + 3) / 4 * 4
            if padded > rec.len {
                tableData.append(Data(repeating: 0, count: padded - rec.len))
            }
            dataOffset += padded
        }
        out.reserveCapacity(out.count + tableData.count)
        if !tableData.isEmpty {
            tableData.withUnsafeBytes { raw in
                if let start = raw.baseAddress {
                    out.append(start.assumingMemoryBound(to: UInt8.self), count: tableData.count)
                }
            }
        }
        return out
    }

    private static func appendBytes(_ data: inout Data, _ bytes: [UInt8]) {
        data.append(contentsOf: bytes)
    }

    /// 把文字用指定字体渲染成灰度位图（白底黑字），尺寸与目标框一致，文字缩放贴合。
    static func renderTextBitmap(text: String, entry: FontEntry, data: Data,
                                 width: Int, height: Int) -> (pixels: [UInt8], image: UIImage)? {
        guard width > 4, height > 4 else { return nil }
        // 先按框高试排，量出宽度后等比缩放字号贴合框宽
        guard let probe = ctFont(entry: entry, data: data, size: CGFloat(height)) else { return nil }
        let probeLine = makeLine(text: text, font: probe)
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        var leading: CGFloat = 0
        let probeWidth = CGFloat(CTLineGetTypographicBounds(probeLine, &ascent, &descent, &leading))
        let probeHeight = ascent + descent
        guard probeWidth > 0, probeHeight > 0 else { return nil }
        let scale = min(CGFloat(width) / probeWidth, CGFloat(height) / probeHeight)
        let fontSize = max(4, CGFloat(height) * scale)
        guard let font = ctFont(entry: entry, data: data, size: fontSize) else { return nil }
        let line = makeLine(text: text, font: font)
        var a2: CGFloat = 0
        var d2: CGFloat = 0
        var l2: CGFloat = 0
        let lineWidth = CGFloat(CTLineGetTypographicBounds(line, &a2, &d2, &l2))

        let bytesPerRow = width
        var pixels = [UInt8](repeating: 255, count: width * height)
        let colorSpace = CGColorSpaceCreateDeviceGray()
        guard let ctx = CGContext(data: &pixels, width: width, height: height,
                                  bitsPerComponent: 8, bytesPerRow: bytesPerRow,
                                  space: colorSpace,
                                  bitmapInfo: CGImageAlphaInfo.none.rawValue)
        else { return nil }
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        // CGContext 原点在左下，基线放在垂直居中处
        let baselineY = (CGFloat(height) - (a2 + d2)) / 2 + d2
        ctx.textPosition = CGPoint(x: (CGFloat(width) - lineWidth) / 2, y: baselineY)
        CTLineDraw(line, ctx)
        guard let cgImage = ctx.makeImage() else { return nil }
        return (pixels, UIImage(cgImage: cgImage))
    }

    private static func makeLine(text: String, font: CTFont) -> CTLine {
        let attrs: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String):
                CGColor(gray: 0, alpha: 1)
        ]
        let attr = NSAttributedString(string: text, attributes: attrs)
        return CTLineCreateWithAttributedString(attr)
    }
}

/// 列表/首页字形预览「永」：首帧只显示系统字体占位，后台生成真实字形后替换。
/// 主线程零读盘，启动与滚动不卡。
struct GlyphPreviewView: View {
    let entry: FontEntry
    let fileURL: URL
    let size: CGFloat
    let color: Color
    @State private var ctFont: CTFont? = nil

    var body: some View {
        Text("永")
            .font(ctFont.map { Font(CTFontCreateCopyWithAttributes($0, size, nil, nil)) }
                  ?? .system(size: size))
            .foregroundStyle(color)
            .onAppear { load() }
            .onChange(of: entry.id) { _ in ctFont = nil; load() }
    }

    private func load() {
        if let cached = FontRender.cachedFont(entry: entry, size: size) {
            ctFont = cached
            return
        }
        FontRender.requestFont(entry: entry, fileURL: fileURL) { font in
            ctFont = font
        }
    }
}
