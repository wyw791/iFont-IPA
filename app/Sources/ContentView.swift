import SwiftUI

/// 合并后主界面：首页 / 字体库 / 预览 / 转换 / 识字体 / 设置。
/// 6 主题贯穿全部页面（theme 传入各页 + Tab tint）。
struct ContentView: View {
    @EnvironmentObject var themeStore: ThemeStore
    @EnvironmentObject var appState: AppState
    @Environment(\.colorScheme) var colorScheme

    var body: some View {
        let theme = themeStore.current(colorScheme: colorScheme)
        TabView(selection: $appState.selectedTab) {
            HomeView(theme: theme, selectedTab: $appState.selectedTab)
                .tabItem { Label("首页", systemImage: "house") }
                .tag(0)
            LibraryView(theme: theme, selectedTab: $appState.selectedTab)
                .tabItem { Label("字体库", systemImage: "books.vertical") }
                .tag(1)
            PreviewView(theme: theme, selectedTab: $appState.selectedTab)
                .tabItem { Label("预览", systemImage: "eye") }
                .tag(2)
            ConvertView(theme: theme)
                .tabItem { Label("转换", systemImage: "arrow.left.arrow.right") }
                .tag(3)
            RecognizeView(theme: theme)
                .tabItem { Label("识字体", systemImage: "text.magnifyingglass") }
                .tag(4)
            SettingsView(theme: theme)
                .tabItem { Label("设置", systemImage: "gearshape") }
                .tag(5)
        }
        .tint(theme.accent)
        .background(theme.bg)
    }
}
