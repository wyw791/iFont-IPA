import SwiftUI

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
