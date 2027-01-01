import Foundation
import CoreText
import CoreGraphics

/// 实时预览引擎：用处理后的真实字形渲染（禁止描边模拟）。
/// - 静态 glyf：只对预览文本字形做真实轮廓外扩/内缩（负值变细），子集重建后交给 CoreText；
/// - 可变字体：wght 轴实例化；
/// - CFF：子集字形转 glyf 后同一外扩/内缩管线，真实粗细。
/// 大小/行距在视图层缩放，不触发重建；粗细变化节流重建（约 60ms 一帧）。
final class PreviewEngine: ObservableObject {
    /// 当前预览字体（基准字号 30，视图按需缩放）。
    @Published private(set) var ctFont: CTFont? = nil
    @Published private(set) var isVariablePreview: Bool = false
    /// 当前选中面的粗细上限/可调性（预览页悬浮面板用，合并 FontLens 行为）。
    @Published private(set) var emboldenCap: Double = 0
    /// 加粗安全值：超过后界面提示孔洞可能糊死（不禁用）。
    @Published private(set) var emboldenSafeCap: Double = 0
    /// 变细下限幅度（‰，正数）：粗细滑杆范围 -thinCap...emboldenCap。
    @Published private(set) var thinCap: Double = 0
    @Published private(set) var weightAdjustable: Bool = false
    @Published private(set) var outlineType: String = ""
    @Published private(set) var isVariable: Bool = false

    static let baseSize: CGFloat = 30

    private let queue = DispatchQueue(label: "ifont.preview", qos: .userInitiated)
    private var pendingWork: DispatchWorkItem? = nil
    private var generation = 0
    private var lastKey: String = ""

    /// 请求更新预览。text 应包含预览区与多场景用到的全部字符，
    /// 保证子集加粗覆盖所有展示字形。
    func update(parsed: ParsedFont?, entryID: String?,
                faceIndex: Int? = nil,
                emboldenPermille: Double, text: String) {
        guard let parsed = parsed, let entryID = entryID else {
            // 删除当前字体时取消在途重建，防止旧字体预览写回。
            pendingWork?.cancel()
            pendingWork = nil
            generation += 1
            ctFont = nil
            lastKey = ""
            emboldenCap = 0
            emboldenSafeCap = 0
            thinCap = 0
            weightAdjustable = false
            outlineType = ""
            isVariable = false
            return
        }
        let resolvedFace = (faceIndex != nil && faceIndex! >= 0
                            && faceIndex! < parsed.faces.count)
            ? faceIndex! : parsed.primaryFaceIndex
        let selFace = parsed.faces[resolvedFace]
        emboldenCap = selFace.emboldenCapPermille
        emboldenSafeCap = selFace.emboldenSafeCapPermille
        thinCap = selFace.thinCapPermille
        weightAdjustable = selFace.emboldenCapPermille > 0 || selFace.thinCapPermille > 0
        outlineType = selFace.outlineType
        isVariable = selFace.isVariable
        let rounded = (emboldenPermille * 2).rounded() / 2   // 0.5‰ 量化，减少重建
        let key = "\(entryID)|\(resolvedFace)|\(rounded)|\(text.hashValue)"
        guard key != lastKey else { return }
        lastKey = key
        generation += 1
        let gen = generation
        pendingWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            let faceIndex = resolvedFace
            let face = parsed.faces[faceIndex]
            var font: CTFont? = nil
            var variable = false
            if face.isVariable, let axis = face.wghtAxis {
                // 可变字体：wght 轴（每 12.5‰ ≈ +400 字重，映射同步放大，钳制在轴范围内）
                variable = true
                let data = FontEngine.previewFontData(
                    parsed: parsed, faceIndex: faceIndex,
                    emboldenPermille: 0, text: text)
                if let base = Self.makeCTFont(data: data, size: Self.baseSize) {
                    let target = min(axis.maxValue,
                                     max(axis.minValue,
                                         axis.defaultValue + rounded * 12.5))
                    font = Self.variationFont(base: base, wght: target,
                                              size: Self.baseSize) ?? base
                }
            } else {
                let data = FontEngine.previewFontData(
                    parsed: parsed, faceIndex: faceIndex,
                    emboldenPermille: rounded, text: text)
                font = Self.makeCTFont(data: data, size: Self.baseSize)
            }
            DispatchQueue.main.async {
                guard self.generation == gen else { return }
                self.ctFont = font
                self.isVariablePreview = variable
            }
        }
        pendingWork = work
        // 拖动滑杆时节流：60ms 后执行最新参数
        queue.asyncAfter(deadline: .now() + 0.06, execute: work)
    }

    /// 由字体数据创建 CTFont（不注册到系统，无名称冲突问题）。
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
