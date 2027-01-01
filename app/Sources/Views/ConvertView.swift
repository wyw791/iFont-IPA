import SwiftUI
import CoreText
import UIKit
import UniformTypeIdentifiers

/// 转换页：预览优先（B）+ 四步流程进度（A）。
/// 预览用处理后真实字形渲染：大小百分比缩放、行距实时行高、
/// 粗细真实轮廓加粗（子集重建）/可变字体 wght 轴，禁止描边模拟。
struct ConvertView: View {
    let theme: AppTheme
    @EnvironmentObject var appState: AppState
    @StateObject private var preview = PreviewEngine()
    @State private var options = ConvertOptions()
    @State private var showImporter = false
    @State private var showShare = false
    @State private var showExporter = false
    @State private var showZipExporter = false
    @State private var zipData: Data? = nil
    @State private var loadedEntryID: String? = nil
    @State private var installTargets: [FontInstallTarget] = []
    @State private var backups: [FontBackup] = []
    @State private var installMessage: String? = nil
    @State private var confirmInstall = false
    @State private var confirmGlobal = false
    @State private var pendingLibraryEntry: FontEntry? = nil
    @State private var pendingDeleteBackup: FontBackup? = nil
    @State private var installing = false

    private var face: FontFace? { appState.selectedFace }
    private var cap: Double { face?.emboldenCapPermille ?? 48 }
    private var safeCap: Double { face?.emboldenSafeCapPermille ?? 20 }
    private var thinCap: Double { face?.thinCapPermille ?? 0 }
    private var isCFF: Bool { face?.outlineType == "CFF" && !(face?.isVariable ?? false) }

