import SwiftUI
import CoreText
import UIKit

struct PreviewView: View {
    @EnvironmentObject var store: FontStore
    @StateObject private var provider = PreviewFontProvider()
    @State private var text = "我爱的小字体预览 Abc123"
    @State private var size: Double = 22
    @State private var embolden: Double = 0      // ‰，真实轮廓加粗
    @State private var lineSpacing: Double = 6   // pt，多行行距
    @State private var controlsExpanded = true
    @State private var showFullscreen = false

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
                VStack(alignment: .leading, spacing: 12) {
                    if let entry = store.selected {
                        VStack(alignment: .leading, spacing: 12) {
                            header(entry)
                            controlsBar
                            if controlsExpanded {
                                controls
                            }
                        }
                        .padding(.horizontal, 16)
                        // 效果图占满屏幕宽度，无左右边距
                        phoneMockup(entry, fullscreen: false)
                    } else {
                        Text("先到字体库导入字体，再回来预览。")
                            .foregroundStyle(.secondary)
                            .padding(.top, 40)
                            .padding(.horizontal, 16)
                    }
                }
                .padding(.top, 8)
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
            .fullScreenCover(isPresented: $showFullscreen) {
                fullscreenPreview
            }
        }
    }

    /// 全屏预览：纯效果图填满屏幕，像一张真截图；点任意处或右上角关闭退出。
    @ViewBuilder
    private var fullscreenPreview: some View {
        ZStack(alignment: .topTrailing) {
            if let entry = store.selected {
                ScrollView {
                    phoneMockup(entry, fullscreen: true)
                }
                .ignoresSafeArea()
            }
            Button {
                showFullscreen = false
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 32))
                    .foregroundStyle(.white.opacity(0.9), .black.opacity(0.35))
            }
            .padding(.top, 8)
            .padding(.trailing, 16)
        }
        .background(Color.black)
        .statusBarHidden(true)
        .onTapGesture { showFullscreen = false }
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

    /// 折叠开关 + 全屏预览按钮行。
    private var controlsBar: some View {
        HStack {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    controlsExpanded.toggle()
                }
            } label: {
                HStack(spacing: 4) {
                    Text("调整").font(.subheadline.bold())
                    Image(systemName: controlsExpanded ? "chevron.up" : "chevron.down")
                        .font(.caption.bold())
                }
            }
            Spacer()
            Button {
                showFullscreen = true
            } label: {
                Label("全屏预览", systemImage: "arrow.up.left.and.arrow.down.right")
                    .font(.subheadline.bold())
            }
            .buttonStyle(.borderedProminent)
        }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField("预览文字", text: $text)
                .textFieldStyle(.roundedBorder)
            sliderRow(title: "字号", value: $size, range: 14...48, step: 1,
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

    // MARK: 整张手机截图效果图

    /// 一张完整的手机截图：占满屏幕宽度、高度至少一整屏，
    /// 全部用当前字体 + 字号/粗细/行距实时渲染。
    /// fullscreen 时无圆角无描边，宽高填满屏幕，内容可滚动。
    @ViewBuilder
    private func phoneMockup(_ entry: FontEntry, fullscreen: Bool) -> some View {
        let s = CGFloat(size)   // 正文字号基准，默认 22pt
        let screen = UIScreen.main.bounds.size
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
                .padding(.top, fullscreen ? 54 : 16)
                VStack(spacing: 6) {
                    Text("12月30日 星期三").font(font(s * 0.95))
                    Text("15:54").font(font(s * 4.2))
                    Text(text).font(font(s * 0.95)).lineLimit(1)
                }
                .padding(.top, 36)
                // 通知横幅（锁屏通知样式）
                HStack(alignment: .top, spacing: 12) {
                    RoundedRectangle(cornerRadius: 11)
                        .fill(Color.green)
                        .frame(width: 48, height: 48)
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
                .padding(.horizontal, 12)
                .padding(.top, 40)
                .padding(.bottom, 44)
            }
            .foregroundStyle(.white)
            .background(LinearGradient(colors: [.indigo, .purple],
                                       startPoint: .topLeading, endPoint: .bottomTrailing))

            // 微信聊天
            VStack(alignment: .leading, spacing: 14) {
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
            HStack(spacing: 28) {
                ForEach(["微信", "相册", "设置", "时钟"], id: \.self) { name in
                    VStack(spacing: 7) {
                        RoundedRectangle(cornerRadius: 17)
                            .fill(Color.accentColor.opacity(0.85))
                            .frame(width: 72, height: 72)
                        Text(name).font(font(max(14, s * 0.7)))
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 24)
            .background(Color(.secondarySystemBackground))

            Divider()

            // 文章段落
            VStack(alignment: .leading, spacing: 12) {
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
        .frame(width: screen.width)
        .frame(minHeight: screen.height, alignment: .top)
        .clipShape(RoundedRectangle(cornerRadius: fullscreen ? 0 : 12))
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
        .padding(.vertical, 12)
    }
}
