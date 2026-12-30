import SwiftUI

/// 全局布局常量。自定义底部 TabBar 高度（图标+文字+内边距，不含安全区）：
/// 悬浮圆钮/面板等覆盖层定位时须在底部额外让出这段高度，
/// 否则会被 TabBar 遮挡（真机截图圆钮只露一半）。
enum AppLayout {
    static let tabBarHeight: CGFloat = 62
}

/// 6 套可切换主题（UI 定稿）。跟随系统时深色用曜石黑金、浅色用海盐蓝白。
struct AppTheme: Identifiable, Equatable {
    let id: String
    let name: String
    let desc: String
    let bg: Color
    let surface: Color
    let surface2: Color
    let text: Color
    let muted: Color
    let line: Color
    let accent: Color
    let accent2: Color
    let onAccent: Color

    static func hex(_ v: UInt32) -> Color {
        Color(red: Double((v >> 16) & 0xFF) / 255,
              green: Double((v >> 8) & 0xFF) / 255,
              blue: Double(v & 0xFF) / 255)
    }

    static let all: [AppTheme] = [
        .init(id: "indigo", name: "靛蓝青绿", desc: "经典配色",
              bg: hex(0xF4F6FF), surface: .white, surface2: hex(0xE8ECFF),
              text: hex(0x171A2E), muted: hex(0x737A94), line: hex(0xDDE2F5),
              accent: hex(0x6366F1), accent2: hex(0x14B8A6), onAccent: .white),
        .init(id: "ink", name: "曜石黑金", desc: "高级、沉稳",
              bg: hex(0x0B0B10), surface: hex(0x17171F), surface2: hex(0x20202A),
              text: hex(0xF6EFE3), muted: hex(0xAAA193), line: hex(0x2C2C38),
              accent: hex(0xD4AF37), accent2: hex(0xF0D48A), onAccent: hex(0x211A05)),
        .init(id: "cream", name: "奶油橘粉", desc: "温暖、活泼",
              bg: hex(0xFFF6EC), surface: .white, surface2: hex(0xFFF0DF),
              text: hex(0x3D2415), muted: hex(0x96745D), line: hex(0xF0DDC9),
              accent: hex(0xF97316), accent2: hex(0xEC4899), onAccent: .white),
        .init(id: "celadon", name: "青瓷绿", desc: "清爽、东方感",
              bg: hex(0xEDF6F1), surface: .white, surface2: hex(0xE2F0E8),
              text: hex(0x12352B), muted: hex(0x6B8A7F), line: hex(0xCFE3D8),
              accent: hex(0x0F766E), accent2: hex(0x65A30D), onAccent: .white),
        .init(id: "ocean", name: "海盐蓝白", desc: "干净、原生感",
              bg: hex(0xEDF5FF), surface: .white, surface2: hex(0xE1EEFC),
              text: hex(0x102A43), muted: hex(0x6D87A0), line: hex(0xCFE0F2),
              accent: hex(0x2563EB), accent2: hex(0x06B6D4), onAccent: .white),
        .init(id: "sakura", name: "樱雾紫粉", desc: "柔和、梦幻",
              bg: hex(0xFDF2F8), surface: .white, surface2: hex(0xFAE7F3),
              text: hex(0x3B1830), muted: hex(0x9A718C), line: hex(0xF3D3E6),
              accent: hex(0xDB2777), accent2: hex(0x8B5CF6), onAccent: .white),
    ]

    static func byID(_ id: String) -> AppTheme {
        all.first { $0.id == id } ?? all[1] // 默认曜石黑金
    }
}

final class ThemeStore: ObservableObject {
    @AppStorage("themeID") var themeID: String = "ink"
    @AppStorage("followSystem") var followSystem: Bool = false

    func current(colorScheme: ColorScheme) -> AppTheme {
        if followSystem {
            return AppTheme.byID(colorScheme == .dark ? "ink" : "ocean")
        }
        return AppTheme.byID(themeID)
    }
}

/// 紧凑自定义滑杆：替代系统 Slider（真机上圆钮巨大白色、很抢眼）。
/// 轨道 4pt 圆角、主题色填充已选段，圆钮 20pt 白底描边带阴影。
/// 点按/拖动均可调，step 非 nil 时吸附到步长网格；
/// onEditingEnded 在松手时回调（CFF 字重面吸附用）。
struct CompactSlider: View {
    let theme: AppTheme
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step: Double? = nil
    var onEditingEnded: (() -> Void)? = nil

    private let thumbSize: CGFloat = 20
    private let trackHeight: CGFloat = 4

    var body: some View {
        GeometryReader { geo in
            let width = max(1, geo.size.width)
            let fraction = fraction(for: value)
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(theme.line)
                    .frame(height: trackHeight)
                Capsule()
                    .fill(theme.accent)
                    .frame(width: max(trackHeight, width * fraction),
                           height: trackHeight)
                Circle()
                    .fill(Color.white)
                    .frame(width: thumbSize, height: thumbSize)
                    .overlay(Circle().stroke(theme.line, lineWidth: 0.8))
                    .shadow(color: .black.opacity(0.18), radius: 3, x: 0, y: 1)
                    .offset(x: (width - thumbSize) * fraction)
            }
            .frame(height: 24)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { gesture in
                        let x = min(max(gesture.location.x, 0), width)
                        setValue(fraction: Double(x / width))
                    }
                    .onEnded { _ in onEditingEnded?() }
            )
        }
        .frame(height: 24)
        .accessibilityElement(children: .ignore)
        .accessibilityValue(Text("\(Int(value.rounded()))"))
        .accessibilityAdjustableAction { direction in
            let delta = step ?? (range.upperBound - range.lowerBound) / 20
            switch direction {
            case .increment: setValue(value + delta)
            case .decrement: setValue(value - delta)
            @unknown default: break
            }
            onEditingEnded?()
        }
    }

    private func fraction(for v: Double) -> CGFloat {
        let span = range.upperBound - range.lowerBound
        guard span > 0 else { return 0 }
        return CGFloat(min(1, max(0, (v - range.lowerBound) / span)))
    }

    private func setValue(fraction f: Double) {
        setValue(range.lowerBound + f * (range.upperBound - range.lowerBound))
    }

    private func setValue(_ v: Double) {
        var next = min(max(v, range.lowerBound), range.upperBound)
        if let step = step, step > 0 {
            next = (next / step).rounded() * step
            next = min(max(next, range.lowerBound), range.upperBound)
        }
        if next != value { value = next }
    }
}
