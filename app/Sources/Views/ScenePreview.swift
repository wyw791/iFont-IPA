import SwiftUI
import CoreText

/// 多场景预览固定文案（同时用于预览子集字形收集）。
enum PreviewTexts {
    static let sampleLine = "春江潮水连海平"
    static let sampleLine2 = "海上明月共潮生"
    static let lockDate = "12月30日 星期三"
    static let lockTime = "9:41"
    static let chatMine = "新字体装好了，看看效果怎么样？"
    static let chatOther = "粗细刚刚好，行距也舒服多了"
    static let settingsRows = ["通用", "显示与亮度", "墙纸", "通知"]
    static let notificationTitle = "信息"
    static let notificationBody = "字体转换完成，PingFang.ttc 已导出"

    static var allSceneText: String {
        sampleLine + sampleLine2 + lockDate + lockTime + chatMine + chatOther
            + settingsRows.joined() + notificationTitle + notificationBody
            + "0123456789:·"
    }
}

/// 用处理后字形渲染的四种场景：锁屏时钟 / 微信聊天 / 设置列表 / 通知横幅。
struct ScenePreview: View {
    let theme: AppTheme
    let ctFont: CTFont?
    let sizePct: Double
    let linePct: Double

    private func font(_ base: CGFloat) -> Font {
        let size = base * CGFloat(1 + sizePct / 100)
        if let ctFont = ctFont {
            return Font(PreviewEngine.scaled(ctFont, size: size))
        }
        return .system(size: size)
    }

    private var lineSpacing: CGFloat {
        CGFloat(6 * linePct / 100)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("多场景预览").font(.caption.bold()).foregroundStyle(theme.muted)
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())],
                      spacing: 12) {
                lockScreenCard
                chatCard
                settingsCard
                notificationCard
            }
        }
    }

    private var lockScreenCard: some View {
        VStack(spacing: 2) {
            Text(PreviewTexts.lockDate)
                .font(font(13)).foregroundStyle(.white.opacity(0.9))
            Text(PreviewTexts.lockTime)
                .font(font(44)).foregroundStyle(.white)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, minHeight: 118, alignment: .top)
        .padding(12)
        .background(
            LinearGradient(colors: [theme.accent, theme.accent2],
                           startPoint: .topLeading, endPoint: .bottomTrailing),
            in: RoundedRectangle(cornerRadius: 20))
        .overlay(alignment: .bottomLeading) {
            Text("锁屏时钟").font(.caption2).foregroundStyle(.white.opacity(0.85))
                .padding(10)
        }
    }

    private var chatCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Spacer(minLength: 24)
                Text(PreviewTexts.chatMine)
                    .font(font(13)).lineSpacing(lineSpacing)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10).padding(.vertical, 7)
                    .background(Color(red: 0.35, green: 0.76, blue: 0.35),
                                in: RoundedRectangle(cornerRadius: 10))
            }
            HStack {
                Text(PreviewTexts.chatOther)
                    .font(font(13)).lineSpacing(lineSpacing)
                    .foregroundStyle(theme.text)
                    .padding(.horizontal, 10).padding(.vertical, 7)
                    .background(theme.surface2, in: RoundedRectangle(cornerRadius: 10))
                Spacer(minLength: 24)
            }
            Spacer(minLength: 0)
            Text("微信聊天").font(.caption2).foregroundStyle(theme.muted)
        }
        .frame(maxWidth: .infinity, minHeight: 118, alignment: .topLeading)
        .padding(12)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 20))
    }

    private var settingsCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(PreviewTexts.settingsRows.enumerated()), id: \.offset) { i, row in
                HStack {
                    Text(row).font(font(14)).foregroundStyle(theme.text)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption2).foregroundStyle(theme.muted)
                }
                .padding(.vertical, 6)
                if i < PreviewTexts.settingsRows.count - 1 {
                    Divider().overlay(theme.line)
                }
            }
            Spacer(minLength: 0)
            Text("设置列表").font(.caption2).foregroundStyle(theme.muted)
        }
        .frame(maxWidth: .infinity, minHeight: 118, alignment: .topLeading)
        .padding(12)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 20))
    }

    private var notificationCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color.green)
                    .frame(width: 32, height: 32)
                    .overlay(Image(systemName: "message.fill")
                        .font(.caption).foregroundStyle(.white))
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(PreviewTexts.notificationTitle)
                            .font(font(13)).foregroundStyle(theme.text)
                        Spacer()
                        Text("现在").font(.caption2).foregroundStyle(theme.muted)
                    }
                    Text(PreviewTexts.notificationBody)
                        .font(font(13)).lineSpacing(lineSpacing)
                        .foregroundStyle(theme.muted)
                }
            }
            .padding(10)
            .background(theme.surface2, in: RoundedRectangle(cornerRadius: 16))
            Spacer(minLength: 0)
            Text("通知横幅").font(.caption2).foregroundStyle(theme.muted)
        }
        .frame(maxWidth: .infinity, minHeight: 118, alignment: .topLeading)
        .padding(12)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 20))
    }
}
