import Foundation
import UIKit
import Vision

struct OCRLine {
    let text: String
    let box: CGRect        // 像素坐标（左上原点）
    let crop: UIImage
    let cropPixels: [UInt8]
    let cropWidth: Int
    let cropHeight: Int
}

struct MatchCandidate: Identifiable {
    var id: String { entry.id }
    let entry: FontEntry
    let score: Double       // 0...1
    let renderImage: UIImage?
}

enum Recognizer {

    /// 方向归一化：把 UIImage 画成正向位图，后续坐标才对得上。
    static func normalized(_ image: UIImage) -> UIImage {
        if image.imageOrientation == .up { return image }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: image.size, format: format)
        return renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: image.size))
        }
    }

    static func ocrLines(in image: UIImage) -> [OCRLine] {
        guard let cg = image.cgImage else { return [] }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["zh-Hans", "en-US"]
        request.usesLanguageCorrection = false
        let handler = VNImageRequestHandler(cgImage: cg, options: [:])
        do { try handler.perform([request]) } catch { return [] }
        let observations = request.results ?? []
        let imgW = CGFloat(cg.width)
        let imgH = CGFloat(cg.height)
        var lines: [OCRLine] = []
        for obs in observations {
            guard let candidate = obs.topCandidates(1).first else { continue }
            let text = candidate.string.trimmingCharacters(in: .whitespaces)
            guard text.count >= 2 else { continue }
            // Vision 坐标：归一化、左下原点 -> 像素、左上原点
            let bb = obs.boundingBox
            let rect = CGRect(x: bb.minX * imgW,
                              y: (1 - bb.maxY) * imgH,
                              width: bb.width * imgW,
                              height: bb.height * imgH).integral
            guard rect.width >= 16, rect.height >= 8,
                  let cropped = cg.cropping(to: rect) else { continue }
            let w = cropped.width
            let h = cropped.height
            var pixels = [UInt8](repeating: 255, count: w * h)
            let space = CGColorSpaceCreateDeviceGray()
            guard let ctx = CGContext(data: &pixels, width: w, height: h,
                                      bitsPerComponent: 8, bytesPerRow: w,
                                      space: space,
                                      bitmapInfo: CGImageAlphaInfo.none.rawValue)
            else { continue }
            ctx.draw(cropped, in: CGRect(x: 0, y: 0, width: w, height: h))
            // CGContext 绘制会上下翻转，翻回来与渲染图同向
            pixels = flipVertically(pixels, width: w, height: h)
            lines.append(OCRLine(text: text, box: rect,
                                 crop: UIImage(cgImage: cropped),
                                 cropPixels: pixels, cropWidth: w, cropHeight: h))
        }
        // 长行更可靠，优先用最长的 4 行比对
        lines.sort(by: { $0.text.count > $1.text.count })
        return Array(lines.prefix(4))
    }

    /// 对字体库逐个渲染相同文字，与截图裁剪做二值图 IoU，返回 Top5。
    static func match(lines: [OCRLine], appState: AppState) -> [MatchCandidate] {
        var results: [MatchCandidate] = []
        // 同一 TTC 多面共享文件：每文件只映射读一次，不逐面重复读几十 MB。
        var dataByFile: [String: Data] = [:]
        for entry in appState.entries {
            let data: Data
            if let cached = dataByFile[entry.fileName] {
                data = cached
            } else if let loaded = appState.data(for: entry) {
                dataByFile = [entry.fileName: loaded]  // 只保留当前文件，防多份常驻
                data = loaded
            } else { continue }
            var weighted = 0.0
            var totalWeight = 0.0
            var bestImage: UIImage? = nil
            var bestScore = -1.0
            for line in lines {
                guard let rendered = FontRender.renderTextBitmap(
                    text: line.text, entry: entry, data: data,
                    width: line.cropWidth, height: line.cropHeight) else { continue }
                let score = similarity(crop: line.cropPixels,
                                       cropW: line.cropWidth, cropH: line.cropHeight,
                                       rendered: rendered.pixels)
                let weight = Double(line.text.count)
                weighted += score * weight
                totalWeight += weight
                if score > bestScore { bestScore = score; bestImage = rendered.image }
            }
            if totalWeight > 0 {
                results.append(MatchCandidate(entry: entry,
                                              score: weighted / totalWeight,
                                              renderImage: bestImage))
            }
        }
        results.sort(by: { $0.score > $1.score })
        return Array(results.prefix(5))
    }

    // MARK: 相似度

    private static let normW = 160
    private static let normH = 40

    /// 两张同尺寸灰度图 -> 二值墨迹 -> 缩放到统一网格 -> IoU。
    static func similarity(crop: [UInt8], cropW: Int, cropH: Int,
                           rendered: [UInt8]) -> Double {
        let a = inkMask(crop, width: cropW, height: cropH)
        let b = inkMask(rendered, width: cropW, height: cropH)
        var inter = 0
        var union = 0
        for i in 0..<a.count {
            if a[i] && b[i] { inter += 1 }
            if a[i] || b[i] { union += 1 }
        }
        guard union > 0 else { return 0 }
        return Double(inter) / Double(union)
    }

    private static func inkMask(_ pixels: [UInt8], width: Int, height: Int) -> [Bool] {
        // Otsu 阈值；墨迹占比过半说明是深底浅字，翻转极性
        let threshold = otsu(pixels)
        var darkCount = 0
        for p in pixels where p < threshold { darkCount += 1 }
        let invert = darkCount * 2 > pixels.count
        var mask = [Bool](repeating: false, count: normW * normH)
        for y in 0..<normH {
            let srcY = min(height - 1, y * height / normH)
            for x in 0..<normW {
                let srcX = min(width - 1, x * width / normW)
                let p = pixels[srcY * width + srcX]
                mask[y * normW + x] = invert ? p >= threshold : p < threshold
            }
        }
        return mask
    }

    private static func otsu(_ pixels: [UInt8]) -> UInt8 {
        var hist = [Int](repeating: 0, count: 256)
        for p in pixels { hist[Int(p)] += 1 }
        let total = pixels.count
        var sum = 0
        for i in 0..<256 { sum += i * hist[i] }
        var sumB = 0
        var wB = 0
        var maxVar = -1.0
        var threshold = 180
        for i in 0..<256 {
            wB += hist[i]
            if wB == 0 { continue }
            let wF = total - wB
            if wF == 0 { break }
            sumB += i * hist[i]
            let mB = Double(sumB) / Double(wB)
            let mF = Double(sum - sumB) / Double(wF)
            let between = Double(wB) * Double(wF) * (mB - mF) * (mB - mF)
            if between > maxVar { maxVar = between; threshold = i }
        }
        return UInt8(min(254, max(1, threshold)))
    }

    private static func flipVertically(_ pixels: [UInt8], width: Int, height: Int) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: pixels.count)
        for y in 0..<height {
            let src = y * width
            let dst = (height - 1 - y) * width
            out[dst..<dst + width] = pixels[src..<src + width]
        }
        return out
    }
}
