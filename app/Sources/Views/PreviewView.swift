import SwiftUI
import CoreText
import UIKit

/// 滑杆两端的加减按钮：玻璃小圆钮，点按步进一次，
/// 长按约 0.45 秒后连续步进，松手停止；到达上下限时禁用变灰。
@MainActor
private struct StepButton: View {
    let theme: AppTheme
    let systemName: String
    let enabled: Bool
    let action: () -> Void
    @State private var pressed = false
    @State private var repeatTask: Task<Void, Never>?

    var body: some View {
        Button {
            guard enabled else { return }
            action()
        } label: {
            Image(systemName: systemName)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(theme.accent)
                .frame(width: 24, height: 24)
                .background(theme.surface2.opacity(pressed ? 0.95 : 0.65), in: Circle())
                .overlay(Circle().stroke(theme.accent.opacity(0.55), lineWidth: 0.6))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .opacity(enabled ? 1 : 0.3)
        .disabled(!enabled)
        // 长按连续步进：按住约 0.45 秒后连发，松手停止
        .onLongPressGesture(minimumDuration: 0.45, pressing: { isPressing in
            pressed = isPressing
            if isPressing {
                guard enabled else { return }
                startRepeat()
            } else {
                repeatTask?.cancel()
                repeatTask = nil
            }
        }, perform: {})
        .onDisappear {
            repeatTask?.cancel()
            repeatTask = nil
        }
        .accessibilityLabel(systemName == "plus" ? "增加" : "减少")
    }

    private func startRepeat() {
        repeatTask?.cancel()
        repeatTask = Task { @MainActor in
            // pressing 回调在按下瞬间触发，先等满长按时长再连发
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
/// 彻底取消拖动：悬浮拖动手势在真机上会冻住页面，故不再有任何
/// 把手/圆钮拖动手势、位置偏移与位置持久化。默认只在右下角显示
/// 一个 52pt 小玻璃圆钮，几乎不遮挡预览；点圆钮展开调节面板
/// （锚定右下角），点右上角折叠按钮或滚动截图自动折叠回圆钮。
private struct FloatingPanelView: View {
    let theme: AppTheme
    @Binding var text: String
    @Binding var size: Double
    @Binding var embolden: Double
    @Binding var lineSpacing: Double
    @ObservedObject var provider: PreviewEngine
    let containerSize: CGSize
    /// 展开状态由父视图持有：页面滚动时父视图将其置 false 自动折叠成圆钮，
    /// 减少遮挡预览区。状态变化只触发一次重建，不随滚动逐帧变化。
    @Binding var controlsExpanded: Bool

    var body: some View {
        Group {
            if controlsExpanded {
                VStack(alignment: .leading, spacing: 5) {
                    panelHeader
                    controls
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .frame(width: containerSize.width * 0.64)
                .background(glassBackground(cornerRadius: 22))
                .transition(.scale(scale: 0.6, anchor: .bottomTrailing)
                    .combined(with: .opacity))
            } else {
                Button {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                        controlsExpanded = true
                    }
                } label: {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(theme.accent)
                        .frame(width: 52, height: 52)
                        .background(glassBackground(cornerRadius: 26))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .transition(.scale(scale: 0.6, anchor: .bottomTrailing)
                    .combined(with: .opacity))
                .accessibilityLabel("展开调整")
            }
        }
        .shadow(color: .black.opacity(0.20), radius: 18, x: 0, y: 10)
        // 固定锚定右下角，无拖动、无偏移。底部让出 TabBar 高度 + 14 间距：
        // 页面内容会延伸到自定义 TabBar 下方，只留 14 会让圆钮/展开面板
        // 被 TabBar 遮住一半（真机反馈），故整体上移确保完全可见可点。
        .padding(.trailing, 14)
        .padding(.bottom, AppLayout.tabBarHeight + 14)
    }

    /// 液态玻璃质感：主题半透明渐变底色 + 高光描边，无实时模糊，6 主题贯穿。
    private func glassBackground(cornerRadius: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(LinearGradient(
                colors: [theme.surface.opacity(0.88),
                         theme.surface.opacity(0.72)],
                startPoint: .topLeading, endPoint: .bottomTrailing))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(LinearGradient(colors: [theme.accent.opacity(0.14), theme.accent2.opacity(0.05)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(LinearGradient(colors: [theme.accent.opacity(0.65), theme.line.opacity(0.6)],
                                           startPoint: .topLeading, endPoint: .bottomTrailing),
                            lineWidth: 1)
            )
    }

    /// 面板顶部行：标题 + 右上角折叠按钮（无拖动把手）。
    private var panelHeader: some View {
        HStack(spacing: 8) {
            Text("调整")
                .font(.caption2.bold())
                .foregroundStyle(theme.muted)
            Spacer(minLength: 0)
            Button {
                withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                    controlsExpanded = false
                }
            } label: {
                Image(systemName: "chevron.down.circle.fill")
                    .font(.system(size: 17))
                    .foregroundStyle(theme.muted)
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("折叠调整")
        }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 5) {
            TextField("预览文字", text: $text)
                .textFieldStyle(.plain)
                .font(.caption)
                .lineLimit(1)
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(theme.surface2.opacity(0.65),
                            in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(theme.line, lineWidth: 0.6)
                )
            sliderRow(title: "字号", value: $size, range: 6...48, step: 1,
                      buttonStep: 1, display: "\(Int(size))")
            // CFF 与 glyf 同一 ‰ 滑杆：CFF 轮廓转 glyf 后真实外扩/内缩
            sliderRow(title: "粗细", value: $embolden,
                      range: -provider.thinCap...max(0.5, provider.emboldenCap), step: 0.5,
                      buttonStep: 0.5, interactive: provider.weightAdjustable,
                      display: String(format: "%+.1f‰", embolden))
                .disabled(!provider.weightAdjustable)
                .opacity(provider.weightAdjustable ? 1 : 0.4)
            if provider.outlineType == "CFF" && !provider.isVariable
                && provider.weightAdjustable {
                Text("CFF 轮廓已转 glyf 真实调整粗细，所见即所得（非元数据/描边模拟）。")
                    .font(.caption2).foregroundStyle(theme.muted)
            } else if provider.isVariable {
                Text("可变字体：粗细走 wght 轴实例化，实时预览。")
                    .font(.caption2).foregroundStyle(theme.muted)
            } else if provider.weightAdjustable && embolden > provider.emboldenSafeCap {
                Text("加粗较强，部分字形孔洞可能糊死。")
                    .font(.caption2).foregroundStyle(theme.accent)
            } else if provider.weightAdjustable {
                Text("粗细为真实轮廓外扩/内缩（负值变细），所见即所得；范围按字重/UPM 动态限制。")
                    .font(.caption2).foregroundStyle(theme.muted)
            }
            // 行距单位为 pt，±1pt 约等于行高比 ±0.05；负值收紧行高
            sliderRow(title: "行距", value: $lineSpacing, range: -20...40, step: 1,
                      buttonStep: 1, display: "\(Int(lineSpacing))")
        }
    }

    private func sliderRow(title: String, value: Binding<Double>,
                           range: ClosedRange<Double>, step: Double?,
                           buttonStep: Double, interactive: Bool = true,
                           display: String,
                           minusEnabled: Bool? = nil,
                           plusEnabled: Bool? = nil,
                           stepAction: ((Int) -> Void)? = nil,
                           onEditingEnded: (() -> Void)? = nil) -> some View {
        HStack(spacing: 5) {
            Text(title).font(.caption).foregroundStyle(theme.text)
            StepButton(theme: theme, systemName: "minus",
                       enabled: minusEnabled
                           ?? (interactive && value.wrappedValue > range.lowerBound + 0.0001)) {
                if let stepAction = stepAction { stepAction(-1) }
                else { adjust(value, by: -buttonStep, range: range, step: step ?? buttonStep) }
            }
            CompactSlider(theme: theme, value: value, range: range, step: step,
                          onEditingEnded: onEditingEnded)
            StepButton(theme: theme, systemName: "plus",
                       enabled: plusEnabled
                           ?? (interactive && value.wrappedValue < range.upperBound - 0.0001)) {
                if let stepAction = stepAction { stepAction(1) }
                else { adjust(value, by: buttonStep, range: range, step: step ?? buttonStep) }
            }
            Text(display).font(.caption.monospacedDigit()).foregroundStyle(theme.text)
                .lineLimit(1).fixedSize(horizontal: true, vertical: false)
                .frame(minWidth: 44, alignment: .trailing)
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

/// 预览页（合并 FontLens）：六张带标题大截图 + 右下角圆钮展开调节面板，
/// 用统一字体库当前选中字体，粗细真实轮廓加粗（iFont PreviewEngine）。
struct PreviewView: View {
    let theme: AppTheme
    @Binding var selectedTab: Int
    @EnvironmentObject var appState: AppState
    // 参数与引擎常驻 AppState：只渲染当前页时切 Tab 不丢、不重解析。
    private var provider: PreviewEngine { appState.previewEngine }
    @State private var panelExpanded = false     // 默认只显示右下角小圆钮，几乎不遮挡预览

    /// 所有截图展示的字符集合，保证加粗子集全覆盖。
    private var allPreviewText: String {
        appState.previewText + "12月30日星期三15:5418:12这个字体装上效果怎么样春江潮水连海平海上明月共潮生"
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
                            if let entry = appState.selectedEntry {
                                header(entry)
                                    .padding(.horizontal, 16)

                                screenshotSection("锁屏截图") { lockScreenShot }
                                screenshotSection("微信聊天截图") { weChatShot }
                                screenshotSection("设置截图") { settingsShot }
                                screenshotSection("桌面截图") { homeScreenShot }
                                screenshotSection("通知截图") { notificationShot }
                                screenshotSection("文章截图") { articleShot }
                            } else {
                                emptyState
                                    .padding(.horizontal, 16)
                            }
                        }
                        .padding(.top, 8)
                        // 底部留白，避免最后一张截图被悬浮面板/TabBar 挡住看不全
                        .padding(.bottom, 90 + AppLayout.tabBarHeight)
                    }
                    // 滚动截图时自动折叠面板成小圆钮，减少遮挡预览区；
                    // simultaneous 与页面滚动共存，手势只挂 ScrollView，
                    // 面板是同级覆盖层上的普通按钮，不冲突；仅展开时触发一次折叠。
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
                    if appState.selectedEntry != nil {
                        FloatingPanelView(theme: theme, text: $appState.previewText,
                                          size: $appState.previewSize,
                                          embolden: $appState.previewEmbolden,
                                          lineSpacing: $appState.previewLineSpacing,
                                          provider: provider,
                                          containerSize: geo.size,
                                          controlsExpanded: $panelExpanded)
                    }
                }
            }
            .background(theme.bg)
            .navigationTitle("预览")
            .onAppear { appState.ensureParsed(); syncProvider() }
            .onChange(of: appState.selectedID) { _ in
                appState.previewEmbolden = 0
                syncProvider()
            }
            .onChange(of: appState.parsedVersion) { _ in syncProvider() }
            .onChange(of: appState.previewEmbolden) { _ in requestUpdate() }
            .onChange(of: appState.previewText) { _ in requestUpdate() }
            .onChange(of: provider.emboldenCap) { cap in
                if appState.previewEmbolden > cap { appState.previewEmbolden = cap }
                requestUpdate()
            }
            .onChange(of: provider.thinCap) { cap in
                if appState.previewEmbolden < -cap { appState.previewEmbolden = -cap }
                requestUpdate()
            }
        }
    }

    private func syncProvider() { requestUpdate() }

    private func requestUpdate() {
        provider.update(parsed: appState.parsed,
                        entryID: appState.selectedID,
                        faceIndex: appState.selectedFaceIndex,
                        emboldenPermille: appState.previewEmbolden, text: allPreviewText)
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "textformat.size")
                .font(.system(size: 44))
                .foregroundStyle(theme.accent)
            Text("还没有字体")
                .font(.headline).foregroundStyle(theme.text)
            Text("到字体库导入字体文件、zip 字体包或整个文件夹，\n再回来预览六种场景效果。")
                .font(.subheadline).foregroundStyle(theme.muted)
                .multilineTextAlignment(.center)
            Button {
                selectedTab = 1
            } label: {
                Label("去字体库导入", systemImage: "books.vertical")
                    .font(.subheadline.bold())
                    .foregroundStyle(theme.onAccent)
                    .padding(.horizontal, 18).padding(.vertical, 10)
                    .background(theme.accent, in: Capsule())
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 36)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 24))
        .overlay(RoundedRectangle(cornerRadius: 24).stroke(theme.line))
    }

    private func header(_ entry: FontEntry) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(entry.displayName).font(.title3.bold()).foregroundStyle(theme.text)
            Text(headerDetail(entry))
                .font(.caption2).foregroundStyle(theme.muted)
            if let ps = entry.postScriptName, !ps.isEmpty {
                Text("PostScript: \(ps)")
                    .font(.caption2).foregroundStyle(theme.muted)
            }
        }
    }

    /// 页眉详情：显示实际预览面的子家族/字重。
    private func headerDetail(_ entry: FontEntry) -> String {
        if let parsed = appState.parsed,
           appState.selectedFaceIndex >= 0,
           appState.selectedFaceIndex < parsed.faces.count {
            let face = parsed.faces[appState.selectedFaceIndex]
            return "\(face.family) · \(face.subfamily) · 字重 \(face.weightClass) · \(face.numGlyphs) 字形 · UPM \(face.unitsPerEm)"
        }
        return "\(entry.family) · \(entry.subfamily) · 字重 \(entry.weightClass) · \(entry.numGlyphs) 字形 · UPM \(entry.unitsPerEm)"
    }

    /// 当前预览字体缩放到指定字号；尚未就绪时回退系统字体。
    private func font(_ pt: CGFloat) -> Font {
        guard let ct = provider.ctFont else { return .system(size: pt) }
        return Font(PreviewEngine.scaled(ct, size: pt))
    }

    // MARK: 截图卡片容器

    /// 标题 + 一张接近整屏的独立截图卡片，卡片之间由外层 spacing 留间隙。
    private func screenshotSection<Content: View>(_ title: String,
                                                  @ViewBuilder content: () -> Content) -> some View {
        let screen = UIScreen.main.bounds.size
        return VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.headline)
                .foregroundStyle(theme.text)
                .padding(.horizontal, 16)
            content()
                .frame(width: screen.width - 32, height: screen.height * 0.82)
                .clipShape(RoundedRectangle(cornerRadius: 24))
                .overlay(
                    RoundedRectangle(cornerRadius: 24)
                        .stroke(theme.line, lineWidth: 1)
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
        let s = CGFloat(appState.previewSize)
        return VStack(spacing: 0) {
            statusBar(dark: false, s: s)
            VStack(spacing: 4) {
                Text("12月30日 星期三").font(font(s * 0.95))
                Text("18:12").font(font(s * 4.4))
            }
            .padding(.top, 44)
            notificationCard(app: "微信", color: .green, symbol: "message.fill",
                             time: "现在", body: appState.previewText, s: s)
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
                    .lineSpacing(CGFloat(appState.previewLineSpacing))
            }
        }
        .padding(13)
        .foregroundStyle(.white)
        .background(.white.opacity(0.28), in: RoundedRectangle(cornerRadius: 22))
    }

    // MARK: 微信聊天截图

    private var weChatShot: some View {
        let s = CGFloat(appState.previewSize)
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
                chatRow(appState.previewText, mine: false, s: s)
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
                .lineSpacing(CGFloat(appState.previewLineSpacing))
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
        let s = CGFloat(appState.previewSize)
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
        let s = CGFloat(appState.previewSize)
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
        let s = CGFloat(appState.previewSize)
        return VStack(spacing: 0) {
            statusBar(dark: false, s: s)
            VStack(spacing: 2) {
                Text("12月30日 星期三").font(font(s * 0.9))
                Text("18:12").font(font(s * 3.4))
            }
            .padding(.top, 30)
            VStack(spacing: 12) {
                notificationCard(app: "微信", color: .green, symbol: "message.fill",
                                 time: "现在", body: appState.previewText, s: s)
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
        let s = CGFloat(appState.previewSize)
        return VStack(spacing: 0) {
            statusBar(dark: true, s: s)
            VStack(alignment: .leading, spacing: 16) {
                Text(appState.previewText).font(font(s * 1.35)).bold()
                    .lineSpacing(CGFloat(appState.previewLineSpacing))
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
                    .lineSpacing(CGFloat(appState.previewLineSpacing))
                Text("江流宛转绕芳甸，月照花林皆似霰。空里流霜不觉飞，汀上白沙看不见。")
                    .font(font(s))
                    .lineSpacing(CGFloat(appState.previewLineSpacing))
                Text("夜色温柔，月光洒在江面上，远处传来悠扬的笛声，让人心旷神怡。")
                    .font(font(s))
                    .lineSpacing(CGFloat(appState.previewLineSpacing))
                Text("The quick brown fox jumps over the lazy dog 0123456789")
                    .font(font(s * 0.92))
                    .foregroundStyle(.secondary)
                    .lineSpacing(CGFloat(appState.previewLineSpacing))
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
