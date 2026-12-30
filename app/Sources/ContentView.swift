import SwiftUI

/// 合并后主界面：首页 / 字体库 / 预览 / 转换 / 识字体 / 设置。
/// 6 主题贯穿全部页面（theme 传入各页 + 底栏选中态）。
///
/// 不用系统 TabView：6 个 Tab 会被 iOS 折叠成「More」，
/// 识字体/设置被藏进去。改为 ZStack 常驻全部页面 + 自定义底部
/// TabBar（6 项小图标+小字全显），切 Tab 只切换可见性，
/// 页面状态（预览参数、识别结果、滚动位置）不重置。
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
        ZStack {
            page(0) { HomeView(theme: theme, selectedTab: $appState.selectedTab) }
            page(1) { LibraryView(theme: theme, selectedTab: $appState.selectedTab) }
            page(2) { PreviewView(theme: theme, selectedTab: $appState.selectedTab) }
            page(3) { ConvertView(theme: theme) }
            page(4) { RecognizeView(theme: theme) }
            page(5) { SettingsView(theme: theme) }
        }
        .background(theme.bg)
        .tint(theme.accent)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            tabBar(theme: theme)
        }
    }

    /// 页面常驻层级、只切换可见性：状态保留，切 Tab 不重置。
    private func page<Content: View>(_ index: Int,
                                     @ViewBuilder content: () -> Content) -> some View {
        let active = appState.selectedTab == index
        return content()
            .opacity(active ? 1 : 0)
            .allowsHitTesting(active)
            .accessibilityHidden(!active)
            .zIndex(active ? 1 : 0)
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
