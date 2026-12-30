import SwiftUI

/// 首页仪表盘（定稿 C 布局）。
struct HomeView: View {
    let theme: AppTheme

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    statusCard
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())],
                              spacing: 12) {
                        tile("Aa", "字体转换", "TTF / OTF / TTC")
                        tile("eye", "效果预览", "多场景查看")
                        tile("arrow.uturn.backward", "备份恢复", "多版本回滚")
                        tile("paintpalette", "主题外观", "6 套主题")
                    }
                    recentSection
                }
                .padding(16)
            }
            .background(theme.bg)
            .navigationTitle("iFont")
        }
    }

    private var statusCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("当前系统字体").font(.caption).foregroundStyle(theme.muted)
            // TODO(M2): 接 FontLibrary/安装状态服务，显示真实字体名与备份状态
            Text("未检测").font(.title2.bold()).foregroundStyle(theme.text)
            Text("Dopamine RootHide · iOS 16.2")
                .font(.footnote).foregroundStyle(theme.muted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 24))
        .overlay(RoundedRectangle(cornerRadius: 24).stroke(theme.accent))
    }

    private func tile(_ icon: String, _ title: String, _ desc: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: icon).foregroundStyle(theme.accent)
            Text(title).font(.headline).foregroundStyle(theme.text)
            Text(desc).font(.caption).foregroundStyle(theme.muted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 20))
    }

    private var recentSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("最近转换").font(.caption.bold()).foregroundStyle(theme.muted)
            // TODO(M2): 字体库记录列表
            Text("暂无记录").font(.footnote).foregroundStyle(theme.muted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
