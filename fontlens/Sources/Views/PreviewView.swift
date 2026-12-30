import SwiftUI
import CoreText

struct PreviewView: View {
    @EnvironmentObject var store: FontStore
    @State private var text = "我爱的小字体预览 Abc123"
    @State private var size: Double = 20

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let entry = store.selected {
                        header(entry)
                        controls
                        scenes(entry)
                    } else {
                        Text("先到字体库导入字体，再回来预览。")
                            .foregroundStyle(.secondary)
                            .padding(.top, 40)
                    }
                }
                .padding(16)
            }
            .navigationTitle("预览")
        }
    }

    private func header(_ entry: FontEntry) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(entry.displayName).font(.title3.bold())
            Text("\(entry.family) · \(entry.subfamily) · 字重 \(entry.weight) · \(entry.glyphCount) 字形 · UPM \(entry.unitsPerEm)")
                .font(.caption).foregroundStyle(.secondary)
            if !entry.postScriptName.isEmpty {
                Text("PostScript: \(entry.postScriptName)")
                    .font(.caption2).foregroundStyle(.secondary)
            }
        }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField("预览文字", text: $text)
                .textFieldStyle(.roundedBorder)
            HStack {
                Text("字号").font(.subheadline)
                Slider(value: $size, in: 12...44, step: 1)
                Text("\(Int(size))").font(.subheadline.monospacedDigit())
                    .frame(width: 32, alignment: .trailing)
            }
        }
    }

    private func font(_ entry: FontEntry, _ pt: CGFloat) -> Font {
        guard let data = store.data(for: entry),
              let ct = FontRender.ctFont(entry: entry, data: data, size: pt)
        else { return .system(size: pt) }
        return Font(ct)
    }

    @ViewBuilder
    private func scenes(_ entry: FontEntry) -> some View {
        let s = CGFloat(size)
        // 锁屏时钟
        sceneCard(title: "锁屏") {
            VStack(spacing: 2) {
                Text("12月30日 星期三").font(font(entry, s * 0.8))
                Text("15:54").font(font(entry, s * 3.2))
                Text(text).font(font(entry, s * 0.8)).lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 18)
            .foregroundStyle(.white)
            .background(LinearGradient(colors: [.indigo, .purple],
                                       startPoint: .topLeading, endPoint: .bottomTrailing),
                        in: RoundedRectangle(cornerRadius: 20))
        }
        // 微信聊天
        sceneCard(title: "微信聊天") {
            VStack(alignment: .leading, spacing: 8) {
                bubble(entry, text, mine: false, size: s)
                bubble(entry, "这个字体装上效果怎么样？", mine: true, size: s)
                bubble(entry, "春江潮水连海平，海上明月共潮生", mine: false, size: s)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(Color(.secondarySystemBackground),
                        in: RoundedRectangle(cornerRadius: 16))
        }
        // 设置列表
        sceneCard(title: "设置列表") {
            VStack(spacing: 0) {
                settingRow(entry, "飞行模式", "关闭", s)
                Divider()
                settingRow(entry, "无线局域网", "HomeWiFi", s)
                Divider()
                settingRow(entry, "蓝牙", "打开", s)
                Divider()
                settingRow(entry, text, "", s)
            }
            .padding(.horizontal, 12)
            .background(Color(.secondarySystemBackground),
                        in: RoundedRectangle(cornerRadius: 16))
        }
        // 通知横幅
        sceneCard(title: "通知横幅") {
            HStack(alignment: .top, spacing: 10) {
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color.green)
                    .frame(width: 36, height: 36)
                    .overlay(Text("微").foregroundStyle(.white).font(.headline))
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text("微信").font(font(entry, s * 0.85)).bold()
                        Spacer()
                        Text("现在").font(.caption).foregroundStyle(.secondary)
                    }
                    Text(text).font(font(entry, s * 0.9)).lineLimit(2)
                }
            }
            .padding(12)
            .background(Color(.secondarySystemBackground),
                        in: RoundedRectangle(cornerRadius: 20))
        }
        // 桌面图标标签
        sceneCard(title: "桌面图标") {
            HStack(spacing: 22) {
                ForEach(["微信", "相册", "设置", "时钟"], id: \.self) { name in
                    VStack(spacing: 5) {
                        RoundedRectangle(cornerRadius: 14)
                            .fill(Color.accentColor.opacity(0.85))
                            .frame(width: 56, height: 56)
                        Text(name).font(font(entry, max(11, s * 0.6)))
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .background(Color(.secondarySystemBackground),
                        in: RoundedRectangle(cornerRadius: 16))
        }
        // 文章段落
        sceneCard(title: "文章段落") {
            VStack(alignment: .leading, spacing: 8) {
                Text(text).font(font(entry, s * 1.1)).bold()
                Text("春江潮水连海平，海上明月共潮生。滟滟随波千万里，何处春江无月明。江流宛转绕芳甸，月照花林皆似霰。")
                    .font(font(entry, s))
                    .lineSpacing(6)
                Text("The quick brown fox jumps over the lazy dog 0123456789")
                    .font(font(entry, s * 0.9))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(Color(.secondarySystemBackground),
                        in: RoundedRectangle(cornerRadius: 16))
        }
    }

    private func sceneCard<Content: View>(title: String,
                                          @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.subheadline.bold()).foregroundStyle(.secondary)
            content()
        }
    }

    private func bubble(_ entry: FontEntry, _ t: String, mine: Bool, size s: CGFloat) -> some View {
        HStack {
            if mine { Spacer(minLength: 40) }
            Text(t)
                .font(font(entry, s))
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(mine ? Color.green.opacity(0.85) : Color(.systemBackground),
                            in: RoundedRectangle(cornerRadius: 10))
            if !mine { Spacer(minLength: 40) }
        }
    }

    private func settingRow(_ entry: FontEntry, _ name: String, _ value: String, _ s: CGFloat) -> some View {
        HStack {
            Text(name).font(font(entry, s)).lineLimit(1)
            Spacer()
            if !value.isEmpty {
                Text(value).font(font(entry, s * 0.9)).foregroundStyle(.secondary)
            }
            Image(systemName: "chevron.right")
                .font(.caption).foregroundStyle(.tertiary)
        }
        .padding(.vertical, 10)
    }
}
