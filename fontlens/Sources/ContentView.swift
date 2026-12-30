import SwiftUI

struct ContentView: View {
    @State private var tab = 0

    var body: some View {
        TabView(selection: $tab) {
            LibraryView(goPreview: { tab = 1 })
                .tabItem { Label("字体库", systemImage: "textformat") }
                .tag(0)
            PreviewView()
                .tabItem { Label("预览", systemImage: "eye") }
                .tag(1)
            RecognizeView()
                .tabItem { Label("识字体", systemImage: "camera.viewfinder") }
                .tag(2)
        }
    }
}
