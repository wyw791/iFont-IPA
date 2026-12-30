import SwiftUI
import UIKit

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
                    handleOpenURL(url)
                }
        }
    }

    /// 从“文件”等 App 以 iFont 打开时按类型分发：
    /// 图片 -> 识字体页；字体/zip/文件夹 -> 统一字体库导入。
    private func handleOpenURL(_ url: URL) {
        let ext = url.pathExtension.lowercased()
        let imageExts = ["png", "jpg", "jpeg", "heic", "heif", "gif", "webp", "bmp", "tiff"]
        if imageExts.contains(ext) {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            if let data = try? Data(contentsOf: url),
               let image = UIImage(data: data) {
                appState.pendingScreenshot = image
                appState.selectedTab = 4
                return
            }
        }
        appState.importFiles([url])
        appState.selectedTab = 1
    }
}
