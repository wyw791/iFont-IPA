import SwiftUI
import CoreText
import UIKit

/// 滑杆两端的加减按钮：玻璃小圆钮，点按步进一次，
/// 长按约 0.45 秒后连续步进，松手停止；到达上下限时禁用变灰。
@MainActor
private struct StepButton: View {
    let systemName: String
    let enabled: Bool
    let action: () -> Void
    @State private var pressed = false
    @State private var repeatTask: Task<Void, Never>?

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: 11, weight: .bold))
            .frame(width: 24, height: 24)
            .background(.white.opacity(pressed ? 0.55 : 0.35), in: Circle())
            .overlay(Circle().stroke(.white.opacity(0.6), lineWidth: 0.6))
            .opacity(enabled ? 1 : 0.3)
            .contentShape(Circle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in
                        guard enabled, !pressed else { return }
                        pressed = true
                        action()
                        startRepeat()
                    }
                    .onEnded { _ in
                        pressed = false
                        repeatTask?.cancel()
                        repeatTask = nil
                    }
            )
            .onDisappear {
                repeatTask?.cancel()
                repeatTask = nil
            }
            .accessibilityLabel(systemName == "plus" ? "增加" : "减少")
    }

    private func startRepeat() {
        repeatTask?.cancel()
        repeatTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 450_000_000)
            while !Task.isCancelled {
                action()
                try? await Task.sleep(nanoseconds: 80_000_000)
            }
        }
    }
}

/// 液态玻璃悬浮调节面板（独立子视图）。
///
/// 拖动偏移/拖动状态只存在本视图内：拖动时每帧更新的只是
/// panelDragTranslation，不会使父视图 PreviewView 的 body 重建，
/// 因此六张大截图卡片不会跟着每帧重渲染。@AppStorage 只在松手
/// onEnded 时写一次，拖动中不落盘。位移只走 .offset，不触发布局；
/// 无 scale/阴影动画跟手。拖动用把手行上的直接 DragGesture，
/// 不用长按组合手势（在 ScrollView 内易冻住滚动与手势系统）。
private struct FloatingPanelView: View {
    @Binding var text: String
    @Binding var size: Double
    @Binding var embolden: Double
    @Binding var lineSpacing: Double
    @ObservedObject var provider: PreviewFontProvider
    let containerSize: CGSize
    /// 展开状态由父视图持有：页面滚动时父视图将其置 false 自动折叠成圆钮，
    /// 减少遮挡预览区。状态变化只触发一次重建，不随滚动逐帧变化。
    @Binding var controlsExpanded: Bool
    /// 悬浮面板位置（相对右下角停靠点的偏移，默认 0 即右下角），
    /// 持久化保存，仅松手时写。换新键名使旧版居中偏移不带入。
    @AppStorage("previewPanelOffsetX2") private var panelOffsetX: Double = 0
    @AppStorage("previewPanelOffsetY2") private var panelOffsetY: Double = 0
    @State private var panelDragTranslation: CGSize = .zero
    @State private var panelDragging = false
    @State private var haptic = UIImpactFeedbackGenerator(style: .medium)


