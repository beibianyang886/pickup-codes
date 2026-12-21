import ActivityKit
import Foundation

/// 主 App 与桌面小组件共享的待取件快照。
/// 本文件同时编进主 App 与 Widget extension 两个 target，
/// 数据经 App Group 的 UserDefaults 传递（JSON 编码）。
enum WidgetShared {
    static let appGroupID = "group.32d6c0f6743372d6.1"
    static let snapshotKey = "widget.pendingSnapshot"
    /// 隐私开关镜像：主 App 把 activity.hideCodes 同步到 App Group，
    /// 桌面小组件据此遮码，与灵动岛一致。
    static let hideCodesKey = "widget.hideCodes"
    static var hideCodes: Bool {
        defaults?.bool(forKey: hideCodesKey) ?? false
    }

    static var defaults: UserDefaults? {
        UserDefaults(suiteName: appGroupID)
    }

    /// 当前进程是否真的拿到了 App Group 权限。
    /// 注意：无 entitlement 时 suiteName 的写入/回读也可能成功
    /// （落到本进程私有容器），主 App 与小组件各写各的、互不可见，
    /// 所以不能只靠回读判断；共享容器 URL 为 nil 才是无权限的实据。
    static var isAppGroupAvailable: Bool {
        FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: appGroupID) != nil
    }
}

struct WidgetPickupItem: Codable, Identifiable {
    var id: String
    var code: String
    var station: String
    var carrier: String
    var platform: String
    var createdAt: Date
}

struct WidgetSnapshot: Codable {
    var pendingCount: Int
    var items: [WidgetPickupItem]
    var updatedAt: Date

    static let empty = WidgetSnapshot(pendingCount: 0, items: [],
                                      updatedAt: Date(timeIntervalSince1970: 0))

    static func load() -> WidgetSnapshot {
        guard let data = WidgetShared.defaults?.data(forKey: WidgetShared.snapshotKey),
              let snapshot = try? JSONDecoder().decode(WidgetSnapshot.self, from: data)
        else { return .empty }
        return snapshot
    }

    /// 写入 App Group 并立即落盘 + 回读校验；
    /// 返回 false 说明签名后 App Group entitlement 未生效
    /// （小组件读不到数据，关于页会显示诊断状态）。
    @discardableResult
    func save() -> Bool {
        guard WidgetShared.isAppGroupAvailable,
              let defaults = WidgetShared.defaults,
              let data = try? JSONEncoder().encode(self) else { return false }
        defaults.set(data, forKey: WidgetShared.snapshotKey)
        defaults.synchronize()
        return defaults.data(forKey: WidgetShared.snapshotKey) == data
    }
}


/// 灵动岛 / 锁屏 Live Activity 属性，主 App 与 Widget extension 共用。
/// Live Activity 需 iOS 16.1+；iOS 16.0 只用桌面小组件 + 超时推送。
@available(iOS 16.1, *)
struct PickupActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        /// 展开态/锁屏多条展示的单条取件码
        struct Item: Codable, Hashable {
            var code: String
            var station: String
        }
        /// 待取数量
        var pendingCount: Int
        /// 最近一条取件码
        var nearestCode: String
        var nearestStation: String
        /// 最近几条待取件（展开态最多展示 4 条，锁屏 3 条）
        var items: [Item]
        /// 最早一条待取件的添加时间（已等待时长由系统计时文本渲染）
        var oldestCreatedAt: Date
        /// 是否已有超过 24 小时的待取件
        var hasOverdue: Bool

        init(pendingCount: Int, nearestCode: String, nearestStation: String,
             items: [Item] = [], oldestCreatedAt: Date, hasOverdue: Bool) {
            self.pendingCount = pendingCount
            self.nearestCode = nearestCode
            self.nearestStation = nearestStation
            self.items = items
            self.oldestCreatedAt = oldestCreatedAt
            self.hasOverdue = hasOverdue
        }

        private enum CodingKeys: String, CodingKey {
            case pendingCount, nearestCode, nearestStation, items
            case oldestCreatedAt, hasOverdue
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            pendingCount = try c.decode(Int.self, forKey: .pendingCount)
            nearestCode = try c.decode(String.self, forKey: .nearestCode)
            nearestStation = try c.decode(String.self, forKey: .nearestStation)
            // 旧版活动状态没有 items 字段，默认空数组走单条兜底展示
            items = try c.decodeIfPresent([Item].self, forKey: .items) ?? []
            oldestCreatedAt = try c.decode(Date.self, forKey: .oldestCreatedAt)
            hasOverdue = try c.decode(Bool.self, forKey: .hasOverdue)
        }
    }
}

// MARK: - 小组件「已取」核销（iOS 17+ 交互小组件）

#if canImport(AppIntents)
import AppIntents
import WidgetKit

extension WidgetShared {
    static let pickedQueueKey = "widget.pickedQueue"

    /// 小组件点「已取」后把 id 写入 App Group 队列，主 App 回前台时应用到数据层。
    static func enqueuePicked(id: String) {
        guard let defaults else { return }
        var queue = defaults.stringArray(forKey: pickedQueueKey) ?? []
        if !queue.contains(id) { queue.append(id) }
        defaults.set(queue, forKey: pickedQueueKey)
        // 立刻从快照移除，小组件马上刷新
        var snapshot = WidgetSnapshot.load()
        let before = snapshot.items.count
        snapshot.items.removeAll { $0.id == id }
        // 快照里没有这条（已过期）时不扣数，避免待取计数漂移。
        if snapshot.items.count < before {
            snapshot.pendingCount = max(0, snapshot.pendingCount - 1)
        }
        snapshot.updatedAt = Date()
        _ = snapshot.save()
        WidgetCenter.shared.reloadAllTimelines()
    }

    /// 只读队列不清：主 App 落盘确认后再清，避免保存失败/进程被杀时核销丢失。
    static func peekPickedQueue() -> [String] {
        defaults?.stringArray(forKey: pickedQueueKey) ?? []
    }

    /// 落盘确认后只移除已应用的 id（期间新入队的保留）。
    static func clearPickedQueue(ids: Set<String>) {
        guard let defaults, !ids.isEmpty else { return }
        let remaining = (defaults.stringArray(forKey: pickedQueueKey) ?? [])
            .filter { !ids.contains($0) }
        if remaining.isEmpty {
            defaults.removeObject(forKey: pickedQueueKey)
        } else {
            defaults.set(remaining, forKey: pickedQueueKey)
        }
    }
}

@available(iOS 17.0, *)
struct MarkPickedIntent: AppIntent {
    static var title: LocalizedStringResource = "标记已取"
    @Parameter(title: "取件码 ID") var itemID: String
    init() { itemID = "" }
    init(itemID: String) { self.itemID = itemID }
    func perform() async throws -> some IntentResult {
        WidgetShared.enqueuePicked(id: itemID)
        return .result()
    }
}
#endif
