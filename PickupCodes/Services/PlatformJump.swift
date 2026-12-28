import Foundation
#if canImport(UIKit)
import UIKit
#endif

/// 各平台取件码页跳转
///
/// Scheme 核实情况（2026-12-17 查公开资料）：
/// - 拼多多：Chris 提供的取件码页 scheme，原样使用。
/// - 菜鸟：cainiao://desktop/station_code 为公开收集的「打开身份码」scheme。
/// - 淘宝：taobao://...authCode.html 为公开收集的「取件身份码」scheme。
/// - 京东：openapp.jdmobile:// 为京东 App scheme（多来源一致），
///   virtual?params= 跳 H5 订单页的写法来自公开的京东唤起协议，
///   取件码直达页未核实，跳不到时会打开京东 App。
/// - 抖音：snssdk1128:// 为抖音 App scheme（多来源一致），
///   订单/取件码直达页未核实，使用「我的」页 snssdk1128://user/profile。
enum PlatformJump {

    struct Target: Identifiable {
        let id: String
        let name: String
        let subtitle: String
        let iconName: String
        /// 首选跳转 URL（App scheme）
        let appURL: String
        /// 备选跳转 URL（首选失败时尝试，如另一个 App）
        let fallbackAppURL: String?
        /// 网页回退地址（没装 App 时）
        let webURL: String
        let verified: Bool
    }

    static let targets: [Target] = [
        Target(
            id: "pinduoduo",
            name: "拼多多取件码",
            subtitle: "直达拼多多取件码页",
            iconName: "bag.fill",
            appURL: "pinduoduo://com.xunmeng.pinduoduo/mdkd/package?tab=ID_CODE&entry_source=11",
            fallbackAppURL: nil,
            webURL: "https://mobile.yangkeduo.com/",
            verified: true
        ),
        Target(
            id: "cainiao",
            name: "菜鸟身份码",
            subtitle: "菜鸟驿站出库身份码",
            iconName: "shippingbox.fill",
            appURL: "cainiao://desktop/station_code",
            fallbackAppURL: "taobao://m.taobao.com/tbopen/index.html?h5Url=https://market.m.taobao.com/app/cn-yz/multi-activity/authCode.html",
            webURL: "https://www.cainiao.com/",
            verified: true
        ),
        Target(
            id: "taobao",
            name: "淘宝取件身份码",
            subtitle: "淘宝内打开取件身份码",
            iconName: "tag.fill",
            appURL: "taobao://m.taobao.com/tbopen/index.html?h5Url=https://market.m.taobao.com/app/cn-yz/multi-activity/authCode.html",
            fallbackAppURL: "cainiao://desktop/station_code",
            webURL: "https://m.taobao.com/",
            verified: true
        ),
        Target(
            id: "jd",
            name: "京东订单",
            subtitle: "打开京东查看订单物流",
            iconName: "cart.fill",
            // 京东唤起协议：virtual?params={category:jump, des:m, url:H5地址}
            appURL: "openapp.jdmobile://virtual?params=%7B%22category%22%3A%22jump%22%2C%22des%22%3A%22m%22%2C%22url%22%3A%22https%3A%2F%2Fwqs.jd.com%2Forder%2Forderlist_merge.shtml%22%7D",
            fallbackAppURL: "openapp.jdmobile://",
            webURL: "https://wqs.jd.com/order/orderlist_merge.shtml",
            verified: false
        ),
        Target(
            id: "douyin",
            name: "抖音订单",
            subtitle: "打开抖音「我的」找订单",
            iconName: "music.note",
            appURL: "snssdk1128://user/profile",
            fallbackAppURL: "snssdk1128://",
            webURL: "https://www.douyin.com/",
            verified: false
        )
    ]