    private var step: Int {
        if appState.lastResultURL != nil { return 4 }
        if appState.isConverting { return 3 }
        if appState.selectedEntry != nil { return 2 }
        return 1
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    stepBar
                    FontLibraryBar(theme: theme, showImporter: $showImporter)
                    if let entry = appState.selectedEntry {
                        fontInfoCard(entry)
                    }
                    previewCard
                    controls
                    if let report = appState.missingReport, appState.selectedEntry != nil {
                        missingCard(report)
                    }
                    ScenePreview(theme: theme, ctFont: preview.ctFont,
                                 sizePct: options.sizePct, linePct: options.linePct)
                    outputSection
                }
                .padding(16)
            }
            .background(theme.bg)
            .navigationTitle("转换")
            .fontImporter(isPresented: $showImporter, appState: appState)
            .onAppear { appState.ensureParsed(); syncFromSelection() }
            .onChange(of: appState.selectedID) { _ in syncFromSelection() }
            .onChange(of: appState.parsedVersion) { _ in
                options.emboldenPermille = min(max(options.emboldenPermille, -thinCap), cap)
                refreshPreview()
            }
            .onChange(of: options) { newValue in
                appState.updateOptions(newValue)
                refreshPreview()
            }
            .alert("提示", isPresented: Binding(
                get: { appState.errorMessage != nil },
                set: { if !$0 { appState.errorMessage = nil } })) {
                Button("好", role: .cancel) { appState.errorMessage = nil }
            } message: {
                Text(appState.errorMessage ?? "")
            }
        }
    }

    private func syncFromSelection() {
        guard let entry = appState.selectedEntry else { return }
        if loadedEntryID != entry.id {
            loadedEntryID = entry.id
            options = entry.options
            options.emboldenPermille = min(max(options.emboldenPermille, -thinCap), cap)
        }
        refreshPreview()
    }

    private func refreshPreview() {
        preview.update(parsed: appState.parsed,
                       entryID: appState.selectedID,
                       faceIndex: appState.selectedFaceIndex,
                       emboldenPermille: options.emboldenPermille,
                       text: options.previewText + PreviewTexts.allSceneText)
    }

    // MARK: 四步进度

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

    // MARK: 字体信息

    private func fontInfoCard(_ entry: FontEntry) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(entry.displayName).font(.headline).foregroundStyle(theme.text)
            Text("\(entry.family) · \(entry.subfamily) · 字重 \(entry.weightClass)（\(entry.weightLabel)）")
                .font(.caption).foregroundStyle(theme.muted)
            HStack(spacing: 12) {
                infoChip("字形", "\(entry.numGlyphs)")
                infoChip("UPM", "\(entry.unitsPerEm)")
                infoChip("轮廓", entry.isVariable ? "可变" : entry.outlineType)
                if entry.faceCount > 1 { infoChip("面数", "\(entry.faceCount)") }
                infoChip("大小", byteString(entry.fileBytes))
            }
            if isCFF {
                Label("CFF 轮廓将转 glyf 真实调整粗细（非元数据/描边模拟）",
                      systemImage: "slider.horizontal.3")
                    .font(.caption).foregroundStyle(theme.muted)
            } else if entry.isVariable {
                Label("可变字体：粗细通过 wght 轴实时实例化",
                      systemImage: "slider.horizontal.3")
                    .font(.caption).foregroundStyle(theme.muted)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 20))
    }

    private func infoChip(_ label: String, _ value: String) -> some View {
        VStack(spacing: 1) {
            Text(value).font(.subheadline.bold()).foregroundStyle(theme.text)
            Text(label).font(.caption2).foregroundStyle(theme.muted)
        }
    }

    private func byteString(_ bytes: Int) -> String {
        if bytes >= 1024 * 1024 {
            return String(format: "%.1f MB", Double(bytes) / 1024 / 1024)
        }
        return "\(max(1, bytes / 1024)) KB"
    }

    // MARK: 预览

    private var previewFont: Font {
        let size = PreviewEngine.baseSize * CGFloat(1 + options.sizePct / 100)
        if let ctFont = preview.ctFont {
            return Font(PreviewEngine.scaled(ctFont, size: size))
        }
        return .system(size: size)
    }

    private var previewCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField("预览文本", text: $options.previewText)
                .textFieldStyle(.roundedBorder)
            if appState.selectedEntry == nil {
                Text("先导入字体，这里会用真实字形实时预览")
                    .font(.subheadline).foregroundStyle(theme.muted)
                    .padding(.vertical, 12)
            } else {
                // 必须是多行单个 Text，lineSpacing 才生效（单行文本拖行距看不出变化）
                Text((options.previewText.isEmpty ? "预览" : options.previewText)
                     + "\n" + PreviewTexts.sampleLine
                     + "\n" + PreviewTexts.sampleLine2)
                    .font(previewFont)
                    .lineSpacing(PreviewEngine.baseSize * CGFloat(options.linePct / 100))
                    .foregroundStyle(theme.text)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 24))
    }

    // MARK: 控制区

    private var controls: some View {
        VStack(spacing: 12) {
            Picker("字重映射", selection: $options.mode) {
                ForEach(WeightMode.allCases, id: \.rawValue) { mode in
                    Text(mode.displayName).tag(mode.rawValue)
                }
            }
            .pickerStyle(.segmented)

            sliderRow("大小", value: $options.sizePct, range: -60...80, unit: "%")
            sliderRow("粗细", value: $options.emboldenPermille,
                      range: -thinCap...max(1, cap), unit: "‰")
            if appState.selectedEntry != nil {
                Text(options.emboldenPermille > safeCap ? "加粗较强，部分字形孔洞可能糊死（范围 -\(Int(thinCap))‰ ~ +\(Int(cap))‰）。" : "粗细为真实轮廓外扩/内缩（负值变细），范围 -\(Int(thinCap))‰ ~ +\(Int(cap))‰（按字体字重/UPM 动态限制）")
                    .font(.caption2).foregroundStyle(theme.muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            sliderRow("行距", value: $options.linePct, range: -80...200, unit: "%")

            Toggle("兼容层跟随系统（当前：\(options.compat.displayName)）",
                   isOn: $options.compatAuto)
                .foregroundStyle(theme.text)
            if !options.compatAuto {
                Picker("兼容层", selection: $options.compatManual) {
                    ForEach(CompatLayer.allCases, id: \.rawValue) { layer in
                        Text(layer.displayName).tag(layer.rawValue)
                    }
                }
                .pickerStyle(.segmented)
            }
            Text("输出文件：\(options.compat.outputName)（\(options.compat == .ios9_17 ? "42" : "232") 面）")
                .font(.caption).foregroundStyle(theme.muted)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(16)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 20))
    }

    private func sliderRow(_ label: String, value: Binding<Double>,
                           range: ClosedRange<Double>, unit: String,
                           disabled: Bool = false) -> some View {
        HStack {
            Text(label).foregroundStyle(theme.text).frame(width: 44, alignment: .leading)
            CompactSlider(theme: theme, value: value, range: range)
                .disabled(disabled)
            Text("\(Int(value.wrappedValue.rounded()))\(unit)")
                .font(.footnote.monospacedDigit()).foregroundStyle(theme.muted)
                .lineLimit(1).fixedSize(horizontal: true, vertical: false)
                .frame(minWidth: 56, alignment: .trailing)
        }
        .opacity(disabled ? 0.45 : 1)
    }

    // MARK: 缺字检测

    private func missingCard(_ report: MissingReport) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("缺字检测").font(.caption.bold()).foregroundStyle(theme.muted)
                Spacer()
                Text(String(format: "GB2312 覆盖 %.1f%%", report.coveragePct))
                    .font(.subheadline.bold())
                    .foregroundStyle(report.missingHanziCount == 0 ? theme.accent2 : theme.accent)
            }
            if report.missingHanziCount == 0 {
                Text("常用汉字全部覆盖").font(.caption).foregroundStyle(theme.muted)
            } else {
                Text("缺 \(report.missingHanziCount) 个常用字，系统上会回退其他字体显示：")
                    .font(.caption).foregroundStyle(theme.muted)
                Text(report.missingHanziSample)
                    .font(.caption).foregroundStyle(theme.text)
                    .lineLimit(3)
            }
            if !report.missingAscii.isEmpty {
                Text("缺 ASCII：\(report.missingAscii)")
                    .font(.caption).foregroundStyle(theme.muted)
            }
            if !report.missingPunct.isEmpty {
                Text("缺标点：\(report.missingPunct)")
                    .font(.caption).foregroundStyle(theme.muted)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 20))
    }

    // MARK: 替换指引

    private var replaceGuide: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("替换全局字体指引", systemImage: "textformat")
                .font(.subheadline.bold()).foregroundStyle(theme.text)
            Text("iOS 16（多巴胺隐根）：1. 点上方「保存到文件」存好 PingFang.ttc；2. 在多巴胺里挂载字体目录；3. 用 Filza 打开挂载目录（jbroot 下的 mnt/System/Library/Fonts/LanguageSupport），先把原 PingFang.ttc 改名备份，再把新文件复制进去覆盖；4. 重启用户空间生效（注销不生效）。恢复时把备份改回原名即可。")
                .font(.caption).foregroundStyle(theme.muted)
            Text("iOS 27（未越狱）：兼容层选 iOS 18–27 转换出 PingFangUI.ttc，保存到文件后打开「全局字体」导入该文件，点替换即可。")
                .font(.caption).foregroundStyle(theme.muted)
            Divider()
            Label("系统字体文件对照", systemImage: "list.bullet.rectangle")
                .font(.subheadline.bold()).foregroundStyle(theme.text)
            Text("PingFang.ttc — 中文全局字体（iOS 9–17，换中文就换它）\nPingFangUI.ttc — 中文全局字体（iOS 18 起）\nSFUI / SFPro — 英文与数字界面字体\nSFCompact — 英文紧凑字体（手表/小控件）\nNewYork — 英文衬线字体（图书/新闻标题）\nAppleColorEmoji-160px.ttc — 表情 Emoji\nADTNumeric.ttc — 锁屏时钟大数字\nHelveticaNeue / Avenir / Futura 等 — 内置英文装饰字体，一般不用动\nHiragino / YuGothic 等 — 日文；AppleSDGothicNeo — 韩文\n只换中文全局字体时，只替换 PingFang（或 PingFangUI）一个文件即可，其它不要动。")
                .font(.caption).foregroundStyle(theme.muted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 20))
    }

    // MARK: M4 一键替换 / 备份恢复

    private var installCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("一键替换全局字体", systemImage: "bolt.fill")
                    .font(.subheadline.bold()).foregroundStyle(theme.text)
                Spacer()
                Button("重新检测") { refreshInstallState() }
                    .font(.caption).foregroundStyle(theme.accent)
            }
            if installTargets.contains(where: { $0.writable }) {
                let writableNames = installTargets.filter { $0.writable }.map { $0.fontName }
                Text("已检测到可写挂载字体 \(writableNames.count) 个：\(writableNames.prefix(6).joined(separator: "、"))\(writableNames.count > 6 ? " 等" : "")。替换前自动备份，写入后回读校验，失败自动回滚。")
                    .font(.caption).foregroundStyle(theme.muted)
                Button {
                    confirmGlobal = true
                } label: {
                    Label(installing ? "替换中…" : "一键替换为全局字体（双换 PingFang + PingFangUI）",
                          systemImage: "bolt.fill")
                        .font(.headline)
                        .frame(maxWidth: .infinity).padding(.vertical, 14)
                        .background(theme.accent, in: RoundedRectangle(cornerRadius: 14))
                        .foregroundStyle(theme.onAccent)
                }
                .disabled(appState.selectedEntry == nil || installing)
                .opacity(appState.selectedEntry == nil ? 0.45 : 1)
                if appState.selectedEntry == nil {
                    Text("先在上方选一个字体，再点一键替换为全局字体。")
                        .font(.caption2).foregroundStyle(theme.muted)
                }
                if appState.lastResultURL != nil {
                    Button {
                        confirmInstall = true
                    } label: {
                        Label("用刚转换的文件替换同名系统字体",
                              systemImage: "arrow.triangle.2.circlepath")
                            .font(.subheadline.bold())
                            .frame(maxWidth: .infinity, minHeight: 52).contentShape(Rectangle())
                            .foregroundStyle(theme.accent)
                    }
                    .disabled(installing)
                }
                if !appState.entries.isEmpty {
                    Menu {
                        ForEach(appState.entries) { entry in
                            Button(entry.displayName) { pendingLibraryEntry = entry }
                        }
                    } label: {
                        Label("选字体库字体替换为全局字体", systemImage: "books.vertical")
                            .font(.subheadline.bold())
                            .frame(maxWidth: .infinity, minHeight: 52).contentShape(Rectangle())
                            .foregroundStyle(theme.accent)
                    }
                    .disabled(installing)
                }
            } else if installTargets.isEmpty {
                Text("未检测到可写字体目录，一键替换不可用。巨魔版 + 多巴胺挂载字体目录后点「重新检测」。证书版/iOS 27（未越狱）没有系统写入权限，不能一键替换：请把兼容层选 iOS 18–27 转换出 PingFangUI.ttc，点上方「保存到文件」，再打开「全局字体」导入该文件替换。")
                    .font(.caption).foregroundStyle(theme.muted)
            } else {
                Text("检测到系统字体但只读（未挂载或证书版），一键替换不可用。多巴胺里挂载字体目录后重新检测；证书版/iOS 27（未越狱）不能一键替换：转换出 PingFangUI.ttc 保存到文件，再导入「全局字体」替换。")
                    .font(.caption).foregroundStyle(theme.muted)
            }
            if let msg = installMessage {
                Text(msg).font(.caption).foregroundStyle(theme.accent2)
            }
            if !backups.isEmpty {
                Divider()
                Text("备份（恢复前会自动再备份当前字体）")
                    .font(.caption.bold()).foregroundStyle(theme.muted)
                ForEach(backups) { backup in
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text("\(backup.fontName)\(backup.isOriginal ? " · 原始备份" : "")")
                                .font(.caption).foregroundStyle(theme.text)
                            Text("\(backup.date.formatted(date: .abbreviated, time: .shortened)) · \(byteString(backup.bytes))")
                                .font(.caption2).foregroundStyle(theme.muted)
                        }
                        Spacer()
                        Button("恢复") { restoreBackup(backup) }
                            .buttonStyle(.borderless)
                            .font(.caption).foregroundStyle(theme.accent)
                            .disabled(!installTargets.contains { $0.writable && $0.fontName == backup.fontName })
                        Button(role: .destructive) {
                            pendingDeleteBackup = backup
                        } label: { Image(systemName: "trash").font(.caption) }
                            .buttonStyle(.borderless)
                    }
                }
            }
            Button {
                installMessage = "正在重启用户空间…"
                DispatchQueue.global(qos: .userInitiated).async {
                    let r = FontInstaller.restartUserspace()
                    DispatchQueue.main.async { installMessage = r.detail }
                }
            } label: {
                Label("重启用户空间生效", systemImage: "arrow.clockwise")
                    .font(.subheadline.bold())
                    .frame(maxWidth: .infinity, minHeight: 52).contentShape(Rectangle())
                    .foregroundStyle(theme.accent)
            }
            Button {
                installMessage = "正在注销…"
                DispatchQueue.global(qos: .userInitiated).async {
                    let r = FontInstaller.respring()
                    DispatchQueue.main.async { installMessage = r.ok ? r.detail : "注销失败：" + r.detail }
                }
            } label: {
                Label("注销生效（备用）", systemImage: "arrow.counterclockwise")
                    .font(.caption)
                    .frame(maxWidth: .infinity).padding(.vertical, 6)
                    .foregroundStyle(theme.muted)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 20))
        .onAppear { refreshInstallState() }
        .confirmationDialog("确认替换全局字体？", isPresented: $confirmInstall, titleVisibility: .visible) {
            Button("替换并自动备份", role: .destructive) { doInstall() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("将用刚转换的文件覆盖挂载目录中的同名系统字体，当前字体会先备份，可在下方随时恢复。替换后需重启用户空间生效（注销不生效）。")
        }
        .confirmationDialog("一键替换为全局字体？", isPresented: $confirmGlobal, titleVisibility: .visible) {
            Button("双换并自动备份", role: .destructive) { doInstallGlobal(entry: nil) }
            Button("取消", role: .cancel) {}
        } message: {
            Text("将把当前字体同时生成 PingFang.ttc（42 面）与 PingFangUI.ttc（232 面），替换挂载目录中可写的同名文件，只换一份会在部分界面缺字。原字体先备份，写入后回读校验。替换后需重启用户空间生效（注销不生效）。")
        }
        .confirmationDialog("用字体库字体替换为全局字体？",
                            isPresented: Binding(get: { pendingLibraryEntry != nil },
                                                 set: { if !$0 { pendingLibraryEntry = nil } }),
                            titleVisibility: .visible) {
            Button("双换并自动备份", role: .destructive) {
                if let entry = pendingLibraryEntry { doInstallGlobal(entry: entry) }
                pendingLibraryEntry = nil
            }
            Button("取消", role: .cancel) { pendingLibraryEntry = nil }
        } message: {
            Text("将把「\(pendingLibraryEntry?.displayName ?? "")」生成 PingFang.ttc 与 PingFangUI.ttc 双换全局字体，原字体先备份。替换后需重启用户空间生效。")
        }
        .confirmationDialog("删除这个备份？",
                            isPresented: Binding(get: { pendingDeleteBackup != nil },
                                                 set: { if !$0 { pendingDeleteBackup = nil } }),
                            titleVisibility: .visible) {
            Button("删除", role: .destructive) {
                if let backup = pendingDeleteBackup {
                    installMessage = FontInstaller.deleteBackup(backup)
                        ? "已删除备份 \(backup.fontName)。" : "删除备份失败。"
                    refreshInstallState()
                }
                pendingDeleteBackup = nil
            }
            Button("取消", role: .cancel) { pendingDeleteBackup = nil }
        } message: {
            Text(pendingDeleteBackup?.isOriginal == true
                 ? "这是原始备份，删掉后就不能再恢复到最初的系统字体，确定删除？"
                 : "删除后不能再用这个备份恢复。")
        }
    }

    private func refreshInstallState() {
        installTargets = FontInstaller.detectTargets()
        backups = FontInstaller.listBackups()
    }

    /// 用刚转换的文件替换挂载目录中全部同名可写系统字体（回读校验）。
    private func doInstall() {
        guard let url = appState.lastResultURL else { return }
        let name = url.lastPathComponent
        let targets = installTargets.filter { $0.writable && $0.fontName == name }
        guard !targets.isEmpty else {
            installMessage = "挂载目录里没有可写的同名 \(name)，请改用「一键替换为全局字体」双换。"
            return
        }
        installing = true
        installMessage = "正在替换 \(name)…"
        DispatchQueue.global(qos: .userInitiated).async {
            var done: [String] = []
            var failure: String? = nil
            for target in targets {
                do {
                    let r = try FontInstaller.installVerified(convertedURL: url, to: target)
                    done.append("\(target.fontName)（校验通过，\(byteString(r.afterBytes))）")
                } catch {
                    failure = "\(target.fontName)：\(error.localizedDescription)"
                    break
                }
            }
            DispatchQueue.main.async {
                installing = false
                installMessage = failure == nil
                    ? "替换完成并回读校验：\(done.joined(separator: "、"))。原字体已备份，点「重启用户空间生效」查看新字体（注销不生效）。"
                    : "替换失败（\(failure!)），已完成：\(done.isEmpty ? "无" : done.joined(separator: "、"))。"
                refreshInstallState()
            }
        }
    }

    /// 一键替换为全局字体：当前字体（或字体库选中的字体）同时生成
    /// PingFang.ttc + PingFangUI.ttc 双换，与 FontSwap「转为全局字体」一致。
    private func doInstallGlobal(entry: FontEntry?) {
        let targets = installTargets.filter {
            $0.writable && ($0.fontName == "PingFang.ttc" || $0.fontName == "PingFangUI.ttc")
        }
        guard !targets.isEmpty else {
            installMessage = "未检测到可写的 PingFang 挂载文件，一键替换不可用。证书版/iOS 27 请导出 PingFangUI.ttc 后导入「全局字体」。"
            return
        }
        let baseOptions = entry?.options ?? options
        let entryURL = entry.map { appState.fileURL(for: $0) }
        let parsedNow = appState.parsed
        guard entry != nil || parsedNow != nil else {
            installMessage = "当前字体还没解析完，稍等再点一键替换。"
            return
        }
        installing = true
        installMessage = "正在生成全局字体并双换…"
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let parsed: ParsedFont
                if let entryURL {
                    parsed = try FontBinary.parse(data: Data(contentsOf: entryURL))
                } else {
                    parsed = parsedNow!
                }
                var done: [String] = []
                for layer in CompatLayer.allCases {
                    let name = layer.outputName
                    let layerTargets = targets.filter { $0.fontName == name }
                    if layerTargets.isEmpty { continue }
                    var opts = baseOptions
                    opts.compatAuto = false
                    opts.compatManual = layer.rawValue
                    let (data, _) = try FontEngine.convert(parsed: parsed, options: opts,
                                                           progress: { _, _ in })
                    let tmp = FileManager.default.temporaryDirectory
                        .appendingPathComponent("ifont-global-\(name)")
                    try data.write(to: tmp, options: .atomic)
                    for target in layerTargets {
                        let r = try FontInstaller.installVerified(convertedURL: tmp, to: target)
                        done.append("\(name)（校验通过，\(byteString(r.afterBytes))）")
                    }
                }
                DispatchQueue.main.async {
                    installing = false
                    installMessage = done.isEmpty
                        ? "没有可替换的 PingFang 文件。"
                        : "一键替换完成并回读校验：\(done.joined(separator: "、"))。原字体已备份，点「重启用户空间生效」查看新字体（注销不生效）。"
                    refreshInstallState()
                }
            } catch {
                DispatchQueue.main.async {
                    installing = false
                    installMessage = "一键替换失败：\(error.localizedDescription)"
                    refreshInstallState()
                }
            }
        }
    }

    private func restoreBackup(_ backup: FontBackup) {
        guard let target = installTargets.first(where: { $0.writable && $0.fontName == backup.fontName }) else {
            installMessage = "未检测到可写的 \(backup.fontName) 目标，挂载后重新检测再恢复。"
            return
        }
        installing = true
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                try FontInstaller.restore(backup: backup, to: target)
                DispatchQueue.main.async {
                    installing = false
                    installMessage = "已恢复 \(backup.fontName) 备份，重启用户空间后生效。"
                    refreshInstallState()
                }
            } catch {
                DispatchQueue.main.async {
                    installing = false
                    installMessage = "恢复失败：\(error.localizedDescription)"
                    refreshInstallState()
                }
            }
        }
    }

    // MARK: 转换输出

    private var outputSection: some View {
        VStack(spacing: 10) {
            Button {
                appState.startConvert(options: options)
            } label: {
                Text(appState.isConverting ? "转换中…" : "开始转换")
                    .font(.headline)
                    .frame(maxWidth: .infinity).padding(.vertical, 14)
                    .background(theme.accent, in: RoundedRectangle(cornerRadius: 16))
                    .foregroundStyle(theme.onAccent)
            }
            .disabled(appState.selectedEntry == nil || appState.isConverting)
            .opacity(appState.selectedEntry == nil ? 0.45 : 1)

            if appState.isConverting {
                ProgressView(value: appState.convertProgress)
                    .tint(theme.accent)
                Text(appState.convertStage)
                    .font(.caption).foregroundStyle(theme.muted)
            }

            if let url = appState.lastResultURL, let report = appState.lastReport {
                VStack(alignment: .leading, spacing: 6) {
                    Label("\(report.outputName) · \(report.faceCount) 面 · \(byteString(report.outputBytes))",
                          systemImage: "checkmark.circle.fill")
                        .font(.subheadline.bold()).foregroundStyle(theme.text)
                    if !report.pseudoWeights.isEmpty {
                        Text("已用真实加粗生成伪字重：\(report.pseudoWeights.joined(separator: "、"))")
                            .font(.caption).foregroundStyle(theme.muted)
                    }
                    ForEach(report.notes, id: \.self) { note in
                        Text(note).font(.caption).foregroundStyle(theme.muted)
                    }
                    Button { confirmGlobal = true } label: {
                        Label("一键替换为全局字体", systemImage: "bolt.fill")
                            .font(.headline)
                            .frame(maxWidth: .infinity).padding(.vertical, 14)
                            .background(theme.accent, in: RoundedRectangle(cornerRadius: 14))
                            .foregroundStyle(theme.onAccent)
                    }
                    .disabled(installing)
                    Text(installTargets.contains { $0.writable }
                         ? "双换 PingFang.ttc + PingFangUI.ttc，自动备份原字体，重启用户空间生效。"
                         : "未检测到可写挂载目录：证书版/iOS 27 不能一键替换，请保存到文件后导入「全局字体」。")
                        .font(.caption2).foregroundStyle(theme.muted)
                    Button { showExporter = true } label: {
                        Label("保存 \(report.outputName) 到文件", systemImage: "folder")
                            .font(.headline)
                            .frame(maxWidth: .infinity).padding(.vertical, 12)
                            .background(theme.surface2, in: RoundedRectangle(cornerRadius: 14))
                            .foregroundStyle(theme.accent)
                    }
                    Button {
                        // 参考原作者的打包 ZIP 导出（stored 无压缩，TTC 本身已紧凑）
                        if let data = try? Data(contentsOf: url) {
                            zipData = ZipWriter.storedZip(name: report.outputName, data: data)
                            showZipExporter = true
                        }
                    } label: {
                        Label("导出 ZIP", systemImage: "archivebox")
                            .font(.subheadline)
                            .frame(maxWidth: .infinity, minHeight: 52).contentShape(Rectangle())
                            .foregroundStyle(theme.accent)
                    }
                    Button { showShare = true } label: {
                        Label("分享", systemImage: "square.and.arrow.up")
                            .font(.subheadline)
                            .frame(maxWidth: .infinity, minHeight: 52).contentShape(Rectangle())
                            .foregroundStyle(theme.accent)
                    }
                    Text("已保存到 App 的 Exports 目录，也可在“文件”App 里直接找到。")
                        .font(.caption2).foregroundStyle(theme.muted)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .background(theme.surface, in: RoundedRectangle(cornerRadius: 20))
            }

            installCard
            replaceGuide
        }
        .fileExporter(isPresented: $showExporter,
                      document: appState.lastResultURL.flatMap { try? Data(contentsOf: $0) }.map { ExportDocument(data: $0) },
                      contentType: .data,
                      defaultFilename: appState.lastReport?.outputName ?? "PingFang.ttc") { _ in }
        .fileExporter(isPresented: $showZipExporter,
                      document: zipData.map { ExportDocument(data: $0) },
                      contentType: .zip,
                      defaultFilename: (appState.lastReport?.outputName ?? "PingFang.ttc") + ".zip") { _ in }
        .sheet(isPresented: $showShare) {
            if let url = appState.lastResultURL {
                ActivityView(items: [url])
            }
        }
    }
}

