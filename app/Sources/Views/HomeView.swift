import SwiftUI

/// 首页仪表盘（定稿 C 布局）：状态卡 + 功能宫格 + 字体库最近列表。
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
                        tile("doc.badge.plus", "导入字体", "TTF / OTF / TTC") {
                            showImporter = true
                        }
                        tile("arrow.left.arrow.right", "字体转换", "双兼容层导出") {
                            selectedTab = 1
                        }
                        tile("eye", "效果预览", "多场景查看") {
                            selectedTab = 1
                        }
                        tile("paintpalette", "主题外观", "6 套主题") {
                            selectedTab = 2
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

    private var statusCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("当前选中字体").font(.caption).foregroundStyle(theme.muted)
            if let entry = appState.selectedEntry {
                Text(entry.displayName).font(.title2.bold()).foregroundStyle(theme.text)
                Text("\(entry.weightLabel) · \(entry.numGlyphs) 字形 · \(entry.outlineType)\(entry.isVariable ? "（可变）" : "")")
                    .font(.footnote).foregroundStyle(theme.muted)
                if let report = appState.missingReport {
                    Text(String(format: "GB2312 覆盖 %.1f%%", report.coveragePct))
                        .font(.footnote).foregroundStyle(theme.accent2)
                }
            } else {
                Text("尚未导入字体").font(.title2.bold()).foregroundStyle(theme.text)
                Text("点下方“导入字体”选择 TTF / OTF / TTC 文件")
                    .font(.footnote).foregroundStyle(theme.muted)
            }
            Text("系统 \(ProcessInfo.processInfo.operatingSystemVersionString) · 兼容层 \(CompatLayer.forCurrentSystem().displayName)")
                .font(.caption).foregroundStyle(theme.muted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 24))
        .overlay(RoundedRectangle(cornerRadius: 24).stroke(theme.accent))
    }

    private func tile(_ icon: String, _ title: String, _ desc: String,
                      action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                Image(systemName: icon).foregroundStyle(theme.accent)
                Text(title).font(.headline).foregroundStyle(theme.text)
                Text(desc).font(.caption).foregroundStyle(theme.muted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(theme.surface, in: RoundedRectangle(cornerRadius: 20))
        }
        .buttonStyle(.plain)
    }

    private var recentSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("字体库").font(.caption.bold()).foregroundStyle(theme.muted)
            if appState.entries.isEmpty {
                Text("暂无字体，导入后会保存在这里")
                    .font(.footnote).foregroundStyle(theme.muted)
            } else {
                ForEach(appState.entries) { entry in
                    Button {
                        appState.select(id: entry.id)
                        selectedTab = 1
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: appState.selectedID == entry.id
                                  ? "checkmark.circle.fill" : "textformat")
                                .foregroundStyle(theme.accent)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.displayName)
                                    .font(.subheadline.bold()).foregroundStyle(theme.text)
                                    .lineLimit(1)
                                Text("\(entry.originalName) · \(entry.weightLabel) · \(entry.numGlyphs) 字形")
                                    .font(.caption).foregroundStyle(theme.muted)
                                    .lineLimit(1)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption2).foregroundStyle(theme.muted)
                        }
                        .padding(14)
                        .background(theme.surface, in: RoundedRectangle(cornerRadius: 16))
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button(role: .destructive) {
                            appState.delete(id: entry.id)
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
