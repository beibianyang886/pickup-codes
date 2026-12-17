import SwiftUI

struct ContentView: View {
    @State private var selection = 0

    var body: some View {
        // iOS 26 上系统 Tab 栏自动采用液态玻璃悬浮样式；
        // 低版本为常规 Tab 栏。切换带弹性动画与轻触感。
        TabView(selection: $selection) {
            PickupCodeListView()
                .tabItem {
                    Label("取件码", systemImage: "qrcode")
                }
                .tag(0)
            PlatformJumpView()
                .tabItem {
                    Label("平台取件", systemImage: "arrow.up.forward.app")
                }
                .tag(1)
        }
        .tint(.blue)
        .animation(.pickupSpring, value: selection)
        .sensoryFeedback(.selection, trigger: selection)
    }
}