    /// 展开为玻璃调节卡，折叠为小玻璃圆钮。
    /// 直接拖动只挂在顶部把手行（折叠时挂在圆钮）上，面板其余区域
    /// 不挂拖动手势，滑杆/输入框/折叠按钮完全自由，不被手势抢占。
    var body: some View {
        Group {
            if controlsExpanded {
                VStack(alignment: .leading, spacing: 6) {
                    panelHandle
                    controls
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .frame(width: containerSize.width * 0.68)
                .background(glassBackground(cornerRadius: 22))
            } else {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 22, weight: .semibold))
                    .frame(width: 58, height: 58)
                    .background(glassBackground(cornerRadius: 29))
                    .contentShape(Circle())
                    .highPriorityGesture(orbDragGesture)
            }
        }
        .shadow(color: .black.opacity(0.20), radius: 18, x: 0, y: 10)
        // 默认停靠右下角（距右/下边缘 14），不压截图中心
        .offset(x: -14 + CGFloat(panelOffsetX) + panelDragTranslation.width,
                y: -14 + CGFloat(panelOffsetY) + panelDragTranslation.height)
    }

    /// 液态玻璃质感：半透明渐变底色 + 高光描边，无实时模糊——
    /// 毛玻璃在六张大图上移动时每帧实时模糊重绘很贵，是拖动卡顿来源之一；
    /// systemBackground 底色自动适配深色模式。
    private func glassBackground(cornerRadius: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(LinearGradient(
                colors: [Color(.systemBackground).opacity(0.78),
                         Color(.systemBackground).opacity(0.62)],
                startPoint: .topLeading, endPoint: .bottomTrailing))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(LinearGradient(colors: [.white.opacity(0.20), .white.opacity(0.04)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(LinearGradient(colors: [.white.opacity(0.75), .white.opacity(0.25)],
                                           startPoint: .topLeading, endPoint: .bottomTrailing),
                            lineWidth: 1)
            )
    }

    /// 面板顶部把手行：左侧胶囊+标题区域是唯一可直接拖动的区域
    /// （触摸区高度 32、矩形 contentShape），右侧折叠按钮在手势区外、完全自由。
    private var panelHandle: some View {
        HStack(spacing: 8) {
            HStack(spacing: 8) {
                Capsule()
                    .fill(Color.primary.opacity(0.28))
                    .frame(width: 30, height: 4)
                Text("调整 · 按住拖动")
                    .font(.caption2.bold())
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, minHeight: 32)
            .contentShape(Rectangle())
            .highPriorityGesture(panelDragGesture)
            Button {
                withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                    controlsExpanded = false
                }
            } label: {
                Image(systemName: "chevron.down.circle.fill")
                    .font(.system(size: 17))
                    .foregroundStyle(.secondary)
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    /// 把手行直接拖动：按住把手即可拖，震动在拖动开始触发一次。
    /// 只挂把手行，不挂面板整体，滑杆/输入框触摸不受影响。
    /// highPriorityGesture 确保在 ScrollView 内拖把手时不被页面滚动抢走。
    private var panelDragGesture: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                if !panelDragging {
                    panelDragging = true
                    haptic.impactOccurred()
                }
                panelDragTranslation = value.translation
            }
            .onEnded { value in
                commitDrag(translation: value.translation)
            }
    }

    /// 折叠圆钮：直接拖动 + 点按展开，用位移阈值区分——
    /// 松手时总位移 < 6 视为点按展开，否则按拖动落位。
    private var orbDragGesture: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                panelDragTranslation = value.translation
                if !panelDragging,
                   hypot(value.translation.width, value.translation.height) >= 6 {
                    panelDragging = true
                    haptic.impactOccurred()
                }
            }
            .onEnded { value in
                if hypot(value.translation.width, value.translation.height) < 6 {
                    panelDragTranslation = .zero
                    panelDragging = false
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                        controlsExpanded = true
                    }
                } else {
                    commitDrag(translation: value.translation)
                }
            }
    }

    /// 松手落位：钳制在屏幕范围内，@AppStorage 只在此处写一次。
    private func commitDrag(translation: CGSize) {
        // 右下角锚点：向右最多回到停靠位（0），向左不越过左边缘
        let panelWidth = controlsExpanded ? containerSize.width * 0.68 : 58
        let maxLeft = max(0, containerSize.width - panelWidth - 28)
        panelOffsetX = min(max(panelOffsetX + Double(translation.width), -Double(maxLeft)), 0)
        panelOffsetY = min(max(panelOffsetY + Double(translation.height),
                               -Double(max(0, containerSize.height - 240))), 10)
        panelDragTranslation = .zero
        panelDragging = false
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 5) {
            TextField("预览文字", text: $text)
                .textFieldStyle(.plain)
                .font(.caption)
                .lineLimit(1)
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(.white.opacity(0.35),
                            in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(.white.opacity(0.5), lineWidth: 0.6)
                )
            sliderRow(title: "字号", value: $size, range: 14...48, step: 1,
                      buttonStep: 1, display: "\(Int(size))")
            sliderRow(title: "粗细", value: $embolden,
                      range: 0...max(0.5, provider.emboldenCap), step: 0.5,
                      buttonStep: 0.5, interactive: provider.weightAdjustable,
                      display: String(format: "+%.1f‰", embolden))
                .disabled(!provider.weightAdjustable)
                .opacity(provider.weightAdjustable ? 1 : 0.4)
            if provider.outlineType == "CFF" && !provider.isVariable {
                Text("CFF 轮廓字体不支持真实加粗，粗细不可调（不做描边模拟）。")
                    .font(.caption2).foregroundStyle(.orange)
            } else if provider.isVariable {
                Text("可变字体：粗细走 wght 轴实例化，实时预览。")
                    .font(.caption2).foregroundStyle(.secondary)
            } else if provider.weightAdjustable {
                Text("粗细为真实轮廓外扩，所见即所得；上限按字重/UPM 动态限制，防孔洞糊死。")
                    .font(.caption2).foregroundStyle(.secondary)
            }
            // 行距单位为 pt，±1pt 约等于行高比 ±0.05
            sliderRow(title: "行距", value: $lineSpacing, range: 0...30, step: 1,
                      buttonStep: 1, display: "\(Int(lineSpacing))")
        }
    }

    private func sliderRow(title: String, value: Binding<Double>,
                           range: ClosedRange<Double>, step: Double,
                           buttonStep: Double, interactive: Bool = true,
                           display: String) -> some View {
        HStack(spacing: 5) {
            Text(title).font(.caption)
            StepButton(systemName: "minus",
                       enabled: interactive && value.wrappedValue > range.lowerBound + 0.0001) {
                adjust(value, by: -buttonStep, range: range, step: step)
            }
            Slider(value: value, in: range, step: step)
                .controlSize(.small)
            StepButton(systemName: "plus",
                       enabled: interactive && value.wrappedValue < range.upperBound - 0.0001) {
                adjust(value, by: buttonStep, range: range, step: step)
            }
            Text(display).font(.caption.monospacedDigit())
                .frame(width: 40, alignment: .trailing)
        }
        .frame(height: 24)
    }

    /// 加减按钮步进：对齐到滑杆步长网格并钳制在范围内。
    private func adjust(_ value: Binding<Double>, by delta: Double,
                        range: ClosedRange<Double>, step: Double) {
        let snapped = ((value.wrappedValue + delta) / step).rounded() * step
        value.wrappedValue = min(max(snapped, range.lowerBound), range.upperBound)
    }

}

