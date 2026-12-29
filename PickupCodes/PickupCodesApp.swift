import SwiftUI
import UIKit

@main
struct PickupCodesApp: App {
    // 与快捷指令后台导入共用同一 Store 实例
    @StateObject private var store = PickupStore.shared

    init() {
        // 身份码常驻大图已下掉（平台身份码自动刷新、截图保存无意义）：
        // 清理旧版导入的身份码截图，不留残留数据。
        if let support = FileManager.default.urls(
            for: .applicationSupportDirectory, in: .userDomainMask).first {
            try? FileManager.default.removeItem(
                at: support.appendingPathComponent("PickupCodes/IdentityCodes", isDirectory: true))
        }
        // 去掉导航栏默认分割线（shadow），顶部改用渐变透明边缘：
        // iOS 26 由系统 scroll edge 玻璃渐变接管，
        // 低版本由 ScrollEdgeFadeModifier 的渐变遮罩实现。
        let appearance = UINavigationBarAppearance()
        appearance.configureWithTransparentBackground()
        appearance.shadowColor = .clear
        appearance.shadowImage = UIImage()
        UINavigationBar.appearance().standardAppearance = appearance
        UINavigationBar.appearance().scrollEdgeAppearance = appearance
        UINavigationBar.appearance().compactAppearance = appearance
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(store)
        }
    }
}
