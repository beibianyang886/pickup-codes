import ActivityKit
import Foundation
import UIKit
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
/// 另有驿站关门提醒：逐站设置关门时间与提前量后，每天在
/// 关门前提前量时刻重复提醒（只要该站还有待取件，取完自动取消），
/// 纯逻辑见 BetaFeatures 的 StationClosingReminder。
/// 按通知标识增量同步，已排好的通知不因回到前台而重建。
@MainActor
enum ReminderService {

    /// 关于页开关（默认开）
    nonisolated static let mergeKey = "reminder.merge"
    nonisolated static let clockKey = "reminder.minuteOfDay"
    nonisolated static let activityPrivacyKey = "activity.hideCodes"
    nonisolated static let deadlineKey = "reminder.deadlineLead"
    nonisolated static let privacyKey = "reminder.private"
    nonisolated static let enabledKey = "reminder.timeoutEnabled"
    nonisolated static let activityWindowKey = "activity.windowEnabled"
    nonisolated static let activityWindowStartKey = "activity.windowStart"
    nonisolated static let activityWindowEndKey = "activity.windowEnd"

    /// 灵动岛定时时段：开启后仅在时段内常驻（默认 17:30-22:00，可跨午夜）。
    static var inActivityWindow: Bool {
        guard UserDefaults.standard.bool(forKey: activityWindowKey) else { return true }
        let start = UserDefaults.standard.object(forKey: activityWindowStartKey) as? Int ?? 17 * 60 + 30
        let end = UserDefaults.standard.object(forKey: activityWindowEndKey) as? Int ?? 22 * 60
        return ActivityWindow(start: start, end: end).contains(Date())
    }
    static var isEnabled: Bool {
        UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true
    }

    private static var activityTask: Task<Void, Never>?
    private static var notificationTask: Task<Void, Never>?
    private static var lastSyncSignature: Int?

    /// 数据变化后全量同步：重排超时提醒 + 写小组件快照并刷新。
    static func sync(codes: [PickupCode]) {
        #if !PICKUP_BETA
        var hasher = Hasher()
        hasher.combine(isEnabled)
        hasher.combine(UserDefaults.standard.bool(forKey: activityPrivacyKey))
        for item in codes {
            hasher.combine(item.uuid)
            hasher.combine(item.code)
            hasher.combine(item.station)
            hasher.combine(item.carrier)
            hasher.combine(item.platformRaw)
            hasher.combine(item.isPickedUp)
            hasher.combine(item.createdAt)
        }
        let signature = hasher.finalize()
        if signature != lastSyncSignature {
            if syncWidgetSnapshot(codes: codes) { lastSyncSignature = signature }
        } else {
            // 快照被外部扣错/清掉时自愈：回读比对，不一致强制重写。
            let pending = codes.filter { !$0.isPickedUp }
            let snapshot = WidgetSnapshot.load()
            if snapshot.pendingCount != pending.count
                || snapshot.items.map(\.id) != pending.sorted(by: { $0.createdAt > $1.createdAt })
                    .prefix(12).map({ $0.uuid.uuidString }) {
                _ = syncWidgetSnapshot(codes: codes)
            }
        }
        #endif

        // 独立串行处理两条更新链，通知授权弹窗不阻塞实时活动。
        let previousActivity = activityTask
        previousActivity?.cancel()
        activityTask = Task {
            await previousActivity?.value
            guard !Task.isCancelled, #available(iOS 16.1, *) else { return }
            await syncLiveActivity(codes: codes)
        }
        let previousNotifications = notificationTask
        previousNotifications?.cancel()
        notificationTask = Task {
            await previousNotifications?.value
            guard !Task.isCancelled else { return }
            await syncNotifications(codes: codes)
        }
    }

    /// 同步并等灵动岛 / 超时提醒两条链都跑完。
    /// 快捷指令后台导入（锁屏）用：动作返回后进程可能立刻被挂起，
    /// 必须等同步完成再返回；小组件快照在 sync 内已同步写完。
    /// 注：锁屏后台无法新启动 Live Activity（系统限制），
    /// 已有活动可更新；新活动会在下次打开 App 时启动。
    static func syncAndWait(codes: [PickupCode]) async {
        sync(codes: codes)
        await activityTask?.value
        await notificationTask?.value
    }