    /// 身份码刷新跳转：身份码是用户导入的截图、不会自动刷新，
    /// 过期后跳回平台身份码页重新截图。淘宝用 App 内已有
    /// authCode 身份码入口，跳不过去兜底打开淘宝 App；
    /// 拼多多用原取件码 scheme（不改），兜底打开拼多多 App。
    static func identityRefreshTarget(_ platformID: String) -> Target? {
        switch platformID {
        case "taobao":
            return Target(
                id: "taobao-identity-refresh",
                name: "去淘宝刷新",
                subtitle: "淘宝内打开取件身份码",
                iconName: "tag.fill",
                appURL: "taobao://m.taobao.com/tbopen/index.html?h5Url=https://market.m.taobao.com/app/cn-yz/multi-activity/authCode.html",
                fallbackAppURL: "taobao://",
                webURL: "https://m.taobao.com/",
                verified: true)
        case "pinduoduo":
            return Target(
                id: "pinduoduo-identity-refresh",
                name: "去拼多多刷新",
                subtitle: "直达拼多多取件码页",
                iconName: "bag.fill",
                appURL: "pinduoduo://com.xunmeng.pinduoduo/mdkd/package?tab=ID_CODE&entry_source=11",
                fallbackAppURL: "pinduoduo://",
                webURL: "https://mobile.yangkeduo.com/",
                verified: true)
        default:
            return nil
        }
    }

    /// 身份码截图已导入天数（按自然日，导入当天为 0）。
    static func identityAgeDays(importedAt: Date, now: Date = Date(),
                                calendar: Calendar = .current) -> Int {
        let days = calendar.dateComponents(
            [.day], from: calendar.startOfDay(for: importedAt),
            to: calendar.startOfDay(for: now)).day ?? 0
        return max(0, days)
    }

    /// 导入超过 7 天的过期提醒文案，未超期返回 nil。
    static func identityStaleWarning(importedAt: Date, now: Date = Date(),
                                     calendar: Calendar = .current) -> String? {
        let days = identityAgeDays(importedAt: importedAt, now: now, calendar: calendar)
        guard days > 7 else { return nil }
        return "已导入 \(days) 天，身份码可能过期，建议刷新"
    }

    // MARK: - 入口开关与排序（用户自定义，存 UserDefaults）

    private static let orderKey = "platformJump.order"
    private static let hiddenKey = "platformJump.hidden"

    static var orderedTargets: [Target] {
        let order = UserDefaults.standard.stringArray(forKey: orderKey) ?? []
        let sorted = targets.sorted {
            (order.firstIndex(of: $0.id) ?? Int.max) < (order.firstIndex(of: $1.id) ?? Int.max)
        }
        return sorted
    }

    static var visibleTargets: [Target] {
        let hidden = Set(UserDefaults.standard.stringArray(forKey: hiddenKey) ?? [])
        return orderedTargets.filter { !hidden.contains($0.id) }
    }

    static func saveOrder(_ ids: [String]) {
        UserDefaults.standard.set(ids, forKey: orderKey)
    }

    static func setHidden(_ id: String, _ hidden: Bool) {
        var set = Set(UserDefaults.standard.stringArray(forKey: hiddenKey) ?? [])
        if hidden { set.insert(id) } else { set.remove(id) }
        UserDefaults.standard.set(Array(set), forKey: hiddenKey)
    }

    static func isHidden(_ id: String) -> Bool {
        (UserDefaults.standard.stringArray(forKey: hiddenKey) ?? []).contains(id)
    }

    enum Destination: Equatable { case app, fallback, web, failed }

    @MainActor
    static func resolve(_ target: Target, attempt: (URL) async -> Bool) async -> Destination {
        if let url = URL(string: target.appURL), await attempt(url) { return .app }
        if let fallback = target.fallbackAppURL, let url = URL(string: fallback),
           await attempt(url) { return .fallback }
        if let url = URL(string: target.webURL), await attempt(url) { return .web }
        return .failed
    }

    #if canImport(UIKit)
    @MainActor
    static func open(_ target: Target) async -> Destination {
        await resolve(target) { url in
            guard url.scheme == "https" || UIApplication.shared.canOpenURL(url) else { return false }
            return await UIApplication.shared.open(url, options: [:])
        }
    }

    /// 对应 App 是否已安装（依赖 Info.plist 的 LSApplicationQueriesSchemes）
    static func isInstalled(_ target: Target) -> Bool {
        guard let url = URL(string: target.appURL) else { return false }
        return UIApplication.shared.canOpenURL(url)
    }
    #endif
}