struct PreviewView: View {
    @EnvironmentObject var store: FontStore
    @StateObject private var provider = PreviewFontProvider()
    @State private var text = "我爱的小字体预览 Abc123"
    @State private var size: Double = 21
    @State private var embolden: Double = 0      // ‰，真实轮廓加粗
    @State private var lineSpacing: Double = 6   // pt，多行行距
    @State private var panelExpanded = true      // 滚动截图时自动折叠，减少遮挡

    /// 所有截图展示的字符集合，保证加粗子集全覆盖。
    private var allPreviewText: String {
        text + "12月30日星期三15:5418:12这个字体装上效果怎么样春江潮水连海平海上明月共潮生"
            + "滟滟随波千万里何处春江无月明江流宛转绕芳甸月照花林皆似霰空里流霜不觉飞汀上白沙看不见"
            + "设置飞行模式无线局域网蓝牙蜂窝网络通知声音与触感专注模式屏幕使用时间通用控制中心显示与亮度主屏幕辅助功能壁纸与搜索面容密码打开关闭已连接"
            + "微信小明发送消息语音按住说话相册相机时钟天气地图照片备忘录音乐钱包健康文件图书播客新闻股票提醒事项日历信息邮件浏览器应用商店"
            + "现在分钟前小时前昨天新消息会议提醒下午三点开会记得带上资料快递已到达驿站请及时取件"
            + "春江花月夜张若虚作者阅读全文夜色温柔月光洒在江面上远处传来悠扬的笛声让人心旷神怡"
            + "The quick brown fox jumps over the lazy dog 0123456789 VPN Siri ID 5G HomeWiFi"
    }

