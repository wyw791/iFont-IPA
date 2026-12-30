import Foundation

/// 转换引擎接口（M1 Python 原型 core/ifont_core 的 Swift 移植目标）。
/// 实现要求：大小/行距百分比、真实轮廓加粗、两套兼容层模板真正切换、
/// 预览与转换共用同一字形管线。当前为接口占位，未实现。
enum CompatLayer: String {
    case ios9_17 = "ios9-17"
    case ios18_27 = "ios18-27"

    var outputName: String {
        switch self {
        case .ios9_17: return "PingFang.ttc"
        case .ios18_27: return "PingFangUI.ttc"
        }
    }

    static func forCurrentSystem() -> CompatLayer {
        let major = ProcessInfo.processInfo.operatingSystemVersion.majorVersion
        return major >= 18 ? .ios18_27 : .ios9_17
    }
}

struct ConvertOptions {
    var mode: String = "dual"           // single / dual / triple
    var compat: CompatLayer = .forCurrentSystem()
    var sizePct: Double = 0             // -30...30
    var linePct: Double = 0             // -50...100
    var emboldenPermille: Double = 0    // 真实加粗强度，上限按字体验证
}

enum FontEngine {
    // TODO(M1): 移植 core/ifont_core/convert.py
    static func convert(input: URL, options: ConvertOptions) throws -> URL {
        throw NSError(domain: "iFont", code: -1,
                      userInfo: [NSLocalizedDescriptionKey: "FontEngine 尚未实现"])
    }

    // TODO(M3): 预览子集生成 + 实时真实加粗（CoreText 注册）
    // TODO(M1): 缺字检测（GB2312 覆盖率）
}
