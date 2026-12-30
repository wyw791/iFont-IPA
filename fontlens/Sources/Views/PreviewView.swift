import SwiftUI
import CoreText
import PhotosUI

struct PreviewView: View {
    @EnvironmentObject var store: FontStore
    @StateObject private var provider = PreviewFontProvider()
    @State private var text = "我爱的小字体预览 Abc123"
    @State private var size: Double = 20
    @State private var embolden: Double = 0      // ‰，真实轮廓加粗
    @State private var lineSpacing: Double = 6   // pt，多行行距

    // 自定义图片预览
    @State private var bgPhotoItem: PhotosPickerItem? = nil
    @State private var bgImage: UIImage? = nil
    @State private var textOffset: CGSize = .zero
    @State private var dragStartOffset: CGSize = .zero
    @State private var textColor: Color = .white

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
                        customImageSection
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
            .onChange(of: bgPhotoItem) { item in
                guard let item = item else { return }
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self),
                       let image = UIImage(data: data) {
                        await MainActor.run {
                            bgImage = Recognizer.normalized(image)
                            textOffset = .zero
                        }
                    }
                }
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

    // MARK: 自定义图片预览

    private var customImageSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("自定义图片预览").font(.subheadline.bold())
                    .foregroundStyle(.secondary)
                Spacer()
                ColorPicker("文字颜色", selection: $textColor)
                    .labelsHidden()
                PhotosPicker(selection: $bgPhotoItem, matching: .images) {
                    Label(bgImage == nil ? "上传图片" : "换图", systemImage: "photo")
                        .font(.subheadline)
                }
            }
            if let bg = bgImage {
                GeometryReader { geo in
                    ZStack {
                        Image(uiImage: bg)
                            .resizable()
                            .scaledToFill()
                            .frame(width: geo.size.width, height: 300)
                            .clipped()
                        Text(text + "\n春江潮水连海平")
                            .font(font(CGFloat(size)))
                            .lineSpacing(CGFloat(lineSpacing))
                            .foregroundStyle(textColor)
                            .multilineTextAlignment(.center)
                            .shadow(color: .black.opacity(0.35), radius: 2, x: 0, y: 1)
                            .offset(textOffset)
                            .gesture(
                                DragGesture()
                                    .onChanged { value in
                                        textOffset = CGSize(
                                            width: dragStartOffset.width + value.translation.width,
                                            height: dragStartOffset.height + value.translation.height)
                                    }
                                    .onEnded { _ in dragStartOffset = textOffset }
                            )
                    }
                    .frame(width: geo.size.width, height: 300)
                    .clipShape(RoundedRectangle(cornerRadius: 16))
                }
                .frame(height: 300)
                Text("拖动文字可调整位置；字号/粗细/行距/颜色实时生效。")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                Text("上传一张图片（壁纸、截图等），预览文字会叠加在图上，可拖动位置。")
                    .font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(Color(.secondarySystemBackground),
                                in: RoundedRectangle(cornerRadius: 14))
            }
        }
    }

    // MARK: 场景预览

    @ViewBuilder
    private func scenes(_ entry: FontEntry) -> some View {
        let s = CGFloat(size)
        // 锁屏时钟
        sceneCard(title: "锁屏") {
            VStack(spacing: 2) {
                Text("12月30日 星期三").font(font(s * 0.8))
                Text("15:54").font(font(s * 3.2))
                Text(text).font(font(s * 0.8)).lineLimit(1)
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
                bubble(text, mine: false, size: s)
                bubble("这个字体装上效果怎么样？", mine: true, size: s)
                bubble("春江潮水连海平，海上明月共潮生", mine: false, size: s)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(Color(.secondarySystemBackground),
                        in: RoundedRectangle(cornerRadius: 16))
        }
        // 设置列表
        sceneCard(title: "设置列表") {
            VStack(spacing: 0) {
                settingRow("飞行模式", "关闭", s)
                Divider()
                settingRow("无线局域网", "HomeWiFi", s)
                Divider()
                settingRow("蓝牙", "打开", s)
                Divider()
                settingRow(text, "", s)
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
                        Text("微信").font(font(s * 0.85)).bold()
                        Spacer()
                        Text("现在").font(.caption).foregroundStyle(.secondary)
                    }
                    Text(text).font(font(s * 0.9)).lineLimit(2)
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
                        Text(name).font(font(max(11, s * 0.6)))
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
                Text(text).font(font(s * 1.1)).bold()
                Text("春江潮水连海平，海上明月共潮生。滟滟随波千万里，何处春江无月明。江流宛转绕芳甸，月照花林皆似霰。")
                    .font(font(s))
                    .lineSpacing(CGFloat(lineSpacing))
                Text("The quick brown fox jumps over the lazy dog 0123456789")
                    .font(font(s * 0.9))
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

    private func bubble(_ t: String, mine: Bool, size s: CGFloat) -> some View {
        HStack {
            if mine { Spacer(minLength: 40) }
            Text(t)
                .font(font(s))
                .padding(.horizontal, 12).padding(.vertical, 8)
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
