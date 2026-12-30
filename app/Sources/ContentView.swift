import SwiftUI

struct ContentView: View {
    @EnvironmentObject var themeStore: ThemeStore
    @Environment(\.colorScheme) var colorScheme

    var body: some View {
        let theme = themeStore.current(colorScheme: colorScheme)
        TabView {
            HomeView(theme: theme)
                .tabItem { Label("首页", systemImage: "house") }
            ConvertView(theme: theme)
                .tabItem { Label("转换", systemImage: "arrow.left.arrow.right") }
            SettingsView(theme: theme)
                .tabItem { Label("设置", systemImage: "gearshape") }
        }
        .tint(theme.accent)
        .background(theme.bg)
    }
}
