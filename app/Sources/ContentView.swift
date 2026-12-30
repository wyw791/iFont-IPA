import SwiftUI

struct ContentView: View {
    @EnvironmentObject var themeStore: ThemeStore
    @Environment(\.colorScheme) var colorScheme
    @State private var selectedTab = 0

    var body: some View {
        let theme = themeStore.current(colorScheme: colorScheme)
        TabView(selection: $selectedTab) {
            HomeView(theme: theme, selectedTab: $selectedTab)
                .tabItem { Label("首页", systemImage: "house") }
                .tag(0)
            ConvertView(theme: theme)
                .tabItem { Label("转换", systemImage: "arrow.left.arrow.right") }
                .tag(1)
            SettingsView(theme: theme)
                .tabItem { Label("设置", systemImage: "gearshape") }
                .tag(2)
        }
        .tint(theme.accent)
        .background(theme.bg)
    }
}
