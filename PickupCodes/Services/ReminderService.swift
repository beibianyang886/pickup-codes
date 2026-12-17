import ActivityKit
import Foundation
import UserNotifications
import WidgetKit

/// 超时提醒 + 小组件快照同步。
///
/// 数据变化时由根视图（ContentView）统一调用 `sync(codes:)`，
/// 覆盖所有入口（手动添加、剪贴板导入、快捷指令导入、标记已取、
/// 删除、备份导入），不用在每个操作点单独挂钩。
///
/// 提醒规则：待取件码添加满 24 小时推一次、满 48 小时再推一次；
/// 已取 / 删除后对应通知在下一次 sync 时被清掉。
/// 通知标识带取件码 uuid，重排时先清本 App 的旧提醒再按现状重建，
/// 触发时间是绝对时间，重建不会让提醒延后。
enum ReminderService {

    /// 关于页开关（默认开）
    static let enabledKey = "reminder.timeoutEnabled"
    static var isEnabled: Bool {
        UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true
    }

    private static let identifierPrefix = "pickup-timeout-"
    /// 提醒档位（小时）
    private static let thresholds = [24, 48]

    /// 首次开启时请求通知授权（已授权 / 已拒绝时系统不再弹窗）。
    static func requestAuthorizationIfNeeded() {
        guard isEnabled else { return }
        UNUserNotificationCenter.current()
            .requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    /// 上次全量同步签名：数据没变（每次回前台）不重复
    /// 写快照/刷小组件/删建全部通知，避免回前台瞬间卡顿。
    private static var lastSyncSignature: Int?

    /// 数据变化后全量同步：重排超时提醒 + 写小组件快照并刷新。
    static func sync(codes: [PickupCode]) {
        var hasher = Hasher()
        hasher.combine(isEnabled)
        for item in codes {
            hasher.combine(item.uuid)
            hasher.combine(item.code)
            hasher.combine(item.station)
            hasher.combine(item.isPickedUp)
            hasher.combine(item.createdAt)
        }
        let signature = hasher.finalize()
        guard signature != lastSyncSignature else { return }
        lastSyncSignature = signature
        syncWidgetSnapshot(codes: codes)
        syncNotifications(codes: codes)
        syncLiveActivity(codes: codes)
    }

    // MARK: - 灵动岛 Live Activity

    /// 上次推送的活动状态签名，相同则不重复 update，避免频繁刷新。
    /// 用字符串签名而非 ContentState，避免 iOS 16.0 引用 16.1 类型。
    private static var lastActivitySignature: String?

    /// 有待取件时启动 / 更新 Live Activity（灵动岛 + 锁屏，iOS 16.1+），
    /// 全部取完自动结束。开关关闭时同样结束；iOS 16.0 直接跳过。
    private static func syncLiveActivity(codes: [PickupCode]) {
        guard #available(iOS 16.2, *) else { return }
        let pending = codes.filter { !$0.isPickedUp }
            .sorted { $0.createdAt > $1.createdAt }
        guard isEnabled, let nearest = pending.first,
              let oldest = pending.last else {
            lastActivitySignature = nil
            Task {
                for activity in Activity<PickupActivityAttributes>.activities {
                    await activity.end(nil, dismissalPolicy: .immediate)
                }
            }
            return
        }
        let state = PickupActivityAttributes.ContentState(
            pendingCount: pending.count,
            nearestCode: nearest.code,
            nearestStation: nearest.station,
            oldestCreatedAt: oldest.createdAt,
            hasOverdue: Date().timeIntervalSince(oldest.createdAt) > 24 * 3600)
        let signature = "\(state.pendingCount)|\(state.nearestCode)"
            + "|\(state.nearestStation)"
            + "|\(state.oldestCreatedAt.timeIntervalSince1970)"
            + "|\(state.hasOverdue)"
        guard signature != lastActivitySignature else { return }
        lastActivitySignature = signature
        Task {
            let content = ActivityContent(state: state, staleDate: nil)
            if let activity = Activity<PickupActivityAttributes>.activities.first {
                await activity.update(content)
            } else if ActivityAuthorizationInfo().areActivitiesEnabled {
                _ = try? Activity.request(
                    attributes: PickupActivityAttributes(),
                    content: content)
            }
        }
    }

    // MARK: - 小组件快照

    private static func syncWidgetSnapshot(codes: [PickupCode]) {
        let pending = codes.filter { !$0.isPickedUp }
            .sorted { $0.createdAt > $1.createdAt }
        let snapshot = WidgetSnapshot(
            pendingCount: pending.count,
            items: pending.prefix(12).map {
                WidgetPickupItem(id: $0.uuid.uuidString,
                                 code: $0.code,
                                 station: $0.station,
                                 carrier: $0.carrier,
                                 platform: $0.platformRaw,
                                 createdAt: $0.createdAt)
            },
            updatedAt: Date())
        let ok = snapshot.save()
        // 诊断状态存本机，关于页展示：签名后 App Group 被剥离时这里为 false
        UserDefaults.standard.set(ok, forKey: "widget.appGroupWritable")
        // 只刷本小组件，不 reloadAll（重复刷新无意义）
        WidgetCenter.shared.reloadTimelines(ofKind: "PickupCodesWidget")
    }

    // MARK: - 超时提醒

    private static func syncNotifications(codes: [PickupCode]) {
        let center = UNUserNotificationCenter.current()
        center.getPendingNotificationRequests { requests in
            let staleIDs = requests.map(\.identifier)
                .filter { $0.hasPrefix(identifierPrefix) }
            center.removePendingNotificationRequests(withIdentifiers: staleIDs)

            guard isEnabled else { return }
            let now = Date()
            for item in codes where !item.isPickedUp {
                for hours in thresholds {
                    let fireDate = item.createdAt
                        .addingTimeInterval(TimeInterval(hours) * 3600)
                    // 已过期的档位不再补推（避免导入旧数据时连环弹窗）
                    guard fireDate > now else { continue }
                    let content = UNMutableNotificationContent()
                    content.title = hours >= 48
                        ? "取件码已放 2 天，别忘了取"
                        : "取件码已放 1 天，记得去取"
                    var body = "取件码 \(item.code)"
                    if !item.station.isEmpty { body += "，在\(item.station)" }
                    if !item.carrier.isEmpty { body += "（\(item.carrier)）" }
                    body += hours >= 48
                        ? "。放太久可能被退回或收保管费。"
                        : "。"
                    content.body = body
                    content.sound = .default
                    let components = Calendar.current.dateComponents(
                        [.year, .month, .day, .hour, .minute, .second],
                        from: fireDate)
                    let trigger = UNCalendarNotificationTrigger(
                        dateMatching: components, repeats: false)
                    let request = UNNotificationRequest(
                        identifier: identifierPrefix
                            + item.uuid.uuidString + "-\(hours)h",
                        content: content,
                        trigger: trigger)
                    center.add(request)
                }
            }
        }
    }
}
