import SwiftUI

@main
struct FontLensApp: App {
    @StateObject private var store = FontStore()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(store)
                .onOpenURL { url in
                    store.importFiles([url])
                }
        }
    }
}
