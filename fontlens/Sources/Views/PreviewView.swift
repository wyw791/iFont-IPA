import SwiftUI
import CoreText

struct PreviewView: View {
    @EnvironmentObject var store: FontStore
    @StateObject private var provider = PreviewFontProvider()
    @State private var text = "我爱的小字体预览 Abc123"
    @State private var size: Double = 20
    @State private var embolden: Double = 0      // ‰，真实轮廓加粗
    @State private var lineSpacing: Double = 6   // pt，多行行距


    /// 所有场景展示的字符集合，保证加粗子集全覆盖。
    private var allPreviewText: String {
        text + "12月30日星期三15:54这个字体装上效果怎么样春江潮水连海平海上明月共潮生"
            + "飞行模式关闭无线局域网蓝牙打开微信相册设置时钟现在"
            + "滟滟随波千万里何处春江无月明江流宛转绕芳甸月照花林皆似霰"
            + "The quick brown fox jumps over the lazy dog 0123456789"
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let entry = store.selected {
                        header(entry)
                        controls
                        phoneMockup(entry)
                    } else {
                        Text("先到字体库导入字体，再回来预览。")
                            .foregroundStyle(.secondary)
                            .padding(.top, 40)
                    }
                }
                .padding(16)
            }
            .navigationTitle("预览")
            .onAppear { syncProvider() }
            .onChange(of: store.selectedID) { _ in
                embolden = 0
                syncProvider()
            }
            .onChange(of: embolden) { _ in requestUpdate() }
            .onChange(of: text) { _ in requestUpdate() }
            .onChange(of: provider.emboldenCap) { cap in
                if embolden > cap { embolden = cap }
                requestUpdate()
            }
        }
    }

    private func syncProvider() {
        provider.load(entry: store.selected, store: store)
        requestUpdate()
    }

    private func requestUpdate() {
        provider.update(entryID: store.selected?.id,
                        emboldenPermille: embolden, text: allPreviewText)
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
            sliderRow(title: "字号", value: $size, range: 12...44, step: 1,
                      display: "\(Int(size))")
            sliderRow(title: "粗细", value: $embolden,
                      range: 0...max(0.5, provider.emboldenCap), step: 0.5,
                      display: String(format: "+%.1f‰", embolden))
                .disabled(!provider.weightAdjustable)
                .opacity(provider.weightAdjustable ? 1 : 0.4)
            if provider.outlineType == "CFF" && !provider.isVariable {
                Text("CFF 轮廓字体不支持真实加粗，粗细不可调（不做描边模拟）。")
                    .font(.caption).foregroundStyle(.orange)
            } else if provider.isVariable {
                Text("可变字体：粗细走 wght 轴实例化，实时预览。")
                    .font(.caption).foregroundStyle(.secondary)
            } else if provider.weightAdjustable {
                Text("粗细为真实轮廓外扩，所见即所得；上限按字重/UPM 动态限制，防孔洞糊死。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            sliderRow(title: "行距", value: $lineSpacing, range: 0...30, step: 1,
                      display: "\(Int(lineSpacing))")
            // 多行实时预览（行距只对多行文本生效）
            Text(text + "\n春江潮水连海平\n海上明月共潮生")
                .font(font(CGFloat(size)))
                .lineSpacing(CGFloat(lineSpacing))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(Color(.secondarySystemBackground),
                            in: RoundedRectangle(cornerRadius: 14))
        }
    }

    private func sliderRow(title: String, value: Binding<Double>,
                           range: ClosedRange<Double>, step: Double,
                           display: String) -> some View {
        HStack {
            Text(title).font(.subheadline)
            Slider(value: value, in: range, step: step)
            Text(display).font(.subheadline.monospacedDigit())
                .frame(width: 52, alignment: .trailing)
        }
    }

    /// 当前预览字体缩放到指定字号；尚未就绪时回退系统字体。
    private func font(_ pt: CGFloat) -> Font {
        guard let ct = provider.ctFont else { return .system(size: pt) }
        return Font(PreviewFontProvider.scaled(ct, size: pt))
    }

    // MARK: 整张手机效果图

    /// 一张完整的手机效果图：所有场景拼进同一个大圆角手机框，
    /// 全部用当前字体 + 字号/粗细/行距实时渲染。
    @ViewBuilder
    private func phoneMockup(_ entry: FontEntry) -> some View {
        let s = CGFloat(size)   // 正文字号基准，默认 20pt
        VStack(spacing: 0) {
            // 状态栏 + 锁屏（渐变壁纸区）
            VStack(spacing: 0) {
                HStack {
                    Text("15:54").font(font(s * 0.85)).bold()
                    Spacer()
                    HStack(spacing: 6) {
                        Image(systemName: "antenna.radiowaves.left.and.right")
                        Text("5G").font(font(s * 0.75))
                        Image(systemName: "wifi")
                        Image(systemName: "battery.75")
                    }
                    .font(.system(size: s * 0.7))
                }
                .padding(.horizontal, 22)
                .padding(.top, 14)
                VStack(spacing: 4) {
                    Text("12月30日 星期三").font(font(s * 0.95))
                    Text("15:54").font(font(s * 4.2))
                    Text(text).font(font(s * 0.95)).lineLimit(1)
                }
                .padding(.top, 26)
                // 通知横幅（锁屏通知样式）
                HStack(alignment: .top, spacing: 12) {
                    RoundedRectangle(cornerRadius: 10)
                        .fill(Color.green)
                        .frame(width: 44, height: 44)
                        .overlay(Text("微").foregroundStyle(.white).font(font(s)))
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text("微信").font(font(s * 0.9)).bold()
                            Spacer()
                            Text("现在").font(font(s * 0.75)).opacity(0.8)
                        }
                        Text(text).font(font(s * 0.95)).lineLimit(2)
                            .lineSpacing(CGFloat(lineSpacing))
                    }
                }
                .padding(14)
                .background(.white.opacity(0.28),
                            in: RoundedRectangle(cornerRadius: 22))
                .padding(.horizontal, 14)
                .padding(.top, 30)
                .padding(.bottom, 34)
            }
            .foregroundStyle(.white)
            .background(LinearGradient(colors: [.indigo, .purple],
                                       startPoint: .topLeading, endPoint: .bottomTrailing))

            // 微信聊天
            VStack(alignment: .leading, spacing: 12) {
                bubble(text, mine: false, size: s)
                bubble("这个字体装上效果怎么样？", mine: true, size: s)
                bubble("春江潮水连海平，海上明月共潮生", mine: false, size: s)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(Color(.secondarySystemBackground))

            Divider()

            // 设置列表
            VStack(spacing: 0) {
                settingRow("飞行模式", "关闭", s)
                Divider()
                settingRow("无线局域网", "HomeWiFi", s)
                Divider()
                settingRow("蓝牙", "打开", s)
                Divider()
                settingRow(text, "", s)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
            .background(Color(.systemBackground))

            Divider()

            // 桌面图标行
            HStack(spacing: 26) {
                ForEach(["微信", "相册", "设置", "时钟"], id: \.self) { name in
                    VStack(spacing: 6) {
                        RoundedRectangle(cornerRadius: 16)
                            .fill(Color.accentColor.opacity(0.85))
                            .frame(width: 64, height: 64)
                        Text(name).font(font(max(13, s * 0.7)))
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 20)
            .background(Color(.secondarySystemBackground))

            Divider()

            // 文章段落
            VStack(alignment: .leading, spacing: 10) {
                Text(text).font(font(s * 1.15)).bold()
                Text("春江潮水连海平，海上明月共潮生。滟滟随波千万里，何处春江无月明。江流宛转绕芳甸，月照花林皆似霰。")
                    .font(font(s))
                    .lineSpacing(CGFloat(lineSpacing))
                Text("The quick brown fox jumps over the lazy dog 0123456789")
                    .font(font(s * 0.95))
                    .foregroundStyle(.secondary)
                    .lineSpacing(CGFloat(lineSpacing))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(18)
            .background(Color(.systemBackground))
        }
        .clipShape(RoundedRectangle(cornerRadius: 36))
        .overlay(RoundedRectangle(cornerRadius: 36)
            .stroke(Color.primary.opacity(0.18), lineWidth: 2))
        .shadow(color: .black.opacity(0.12), radius: 12, y: 4)
    }

    private func bubble(_ t: String, mine: Bool, size s: CGFloat) -> some View {
        HStack {
            if mine { Spacer(minLength: 40) }
            Text(t)
                .font(font(s))
                .padding(.horizontal, 14).padding(.vertical, 10)
                .background(mine ? Color.green.opacity(0.85) : Color(.systemBackground),
                            in: RoundedRectangle(cornerRadius: 10))
            if !mine { Spacer(minLength: 40) }
        }
    }

    private func settingRow(_ name: String, _ value: String, _ s: CGFloat) -> some View {
        HStack {
            Text(name).font(font(s)).lineLimit(1)
            Spacer()
            if !value.isEmpty {
                Text(value).font(font(s * 0.9)).foregroundStyle(.secondary)
            }
            Image(systemName: "chevron.right")
                .font(.caption).foregroundStyle(.tertiary)
        }
        .padding(.vertical, 10)
    }
}