/// UIKit 分享面板（ShareLink 分享 .ttc 在部分系统上会闪退，改用它）。
struct ActivityView: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        let vc = UIActivityViewController(activityItems: items, applicationActivities: nil)
        // 崩溃日志显示隔空投送图标渲染在部分设备上崩溃，排除它
        vc.excludedActivityTypes = [.airDrop]
        return vc
    }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}


/// fileExporter 用的文档包装（绕开分享面板保存到“文件”）。
struct ExportDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.data] }
    var data: Data
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

/// 最小 ZIP 写入器（stored 无压缩，单文件），供"导出 ZIP"使用。
enum ZipWriter {
    static func storedZip(name: String, data: Data) -> Data {
        let nameBytes = Array(name.utf8)
        let crc = crc32(data)
        var out = Data()
        func u16(_ v: Int) { out.append(UInt8(v & 0xFF)); out.append(UInt8((v >> 8) & 0xFF)) }
        func u32(_ v: UInt32) {
            for i in 0..<4 { out.append(UInt8((v >> (8 * i)) & 0xFF)) }
        }
        // local file header
        u32(0x04034b50); u16(20); u16(0x0800); u16(0)   // version, UTF-8 flag, stored
        u16(0); u16(0x21)                                // time, date (1980-01-01)
        u32(crc); u32(UInt32(data.count)); u32(UInt32(data.count))
        u16(nameBytes.count); u16(0)
        out.append(contentsOf: nameBytes)
        out.append(data)
        // central directory
        let cdStart = out.count
        u32(0x02014b50); u16(20); u16(20); u16(0x0800); u16(0)
        u16(0); u16(0x21)
        u32(crc); u32(UInt32(data.count)); u32(UInt32(data.count))
        u16(nameBytes.count); u16(0); u16(0); u16(0); u16(0)
        u32(0); u32(0)
        out.append(contentsOf: nameBytes)
        // end of central directory
        u32(0x06054b50); u16(0); u16(0); u16(1); u16(1)
        u32(UInt32(out.count - cdStart)); u32(UInt32(cdStart)); u16(0)
        return out
    }

    private static func crc32(_ data: Data) -> UInt32 {
        var table = [UInt32](repeating: 0, count: 256)
        for i in 0..<256 {
            var c = UInt32(i)
            for _ in 0..<8 { c = (c & 1) != 0 ? 0xEDB88320 ^ (c >> 1) : c >> 1 }
            table[i] = c
        }
        var crc: UInt32 = 0xFFFFFFFF
        for b in data { crc = table[Int((crc ^ UInt32(b)) & 0xFF)] ^ (crc >> 8) }
        return crc ^ 0xFFFFFFFF
    }
}
