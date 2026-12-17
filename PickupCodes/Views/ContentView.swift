import SwiftUI

struct ContentView: View {
    var body: some View {
        TabView {
            PickupCodeListView()
                .tabItem {
                    Label("取件码", systemImage: "qrcode")
                }
            PlatformJumpView()
                .tabItem {
                    Label("平台取件", systemImage: "arrow.up.forward.app")
                }
        }
    }
}
