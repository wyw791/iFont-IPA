import Foundation
import CoreText
import CoreGraphics
import UIKit

/// 从字体数据直接创建 CTFont（不注册系统），TTC 提取单面重组 SFNT。
/// 合并自 FontLens；字节读取改用 iFont FontBinary 的 u16be/u32be，不再依赖 FontInfoParser。
enum FontRender {
    private static var cache: [String: CTFont] = [:]
    private static let lock = NSLock()

    static func invalidate(entryID: String) {
        lock.lock(); cache.removeValue(forKey: entryID); lock.unlock()
    }


    /// TTC 中指定面的表目录偏移（单面提取用；原 FontLens FontInfoParser 逻辑）。
    static func faceOffset(data: Data, faceIndex: Int) -> Int {
        let b = [UInt8](data)
        guard b.count >= 12 else { return 0 }
        if tagString(b, 0) == "ttcf" {
            let num = Int(u32be(b, 8))
            if faceIndex >= 0 && faceIndex < num {
                return Int(u32be(b, 12 + faceIndex * 4))
            }
        }
        return 0
    }

    /// 列表字形预览用：先查缓存，命中时不读文件（大 TTC 多面列表不反复读盘）。
    static func ctFont(entry: FontEntry, fileURL: URL, size: CGFloat) -> CTFont? {
        lock.lock()
        let cached = cache[entry.id]
        lock.unlock()
        if let base = cached {
            return CTFontCreateCopyWithAttributes(base, size, nil, nil)
        }
        guard let data = try? Data(contentsOf: fileURL) else { return nil }
        return ctFont(entry: entry, data: data, size: size)
    }

    static func ctFont(entry: FontEntry, data: Data, size: CGFloat) -> CTFont? {
        lock.lock()
        let cached = cache[entry.id]
        lock.unlock()
        if let base = cached {
            return CTFontCreateCopyWithAttributes(base, size, nil, nil)
        }
        let faceData = entry.faceCount > 1
            ? extractFace(data: data, faceIndex: entry.faceIndexValue) : data
        guard let provider = CGDataProvider(data: faceData as CFData),
              let cgFont = CGFont(provider) else { return nil }
        let base = CTFontCreateWithGraphicsFont(cgFont, 100, nil, nil)
        lock.lock(); cache[entry.id] = base; lock.unlock()
        return CTFontCreateCopyWithAttributes(base, size, nil, nil)
    }

    /// 把 TTC 的某一面重组成独立 SFNT（表数据原样拷贝，偏移重排）。
    static func extractFace(data: Data, faceIndex: Int) -> Data {
        let b = [UInt8](data)
        let offset = faceOffset(data: data, faceIndex: faceIndex)
        guard offset + 12 <= b.count else { return data }
        let numTables = u16be(b, offset + 4)
        guard numTables > 0, numTables < 256 else { return data }
        struct Rec { let tag: [UInt8]; let checksum: UInt32; let off: Int; let len: Int }
        var recs: [Rec] = []
        for i in 0..<numTables {
            let r = offset + 12 + i * 16
            guard r + 16 <= b.count else { return data }
            recs.append(Rec(tag: Array(b[r..<r + 4]),
                            checksum: u32be(b, r + 4),
                            off: Int(u32be(b, r + 8)),
                            len: Int(u32be(b, r + 12))))
        }
        var out = Data()
        func append16(_ v: Int) {
            out.append(UInt8((v >> 8) & 0xff)); out.append(UInt8(v & 0xff))
        }
        func append32(_ v: UInt32) {
            out.append(UInt8((v >> 24) & 0xff)); out.append(UInt8((v >> 16) & 0xff))
            out.append(UInt8((v >> 8) & 0xff)); out.append(UInt8(v & 0xff))
        }
        // sfntVersion 原样保留（TrueType 0x00010000 或 OTTO）
        out.append(contentsOf: b[offset..<offset + 4])
        var pow2 = 1
        var log2 = 0
        while pow2 * 2 <= numTables { pow2 *= 2; log2 += 1 }
        append16(numTables)
        append16(pow2 * 16)                    // searchRange
        append16(log2)                         // entrySelector
        append16(numTables * 16 - pow2 * 16)   // rangeShift
        var tableData = Data()
        var dataOffset = 12 + numTables * 16
        for rec in recs {
            appendBytes(&out, rec.tag)
            append32(rec.checksum)
            append32(UInt32(dataOffset))
            append32(UInt32(rec.len))
            let end = min(rec.off + rec.len, b.count)
            if rec.off < end { tableData.append(contentsOf: b[rec.off..<end]) }
            let padded = (rec.len + 3) / 4 * 4
            if padded > rec.len {
                tableData.append(Data(repeating: 0, count: padded - rec.len))
            }
            dataOffset += padded
        }
        out.append(tableData)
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
