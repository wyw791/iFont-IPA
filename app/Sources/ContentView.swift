import SwiftUI

/// 合并后主界面：首页 / 字体库 / 预览 / 转换 / 识字体 / 设置。
/// 6 主题贯穿全部页面（theme 传入各页 + 底栏选中态）。
///
/// 不用系统 TabView：6 个 Tab 会被 iOS 折叠成「More」，
/// 识字体/设置被藏进去。改为只渲染当前页 + 自定义底部 TabBar
/// （6 项全显）。6 页常驻会让全部 onAppear 在启动时执行、字体库
/// 每行同步读大字体，直接闪退/卡顿。关键状态（预览参数、识别
/// 结果、搜索词）上提到 AppState，切 Tab 不丢。
struct ContentView: View {
    @EnvironmentObject var themeStore: ThemeStore
    @EnvironmentObject var appState: AppState
    @Environment(\.colorScheme) var colorScheme

    private struct TabItem {
        let title: String
        let symbol: String
    }

    private let tabs: [TabItem] = [
        TabItem(title: "首页", symbol: "house"),
        TabItem(title: "字体库", symbol: "books.vertical"),
        TabItem(title: "预览", symbol: "eye"),
        TabItem(title: "转换", symbol: "arrow.left.arrow.right"),
        TabItem(title: "识字体", symbol: "text.magnifyingglass"),
        TabItem(title: "设置", symbol: "gearshape"),
    ]

    var body: some View {
        let theme = themeStore.current(colorScheme: colorScheme)
        Group {
            switch appState.selectedTab {
            case 1: LibraryView(theme: theme, selectedTab: $appState.selectedTab)
            case 2: PreviewView(theme: theme, selectedTab: $appState.selectedTab)
            case 3: ConvertView(theme: theme)
            case 4: RecognizeView(theme: theme)
            case 5: SettingsView(theme: theme)
            default: HomeView(theme: theme, selectedTab: $appState.selectedTab)
            }
        }
        .background(theme.bg)
        .tint(theme.accent)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            tabBar(theme: theme)
        }
    }

    /// 自定义底部 TabBar：6 项全显，小图标 + 小字，主题色选中态，
    /// 背景延伸到屏幕底边（安全区适配）。
    private func tabBar(theme: AppTheme) -> some View {
        HStack(spacing: 0) {
            ForEach(Array(tabs.enumerated()), id: \.offset) { index, tab in
                let selected = appState.selectedTab == index
                Button {
                    appState.selectedTab = index
                } label: {
                    VStack(spacing: 2) {
                        Image(systemName: tab.symbol)
                            .font(.system(size: 19, weight: selected ? .semibold : .regular))
                        Text(tab.title)
                            .font(.system(size: 10, weight: selected ? .semibold : .regular))
                    }
                    .foregroundStyle(selected ? theme.accent : theme.muted)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 5)
                    .background(
                        selected ? theme.accent.opacity(0.12) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tab.title)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(.horizontal, 6)
        .padding(.top, 6)
        .padding(.bottom, 4)
        .background(
            theme.surface
                .overlay(alignment: .top) {
                    Rectangle().fill(theme.line).frame(height: 0.6)
                }
                .ignoresSafeArea(.container, edges: .bottom)
        )
    }
}
