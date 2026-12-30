import SwiftUI

@main
struct iFontApp: App {
    @StateObject private var themeStore = ThemeStore()
    @StateObject private var appState = AppState()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(themeStore)
                .environmentObject(appState)
                .onOpenURL { url in
                    // 从“文件”等 App 以 iFont 打开字体文件时导入字体库
                    let ext = url.pathExtension.lowercased()
                    if ["ttf", "otf", "ttc", "otc"].contains(ext) {
                        appState.importFont(from: url)
                    }
                }
        }
    }
}
