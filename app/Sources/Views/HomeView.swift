import SwiftUI
import CoreText

/// 首页仪表盘（合并版）：当前字体大卡 + 四功能入口磁贴 + 最近字体。
/// 视觉与全 App 统一：主题色、圆角 20~24、轻阴影、间距 14。
struct HomeView: View {
    let theme: AppTheme
    @Binding var selectedTab: Int
    @EnvironmentObject var appState: AppState
    @State private var showImporter = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    statusCard
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())],
                              spacing: 12) {
                        tile("books.vertical", "字体库", "导入 zip / 文件夹") {
                            selectedTab = 1
                        }
                        tile("eye", "效果预览", "六种场景大截图") {
                            selectedTab = 2
                        }
                        tile("arrow.left.arrow.right", "字体转换", "双兼容层导出") {
                            selectedTab = 3
                        }
                        tile("text.magnifyingglass", "识字体", "AI 识别截图字体") {
                            selectedTab = 4
                        }
                    }
                    recentSection
                }
                .padding(16)
            }
            .background(theme.bg)
            .navigationTitle("iFont")
            .fontImporter(isPresented: $showImporter, appState: appState)
            .alert("提示", isPresented: Binding(
                get: { appState.errorMessage != nil },
                set: { if !$0 { appState.errorMessage = nil } })) {
                Button("好", role: .cancel) { appState.errorMessage = nil }
            } message: {
                Text(appState.errorMessage ?? "")
            }
        }
    }

    // MARK: 当前字体大卡

    private var statusCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("当前字体").font(.caption.bold()).foregroundStyle(theme.muted)
                Spacer()
                Button {
                    showImporter = true
                } label: {
                    Label("导入", systemImage: "plus.circle.fill")
                        .font(.subheadline.bold()).foregroundStyle(theme.accent)
                }
            }
            if let entry = appState.selectedEntry {
                HStack(spacing: 14) {
                    GlyphPreviewView(entry: entry,
                                     fileURL: appState.fileURL(for: entry),
                                     size: 44, color: theme.text)
                        .frame(width: 72, height: 72)
                        .background(theme.surface2,
                                    in: RoundedRectangle(cornerRadius: 18))
                    VStack(alignment: .leading, spacing: 4) {
                        Text(entry.displayName)
                            .font(.title3.bold()).foregroundStyle(theme.text)
                            .lineLimit(1)
                        Text("\(entry.family) · \(entry.subfamily)")
                            .font(.footnote).foregroundStyle(theme.muted)
                            .lineLimit(1)
                        Text("\(entry.weightLabel) · \(entry.numGlyphs) 字形 · \(entry.outlineType)\(entry.isVariable ? "（可变）" : "")")
                            .font(.footnote).foregroundStyle(theme.muted)
                        if let report = appState.missingReport {
                            Text(String(format: "GB2312 覆盖 %.1f%%", report.coveragePct))
                                .font(.footnote.bold()).foregroundStyle(theme.accent2)
                        }
                    }
                    Spacer(minLength: 0)
                }
                HStack(spacing: 10) {
                    Button {
                        selectedTab = 2
                    } label: {
                        Label("预览效果", systemImage: "eye")
                            .font(.subheadline.bold())
                            .foregroundStyle(theme.onAccent)
                            .frame(maxWidth: .infinity).padding(.vertical, 10)
                            .background(theme.accent, in: Capsule())
                    }
                    Button {
                        selectedTab = 3
                    } label: {
                        Label("转换导出", systemImage: "arrow.left.arrow.right")
                            .font(.subheadline.bold())
                            .foregroundStyle(theme.accent)
                            .frame(maxWidth: .infinity).padding(.vertical, 10)
                            .background(theme.surface2, in: Capsule())
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    Text("尚未导入字体")
                        .font(.title2.bold()).foregroundStyle(theme.text)
                    Text("导入字体文件、zip 字体包或整个文件夹，即可预览六种场景效果并转换导出。")
                        .font(.footnote).foregroundStyle(theme.muted)
                    Button {
                        showImporter = true
                    } label: {
                        Label("导入字体", systemImage: "doc.badge.plus")
                            .font(.subheadline.bold())
                            .foregroundStyle(theme.onAccent)
                            .padding(.horizontal, 18).padding(.vertical, 10)
                            .background(theme.accent, in: Capsule())
                    }
                    .padding(.top, 4)
                }
            }
            Text("系统 \(ProcessInfo.processInfo.operatingSystemVersionString) · 兼容层 \(CompatLayer.forCurrentSystem().displayName) · 库内 \(appState.entries.count) 面")
                .font(.caption).foregroundStyle(theme.muted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 24))
        .overlay(RoundedRectangle(cornerRadius: 24).stroke(theme.line))
        .shadow(color: .black.opacity(0.06), radius: 10, x: 0, y: 4)
    }


    // MARK: 功能磁贴

    private func tile(_ icon: String, _ title: String, _ desc: String,
                      action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                Image(systemName: icon)
                    .font(.title3)
                    .foregroundStyle(theme.accent)
                    .frame(width: 40, height: 40)
                    .background(theme.surface2, in: RoundedRectangle(cornerRadius: 12))
                Text(title).font(.headline).foregroundStyle(theme.text)
                Text(desc).font(.caption).foregroundStyle(theme.muted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(theme.surface, in: RoundedRectangle(cornerRadius: 20))
            .overlay(RoundedRectangle(cornerRadius: 20).stroke(theme.line))
            .shadow(color: .black.opacity(0.05), radius: 6, x: 0, y: 3)
        }
        .buttonStyle(.plain)
    }

    // MARK: 最近字体

    private var recentSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("最近字体").font(.caption.bold()).foregroundStyle(theme.muted)
                Spacer()
                if !appState.entries.isEmpty {
                    Button("全部") { selectedTab = 1 }
                        .font(.caption.bold()).foregroundStyle(theme.accent)
                }
            }
            if appState.entries.isEmpty {
                Text("暂无字体，导入后会保存在这里")
                    .font(.footnote).foregroundStyle(theme.muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
                    .background(theme.surface, in: RoundedRectangle(cornerRadius: 16))
            } else {
                ForEach(Array(appState.entries.prefix(5))) { entry in
                    Button {
                        appState.select(id: entry.id)
                        selectedTab = 2
                    } label: {
                        HStack(spacing: 10) {
                            GlyphPreviewView(entry: entry,
                                             fileURL: appState.fileURL(for: entry),
                                             size: 22, color: theme.text)
                                .frame(width: 40, height: 40)
                                .background(theme.surface2,
                                            in: RoundedRectangle(cornerRadius: 11))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.displayName)
                                    .font(.subheadline.bold()).foregroundStyle(theme.text)
                                    .lineLimit(1)
                                Text("\(entry.originalName) · \(entry.weightLabel) · \(entry.numGlyphs) 字形")
                                    .font(.caption).foregroundStyle(theme.muted)
                                    .lineLimit(1)
                            }
                            Spacer()
                            if appState.selectedID == entry.id {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(theme.accent)
                            }
                            Image(systemName: "chevron.right")
                                .font(.caption2).foregroundStyle(theme.muted)
                        }
                        .padding(12)
                        .background(theme.surface, in: RoundedRectangle(cornerRadius: 16))
                        .overlay(RoundedRectangle(cornerRadius: 16).stroke(theme.line))
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button(role: .destructive) {
                            // 等长按菜单收起后再删，避免菜单预览行
                            // 与数据源差分同时变更闪退。
                            let id = entry.id
                            DispatchQueue.main.asyncAfter(
                                deadline: .now() + 0.45) {
                                appState.delete(id: id)
                            }
                        } label: {
                            Label("从字体库删除", systemImage: "trash")
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
