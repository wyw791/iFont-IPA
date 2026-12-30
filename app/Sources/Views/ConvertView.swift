import SwiftUI

/// 转换页：预览优先（B）+ 四步流程进度（A）。
/// 大小/行距为百分比滑杆；粗细为真实轮廓加粗（em 千分比），
/// 预览与转换共用同一字形管线（M3 接入，禁止描边模拟）。
struct ConvertView: View {
    let theme: AppTheme

    @State private var step = 1
    @State private var mode = "dual"
    @State private var compatAuto = true
    @State private var compatManual = "ios9-17"
    @State private var sizePct: Double = 0
    @State private var linePct: Double = 0
    @State private var emboldenPermille: Double = 0
    @State private var previewText = "我爱的小字体预览 Abc123"

    /// 按系统版本自动选择兼容层：iOS 18+ 用 ios18-27，旧系统用 ios9-17。
    private var effectiveCompat: String {
        if !compatAuto { return compatManual }
        let major = ProcessInfo.processInfo.operatingSystemVersion.majorVersion
        return major >= 18 ? "ios18-27" : "ios9-17"
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    stepBar
                    previewCard
                    controls
                    outputSection
                }
                .padding(16)
            }
            .background(theme.bg)
            .navigationTitle("转换")
        }
    }

    private var stepBar: some View {
        HStack {
            ForEach(Array(["选字体", "映射", "微调", "安装"].enumerated()), id: \.offset) { i, name in
                VStack(spacing: 4) {
                    Circle()
                        .fill(i + 1 <= step ? theme.accent : theme.surface2)
                        .frame(width: 26, height: 26)
                        .overlay(Text("\(i + 1)").font(.caption.bold())
                            .foregroundStyle(i + 1 <= step ? theme.onAccent : theme.muted))
                    Text(name).font(.caption2).foregroundStyle(theme.muted)
                }
                if i < 3 { Divider().frame(maxWidth: .infinity) }
            }
        }
    }

    private var previewCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField("预览文本", text: $previewText)
                .textFieldStyle(.roundedBorder)
            // TODO(M3): 用处理后真实字形（CoreText 注册预览子集字体）渲染，
            // 滑杆拖动实时更新；当前为占位渲染，不代表最终效果。
            Text(previewText)
                .font(.system(size: 30 * (1 + sizePct / 100)))
                .lineSpacing(30 * linePct / 100)
                .foregroundStyle(theme.text)
            Text("春江潮水连海平").font(.title3).foregroundStyle(theme.text)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 24))
    }

    private var controls: some View {
        VStack(spacing: 12) {
            Picker("字重映射", selection: $mode) {
                Text("全局统配").tag("single")
                Text("粗细分离").tag("dual")
                Text("三阶层次").tag("triple")
            }
            .pickerStyle(.segmented)

            sliderRow("大小", value: $sizePct, range: -30...30, unit: "%")
            sliderRow("粗细", value: $emboldenPermille, range: 0...20, unit: "‰")
            sliderRow("行距", value: $linePct, range: -50...100, unit: "%")

            Toggle("兼容层跟随系统（当前：\(effectiveCompat)）", isOn: $compatAuto)
                .foregroundStyle(theme.text)
            if !compatAuto {
                Picker("兼容层", selection: $compatManual) {
                    Text("iOS 9–17").tag("ios9-17")
                    Text("iOS 18–27").tag("ios18-27")
                }
                .pickerStyle(.segmented)
            }
        }
        .padding(16)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 20))
    }

    private func sliderRow(_ label: String, value: Binding<Double>,
                           range: ClosedRange<Double>, unit: String) -> some View {
        HStack {
            Text(label).foregroundStyle(theme.text).frame(width: 44, alignment: .leading)
            Slider(value: value, in: range).tint(theme.accent)
            Text("\(Int(value.wrappedValue))\(unit)")
                .font(.footnote.monospacedDigit()).foregroundStyle(theme.muted)
                .frame(width: 52, alignment: .trailing)
        }
    }

    private var outputSection: some View {
        VStack(spacing: 10) {
            Button {
                // TODO(M1/M3): 调用 FontEngine.convert，产物命名按兼容层
                // ios9-17 -> PingFang.ttc，ios18-27 -> PingFangUI.ttc
            } label: {
                Text("开始转换").font(.headline)
                    .frame(maxWidth: .infinity).padding(.vertical, 14)
                    .background(theme.accent, in: RoundedRectangle(cornerRadius: 16))
                    .foregroundStyle(theme.onAccent)
            }
            Text("iOS 27 无巨魔时：证书版转换导出后，用 Facet 替换。")
                .font(.caption).foregroundStyle(theme.muted)
        }
    }
}