    var body: some View {
        NavigationStack {
            GeometryReader { geo in
                ZStack(alignment: .bottomTrailing) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 28) {
                            if let entry = store.selected {
                                header(entry)
                                    .padding(.horizontal, 16)

                                screenshotSection("锁屏截图") { lockScreenShot }
                                screenshotSection("微信聊天截图") { weChatShot }
                                screenshotSection("设置截图") { settingsShot }
                                screenshotSection("桌面截图") { homeScreenShot }
                                screenshotSection("通知截图") { notificationShot }
                                screenshotSection("文章截图") { articleShot }
                            } else {
                                Text("先到字体库导入字体，再回来预览。")
                                    .foregroundStyle(.secondary)
                                    .padding(.top, 40)
                                    .padding(.horizontal, 16)
                            }
                        }
                        .padding(.top, 8)
                        // 底部留白，避免最后一张截图被悬浮面板挡住看不全
                        .padding(.bottom, 150)
                    }
                    // 滚动截图时自动折叠面板成小圆钮，减少遮挡预览区；
                    // simultaneous 与页面滚动共存，手势只挂 ScrollView，
                    // 面板把手是其同级覆盖层上的 highPriority 手势，不冲突。
                    .simultaneousGesture(
                        DragGesture(minimumDistance: 20)
                            .onChanged { _ in
                                if panelExpanded {
                                    withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                                        panelExpanded = false
                                    }
                                }
                            }
                    )
                    // 液态玻璃悬浮调节面板：浮在截图上方，不挤压预览布局
                    if store.selected != nil {
                        FloatingPanelView(text: $text, size: $size,
                                          embolden: $embolden,
                                          lineSpacing: $lineSpacing,
                                          provider: provider,
                                          containerSize: geo.size,
                                          controlsExpanded: $panelExpanded)
                    }
                }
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
                .font(.caption2).foregroundStyle(.secondary)
            if !entry.postScriptName.isEmpty {
                Text("PostScript: \(entry.postScriptName)")
                    .font(.caption2).foregroundStyle(.secondary)
            }
        }
    }

    /// 当前预览字体缩放到指定字号；尚未就绪时回退系统字体。
    private func font(_ pt: CGFloat) -> Font {
        guard let ct = provider.ctFont else { return .system(size: pt) }
        return Font(PreviewFontProvider.scaled(ct, size: pt))
    }

    // MARK: 截图卡片容器

    /// 标题 + 一张接近整屏的独立截图卡片，卡片之间由外层 spacing 留间隙。
    private func screenshotSection<Content: View>(_ title: String,
                                                  @ViewBuilder content: () -> Content) -> some View {
        let screen = UIScreen.main.bounds.size
        return VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.headline)
                .padding(.horizontal, 16)
            content()
                .frame(width: screen.width - 32, height: screen.height * 0.82)
                .clipShape(RoundedRectangle(cornerRadius: 24))
                .overlay(
                    RoundedRectangle(cornerRadius: 24)
                        .stroke(Color.primary.opacity(0.12), lineWidth: 1)
                )
                .shadow(color: .black.opacity(0.18), radius: 14, x: 0, y: 6)
                .padding(.horizontal, 16)
        }
    }

    /// 仿真状态栏。
    private func statusBar(dark: Bool, s: CGFloat) -> some View {
        HStack {
            Text("18:12").font(font(s * 0.78)).bold()
            Spacer()
            HStack(spacing: 6) {
                Image(systemName: "antenna.radiowaves.left.and.right")
                Text("5G").font(font(s * 0.72))
                Image(systemName: "wifi")
                Image(systemName: "battery.75")
            }
            .font(.system(size: s * 0.66))
        }
        .foregroundStyle(dark ? Color.black : Color.white)
        .padding(.horizontal, 24)
        .padding(.top, 14)
    }

    // MARK: 锁屏截图

    private var lockScreenShot: some View {
        let s = CGFloat(size)
        return VStack(spacing: 0) {
            statusBar(dark: false, s: s)
            VStack(spacing: 4) {
                Text("12月30日 星期三").font(font(s * 0.95))
                Text("18:12").font(font(s * 4.4))
            }
            .padding(.top, 44)
            notificationCard(app: "微信", color: .green, symbol: "message.fill",
                             time: "现在", body: text, s: s)
                .padding(.horizontal, 12)
                .padding(.top, 36)
            Spacer()
            HStack {
                lockButton("flashlight.on.fill")
                Spacer()
                lockButton("camera.fill")
            }
            .padding(.horizontal, 44)
            Capsule()
                .fill(.white.opacity(0.9))
                .frame(width: 140, height: 5)
                .padding(.top, 26)
                .padding(.bottom, 10)
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(LinearGradient(colors: [.indigo, .purple, .pink.opacity(0.85)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing))
    }

    private func lockButton(_ symbol: String) -> some View {
        Circle()
            .fill(.black.opacity(0.35))
            .frame(width: 52, height: 52)
            .overlay(Image(systemName: symbol).font(.system(size: 20)))
    }

    private func notificationCard(app: String, color: Color, symbol: String,
                                  time: String, body: String, s: CGFloat) -> some View {
        HStack(alignment: .top, spacing: 12) {
            RoundedRectangle(cornerRadius: 10)
                .fill(color)
                .frame(width: 44, height: 44)
                .overlay(Image(systemName: symbol)
                    .font(.system(size: 20)).foregroundStyle(.white))
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(app).font(font(s * 0.88)).bold()
                    Spacer()
                    Text(time).font(font(s * 0.72)).opacity(0.75)
                }
                Text(body).font(font(s * 0.92)).lineLimit(2)
                    .lineSpacing(CGFloat(lineSpacing))
            }
        }
        .padding(13)
        .foregroundStyle(.white)
        .background(.white.opacity(0.28), in: RoundedRectangle(cornerRadius: 22))
    }

    // MARK: 微信聊天截图

    private var weChatShot: some View {
        let s = CGFloat(size)
        return VStack(spacing: 0) {
            statusBar(dark: true, s: s)
                .background(Color(red: 0.93, green: 0.93, blue: 0.93))
            // 导航栏
            HStack {
                Image(systemName: "chevron.left").font(.system(size: 18, weight: .semibold))
                Spacer()
                Text("小明").font(font(s * 0.95)).bold()
                Spacer()
                Image(systemName: "ellipsis").font(.system(size: 18, weight: .semibold))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(Color(red: 0.93, green: 0.93, blue: 0.93))
            Divider()
            // 聊天区
            VStack(spacing: 16) {
                Text("18:12").font(font(s * 0.7)).foregroundStyle(.secondary)
                chatRow(text, mine: false, s: s)
                chatRow("这个字体装上效果怎么样？", mine: true, s: s)
                chatRow("春江潮水连海平，海上明月共潮生", mine: false, s: s)
                chatRow("好看，粗细刚刚好", mine: true, s: s)
                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.top, 16)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(red: 0.93, green: 0.93, blue: 0.93))
            // 输入栏
            HStack(spacing: 12) {
                Image(systemName: "mic.circle").font(.system(size: 30))
                RoundedRectangle(cornerRadius: 6)
                    .fill(.white)
                    .frame(height: 40)
                    .overlay(
                        Text("发送消息").font(font(s * 0.85))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.leading, 10)
                    )
                Image(systemName: "face.smiling").font(.system(size: 28))
                Image(systemName: "plus.circle").font(.system(size: 28))
            }
            .foregroundStyle(.primary.opacity(0.75))
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(Color(red: 0.97, green: 0.97, blue: 0.97))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func chatRow(_ t: String, mine: Bool, s: CGFloat) -> some View {
        HStack(alignment: .top, spacing: 8) {
            if mine { Spacer(minLength: 48) }
            if !mine { avatar(color: .orange, symbol: "person.fill") }
            Text(t)
                .font(font(s * 0.95))
                .lineSpacing(CGFloat(lineSpacing))
                .padding(.horizontal, 13).padding(.vertical, 10)
                .background(mine ? Color(red: 0.58, green: 0.9, blue: 0.42) : Color.white,
                            in: RoundedRectangle(cornerRadius: 8))
            if mine { avatar(color: .blue, symbol: "person.fill") }
            if !mine { Spacer(minLength: 48) }
        }
    }

    private func avatar(color: Color, symbol: String) -> some View {
        RoundedRectangle(cornerRadius: 6)
            .fill(color)
            .frame(width: 42, height: 42)
            .overlay(Image(systemName: symbol)
                .font(.system(size: 20)).foregroundStyle(.white))
    }

    // MARK: 设置截图

    private var settingsShot: some View {
        let s = CGFloat(size)
        return VStack(spacing: 0) {
            statusBar(dark: true, s: s)
            Text("设置").font(font(s * 1.05)).bold()
                .padding(.vertical, 12)
            VStack(spacing: 20) {
                settingsGroup([
                    ("airplane", .orange, "飞行模式", ""),
                    ("wifi", .blue, "无线局域网", "HomeWiFi"),
                    ("dot.radiowaves.left.and.right", .blue, "蓝牙", "打开"),
                    ("antenna.radiowaves.left.and.right", .green, "蜂窝网络", ""),
                    ("lock.shield.fill", .blue, "VPN", "已连接"),
                ], s: s)
                settingsGroup([
                    ("bell.fill", .red, "通知", ""),
                    ("speaker.wave.2.fill", .pink, "声音与触感", ""),
                    ("moon.fill", .indigo, "专注模式", ""),
                    ("hourglass", .indigo, "屏幕使用时间", ""),
                ], s: s)
                settingsGroup([
                    ("gearshape.fill", .gray, "通用", ""),
                    ("switch.2", .gray, "控制中心", ""),
                    ("textformat.size", .blue, "显示与亮度", ""),
                    ("square.grid.2x2.fill", .blue, "主屏幕", ""),
                    ("photo.fill", .cyan, "壁纸", ""),
                ], s: s)
            }
            .padding(.horizontal, 16)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemGroupedBackground))
    }

    private func settingsGroup(_ rows: [(String, Color, String, String)], s: CGFloat) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                HStack(spacing: 12) {
                    RoundedRectangle(cornerRadius: 7)
                        .fill(row.1)
                        .frame(width: 32, height: 32)
                        .overlay(Image(systemName: row.0)
                            .font(.system(size: 16)).foregroundStyle(.white))
                    Text(row.2).font(font(s * 0.85)).lineLimit(1)
                    Spacer()
                    if row.2 == "飞行模式" {
                        Capsule()
                            .fill(Color(.systemGray4))
                            .frame(width: 52, height: 32)
                            .overlay(
                                Circle().fill(.white)
                                    .frame(width: 28, height: 28)
                                    .offset(x: -10)
                                    .shadow(color: .black.opacity(0.15), radius: 2)
                            )
                    } else {
                        if !row.3.isEmpty {
                            Text(row.3).font(font(s * 0.8)).foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Image(systemName: "chevron.right")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.tertiary)
                    }
                }
                .padding(.horizontal, 14)
                .frame(height: 50)
                if index < rows.count - 1 {
                    Divider().padding(.leading, 58)
                }
            }
        }
        .background(Color(.secondarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 12))
    }

    // MARK: 桌面截图

    private var homeScreenShot: some View {
        let s = CGFloat(size)
        let apps: [(String, Color, String)] = [
            ("message.fill", .green, "微信"), ("photo.fill", .white, "相册"),
            ("camera.fill", .gray, "相机"), ("clock.fill", .black, "时钟"),
            ("cloud.sun.fill", .blue, "天气"), ("map.fill", .green, "地图"),
            ("note.text", .yellow, "备忘录"), ("music.note", .red, "音乐"),
            ("wallet.pass.fill", .black, "钱包"), ("heart.fill", .red, "健康"),
            ("folder.fill", .blue, "文件"), ("book.fill", .orange, "图书"),
            ("calendar", .white, "日历"), ("envelope.fill", .blue, "邮件"),
            ("safari.fill", .white, "浏览器"), ("gearshape.fill", .gray, "设置"),
            ("bell.fill", .red, "提醒事项"), ("chart.line.uptrend.xyaxis", .black, "股票"),
            ("newspaper.fill", .red, "新闻"), ("bag.fill", .blue, "应用商店"),
        ]
        return VStack(spacing: 0) {
            statusBar(dark: false, s: s)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 18), count: 4),
                      spacing: 22) {
                ForEach(Array(apps.enumerated()), id: \.offset) { _, app in
                    VStack(spacing: 5) {
                        RoundedRectangle(cornerRadius: 15)
                            .fill(app.1)
                            .frame(width: 62, height: 62)
                            .overlay(Image(systemName: app.0)
                                .font(.system(size: 28))
                                .foregroundStyle(app.1 == .white || app.1 == .yellow
                                                 ? Color.blue : Color.white))
                        Text(app.2).font(font(max(13, s * 0.62)))
                            .foregroundStyle(.white)
                            .shadow(color: .black.opacity(0.45), radius: 3, y: 1)
                    }
                }
            }
            .padding(.horizontal, 24)
            .padding(.top, 26)
            Spacer()
            HStack(spacing: 8) {
                Circle().fill(.white).frame(width: 8, height: 8)
                Circle().fill(.white.opacity(0.5)).frame(width: 8, height: 8)
            }
            .padding(.bottom, 14)
            // Dock
            HStack(spacing: 26) {
                ForEach(Array(apps.prefix(4).enumerated()), id: \.offset) { _, app in
                    RoundedRectangle(cornerRadius: 15)
                        .fill(app.1)
                        .frame(width: 62, height: 62)
                        .overlay(Image(systemName: app.0)
                            .font(.system(size: 28))
                            .foregroundStyle(app.1 == .white ? Color.blue : Color.white))
                }
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 14)
            .background(.white.opacity(0.3), in: RoundedRectangle(cornerRadius: 28))
            .padding(.horizontal, 14)
            .padding(.bottom, 16)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(LinearGradient(colors: [.teal, .blue, .indigo],
                                   startPoint: .topLeading, endPoint: .bottomTrailing))
    }

    // MARK: 通知截图

    private var notificationShot: some View {
        let s = CGFloat(size)
        return VStack(spacing: 0) {
            statusBar(dark: false, s: s)
            VStack(spacing: 2) {
                Text("12月30日 星期三").font(font(s * 0.9))
                Text("18:12").font(font(s * 3.4))
            }
            .padding(.top, 30)
            VStack(spacing: 12) {
                notificationCard(app: "微信", color: .green, symbol: "message.fill",
                                 time: "现在", body: text, s: s)
                notificationCard(app: "信息", color: .green, symbol: "bubble.left.fill",
                                 time: "5分钟前", body: "会议提醒：下午三点开会，记得带上资料", s: s)
                notificationCard(app: "日历", color: .red, symbol: "calendar",
                                 time: "1小时前", body: "春江花月夜读书会", s: s)
                notificationCard(app: "提醒事项", color: .orange, symbol: "list.bullet",
                                 time: "昨天", body: "快递已到达驿站，请及时取件", s: s)
            }
            .padding(.horizontal, 12)
            .padding(.top, 30)
            Spacer()
            HStack {
                lockButton("flashlight.on.fill")
                Spacer()
                lockButton("camera.fill")
            }
            .padding(.horizontal, 44)
            Capsule()
                .fill(.white.opacity(0.9))
                .frame(width: 140, height: 5)
                .padding(.top, 24)
                .padding(.bottom, 10)
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(LinearGradient(colors: [.black.opacity(0.85), .indigo.opacity(0.9)],
                                   startPoint: .top, endPoint: .bottom))
    }

    // MARK: 文章截图

    private var articleShot: some View {
        let s = CGFloat(size)
        return VStack(spacing: 0) {
            statusBar(dark: true, s: s)
            VStack(alignment: .leading, spacing: 16) {
                Text(text).font(font(s * 1.35)).bold()
                    .lineSpacing(CGFloat(lineSpacing))
                HStack(spacing: 10) {
                    Circle().fill(Color.orange).frame(width: 36, height: 36)
                        .overlay(Text("张").font(font(s * 0.8)).foregroundStyle(.white))
                    VStack(alignment: .leading, spacing: 1) {
                        Text("张若虚").font(font(s * 0.85)).bold()
                        Text("12月30日 · 阅读全文").font(font(s * 0.72))
                            .foregroundStyle(.secondary)
                    }
                }
                Text("春江潮水连海平，海上明月共潮生。滟滟随波千万里，何处春江无月明。")
                    .font(font(s))
                    .lineSpacing(CGFloat(lineSpacing))
                Text("江流宛转绕芳甸，月照花林皆似霰。空里流霜不觉飞，汀上白沙看不见。")
                    .font(font(s))
                    .lineSpacing(CGFloat(lineSpacing))
                Text("夜色温柔，月光洒在江面上，远处传来悠扬的笛声，让人心旷神怡。")
                    .font(font(s))
                    .lineSpacing(CGFloat(lineSpacing))
                Text("The quick brown fox jumps over the lazy dog 0123456789")
                    .font(font(s * 0.92))
                    .foregroundStyle(.secondary)
                    .lineSpacing(CGFloat(lineSpacing))
                Spacer()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 22)
            .padding(.top, 24)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemBackground))
    }
}