    // MARK: - 灵动岛 Live Activity

    @available(iOS 16.1, *)
    private static func syncLiveActivity(codes: [PickupCode]) async {
        let activities = Activity<PickupActivityAttributes>.activities
        let current = activities.first { activity in
            if #available(iOS 16.2, *), activity.activityState == .stale { return true }
            return activity.activityState == .active
        }
        let summary = (isEnabled && inActivityWindow) ? PendingSummary(codes) : nil
        for activity in activities where summary == nil || activity.id != current?.id {
            if #available(iOS 16.2, *) {
                await activity.end(nil, dismissalPolicy: .immediate)
            } else {
                await activity.end(using: nil, dismissalPolicy: .immediate)
            }
        }
        guard !Task.isCancelled, let summary, ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let hidden = UserDefaults.standard.bool(forKey: activityPrivacyKey)
        var state = PickupActivityAttributes.ContentState(
            pendingCount: summary.count,
            nearestCode: hidden ? "••••" : String(summary.newest.code.prefix(64)),
            nearestStation: hidden ? "" : String(summary.newest.station.prefix(100)),
            items: summary.recent.map {
                .init(code: hidden ? "••••" : String($0.code.prefix(64)),
                      station: hidden ? "" : String(($0.station.isEmpty ? $0.platformRaw : $0.station).prefix(100)))
            },
            oldestCreatedAt: summary.oldest,
            hasOverdue: Date() >= summary.deadline)
        // ActivityKit 的限制按字节计算，组合表情可能由多个码点组成。
        while ((try? JSONEncoder().encode(state).count) ?? Int.max) > 3800 {
            if state.items.count > 1 {
                state.items.removeLast()
            } else if !state.nearestStation.isEmpty || !state.items.isEmpty {
                state.items = []
                state.nearestStation = ""
            } else { return }
        }
        let attributes = PickupActivityAttributes()
        // 查询系统当前的活动，启动失败或活动过期后，下次回前台仍可重新尝试。
        if #available(iOS 16.2, *) {
            let content = ActivityContent(state: state, staleDate: state.hasOverdue ? nil : summary.deadline)
            if let current {
                if current.content.state != state || current.content.staleDate != content.staleDate {
                    await current.update(content)
                }
            } else {
                _ = try? Activity.request(attributes: attributes, content: content)
            }
        } else if let current {
            if current.contentState != state { await current.update(using: state) }
        } else {
            _ = try? Activity.request(attributes: attributes, contentState: state)
        }
    }

    // MARK: - 小组件快照

    @discardableResult
    private static func syncWidgetSnapshot(codes: [PickupCode]) -> Bool {
        let pending = codes.filter { !$0.isPickedUp }
            .sorted { $0.createdAt > $1.createdAt }
        let snapshot = WidgetSnapshot(
            pendingCount: pending.count,
            items: pending.prefix(12).map {
                WidgetPickupItem(id: $0.uuid.uuidString,
                                 code: String($0.code.prefix(64)),
                                 station: String($0.station.prefix(100)),
                                 carrier: String($0.carrier.prefix(32)),
                                 platform: $0.platformRaw,
                                 createdAt: $0.createdAt)
            },
            updatedAt: Date())
        // 隐私开关镜像到 App Group，桌面小组件据此遮码（与灵动岛一致）
        WidgetShared.defaults?.set(
            UserDefaults.standard.bool(forKey: activityPrivacyKey),
            forKey: WidgetShared.hideCodesKey)
        let ok = snapshot.save()
        // 诊断状态存本机，关于页展示：签名后 App Group 被剥离时这里为 false
        UserDefaults.standard.set(ok, forKey: "widget.appGroupWritable")
        // 只刷本小组件，不 reloadAll（重复刷新无意义）
        WidgetCenter.shared.reloadTimelines(ofKind: "PickupCodesWidget")
        return ok
    }

    // MARK: - 超时提醒

    private static func syncNotifications(codes: [PickupCode]) async {
        let center = UNUserNotificationCenter.current()
        // 驿站关门提醒计划（纯逻辑见 StationClosingReminder）：
        // 已设置营业时间且仍有待取件的驿站才进计划，取完即自动取消。
        // 不受「超时提醒与灵动岛」开关影响——逐站设置本身就是明确开启。
        let aliases = StationAliases.load()
        let closingAll = StationClosingReminder.plan(
            codes, hours: StationHoursSettings.load(), aliases: aliases,
            now: Date(), limit: Int.max)
        // 只在前台请求通知授权：锁屏后台导入时不弹、也不等授权结果，
        // 授权留到下次打开 App 时再请求。
        // 有待取件时才请求授权：首启零数据不无上下文弹窗。
        if ((isEnabled && codes.contains(where: { !$0.isPickedUp })) || !closingAll.isEmpty)
            && UIApplication.shared.applicationState == .active {
            let settings = await center.notificationSettings()
            if !Task.isCancelled && settings.authorizationStatus == .notDetermined {
                _ = try? await center.requestAuthorization(options: [.alert, .sound])
            }
        }
        guard !Task.isCancelled else { return }
        let requests = await center.pendingNotificationRequests()
        guard !Task.isCancelled else { return }
        let existing = Dictionary(uniqueKeysWithValues: requests
            .filter { $0.identifier.hasPrefix(PickupReminder.prefix) }
            .map { ($0.identifier, $0) })
        let existingClosing = Dictionary(uniqueKeysWithValues: requests
            .filter { $0.identifier.hasPrefix(StationClosingReminder.prefix) }
            .map { ($0.identifier, $0) })
        // 64 个待处理通知名额：关门提醒每天重复、件数随取件变化，
        // 先占名额，超时提醒用剩下的（其计划本身会按到期先后截断）。
        let otherCount = requests.count - existing.count - existingClosing.count
        let closingPlan = Array(closingAll.prefix(max(0, 64 - otherCount)))
        let available = 64 - otherCount - closingPlan.count
        let defaults = UserDefaults.standard
        let minute = defaults.object(forKey: clockKey) as? Int
        let merge = defaults.object(forKey: mergeKey) as? Bool ?? true
        let privateMode = defaults.bool(forKey: privacyKey)
        var pendingGroups: [String: Date] = [:]
        for request in existing.values {
            guard let ids = request.content.userInfo["members"] as? [String],
                  let trigger = request.trigger as? UNCalendarNotificationTrigger,
                  let scheduled = trigger.nextTriggerDate() else { continue }
            pendingGroups[request.identifier] = scheduled
            for id in ids { pendingGroups[id] = scheduled }
        }
        let noticeItems = aliases.names.isEmpty ? codes : codes.map(aliases.projected)
        let lead = defaults.object(forKey: deadlineKey) as? Int ?? 60
        let plan = isEnabled ? PickupReminder.plan(noticeItems, now: Date(), limit: available,
                                                    minuteOfDay: minute, merge: merge, deadlineMinutes: lead, pendingGroups: pendingGroups) : []
        let obsolete = Set(existing.keys).subtracting(plan.map(\.id))
            .union(Set(existingClosing.keys).subtracting(closingPlan.map(\.id)))
        if !obsolete.isEmpty {
            center.removePendingNotificationRequests(withIdentifiers: Array(obsolete))
        }
        // 已取/已删/关提醒后，清掉通知中心里对应的旧通知（不留取件码）。
        let delivered = await center.deliveredNotifications()
        guard !Task.isCancelled else { return }
        // 已送达的档位本来就不会出现在未来计划中。按仍待取的 UUID 判定，避免打开 App 就清空。
        let pending = Set(codes.lazy.filter { !$0.isPickedUp }.map(\.uuid))
        let staleDelivered = delivered.compactMap { notification -> String? in
            let request = notification.request
            let id = request.identifier
            // 关门提醒已送达的：该站取完 / 删设置 / 开隐私后清掉，
            // 仍在计划内的保留（明天同一时刻还会重复触发）。
            if id.hasPrefix(StationClosingReminder.prefix) {
                let privateNotice = request.content.userInfo["private"] as? Bool ?? false
                let alive = closingPlan.contains { $0.id == id }
                return !alive || (privateMode && !privateNotice) ? id : nil
            }
            guard id.hasPrefix(PickupReminder.prefix) else { return nil }
            let privateNotice = request.content.userInfo["private"] as? Bool ?? false
            let ids = [id] + (request.content.userInfo["members"] as? [String] ?? [])
            let valid = ids.allSatisfy { member in
                let raw = String(member.dropFirst(PickupReminder.prefix.count).prefix(36))
                guard let uuid = UUID(uuidString: raw) else { return false }
                return pending.contains(uuid)
            }
            return !isEnabled || !valid || (privateMode && !privateNotice) ? id : nil
        }
        if !staleDelivered.isEmpty {
            center.removeDeliveredNotifications(withIdentifiers: staleDelivered)
        }

        for reminder in plan {
            guard !Task.isCancelled else { return }
            let item = reminder.item
            let content = UNMutableNotificationContent()
            switch reminder.hours {
            case -1: content.title = "免费保管将在 \(lead) 分钟后结束"
            case -2: content.title = "免费保管已到期"
            case 0: content.title = "取件提醒"
            case 48: content.title = "包裹已满 48 小时"
            default: content.title = "包裹已满 24 小时"
            }
            if privateMode || reminder.mixedStations {
                content.body = "有 \(reminder.count) 件包裹待取，请打开取件通查看。"
            } else if reminder.count > 1 {
                let place = item.station.isEmpty
                    ? (item.platform == .other ? "短信" : item.platformRaw)
                    : item.station
                content.body = "\(place) 有 \(reminder.count) 件包裹待取。"
            } else {
                content.body = [item.station, item.carrier, "取件码 \(item.code)"]
                    .filter { !$0.isEmpty }.joined(separator: " · ")
            }
            content.sound = .default
            content.userInfo = ["members": reminder.additionalIDs, "private": privateMode]
            if let previous = existing[reminder.id],
               previous.content.userInfo["members"] as? [String] == reminder.additionalIDs,
               previous.content.userInfo["private"] as? Bool == privateMode,
               previous.content.title == content.title, previous.content.body == content.body,
               let trigger = previous.trigger as? UNCalendarNotificationTrigger,
               let scheduled = trigger.nextTriggerDate(),
               abs(scheduled.timeIntervalSince(reminder.date)) < 1 { continue }

            // 固定在创建后 24/48 小时，跨时区和夏令时也不改变等待时间。
            let calendar = Calendar(identifier: .gregorian)
            let components = calendar.dateComponents(in: TimeZone(secondsFromGMT: 0)!, from: reminder.date)
            let date = DateComponents(calendar: calendar, timeZone: components.timeZone,
                                      year: components.year, month: components.month, day: components.day,
                                      hour: components.hour, minute: components.minute, second: components.second)
            let trigger = UNCalendarNotificationTrigger(dateMatching: date, repeats: false)
            let request = UNNotificationRequest(identifier: reminder.id, content: content, trigger: trigger)
            try? await center.add(request)
        }

        // 驿站关门提醒：每天在「关门 - 提前量」重复触发。
        // 件数 / 站名变化时以同标识重加覆盖；无待取或删设置后
        // 已在上方 obsolete 清理中取消，不会再响。
        for closing in closingPlan {
            guard !Task.isCancelled else { return }
            let content = UNMutableNotificationContent()
            content.title = "驿站关门提醒"
            content.body = privateMode
                ? "有 \(closing.count) 件包裹待取，请打开取件通查看。"
                : "\(closing.station) \(closing.hours.closeText) 关门，还有 \(closing.count) 件待取。"
            content.sound = .default
            content.userInfo = ["stationKey": closing.key, "private": privateMode]
            let fireMinute = closing.fireMinuteOfDay
            if let previous = existingClosing[closing.id],
               previous.content.userInfo["private"] as? Bool == privateMode,
               previous.content.title == content.title, previous.content.body == content.body,
               let trigger = previous.trigger as? UNCalendarNotificationTrigger,
               trigger.repeats,
               trigger.dateComponents.hour == fireMinute / 60,
               trigger.dateComponents.minute == fireMinute % 60 { continue }
            let trigger = UNCalendarNotificationTrigger(
                dateMatching: DateComponents(hour: fireMinute / 60,
                                             minute: fireMinute % 60, second: 0),
                repeats: true)
            let request = UNNotificationRequest(identifier: closing.id, content: content, trigger: trigger)
            try? await center.add(request)
        }
    }
}
