import Foundation

@main
enum PickupRecordsTests {
    static func main() throws {
        var checks = 0
        func check(_ name: String, _ condition: Bool) {
            precondition(condition, name)
            checks += 1
        }
        let now = Date(timeIntervalSince1970: 1_800_000_000.75)
        let hour: TimeInterval = 3600
        var clock = Calendar(identifier: .gregorian)
        clock.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        func at(_ hour: Int, _ minute: Int, day: Int = 1) -> Date {
            clock.date(from: DateComponents(year: 2026, month: 1, day: day, hour: hour, minute: minute))!
        }
        let evening = ActivityWindow(start: 1050, end: 1320)
        check("时段开始前", !evening.contains(at(17, 29), calendar: clock))
        check("开始时刻包含在内", evening.contains(at(17, 30), calendar: clock))
        check("结束时刻不包含在内", !evening.contains(at(22, 0), calendar: clock))
        check("时段内下一次更新", evening.nextBoundary(after: at(17, 30), calendar: clock) == at(22, 0))
        check("结束后等次日", evening.nextBoundary(after: at(22, 0), calendar: clock) == at(17, 30, day: 2))
        let overnight = ActivityWindow(start: 1320, end: 90)
        check("跨午夜仍显示", overnight.contains(at(0, 30), calendar: clock))
        check("跨午夜按次日结束", overnight.nextBoundary(after: at(23, 30), calendar: clock) == at(1, 30, day: 2))
        check("凌晨结束后等待当晚", overnight.nextBoundary(after: at(1, 30), calendar: clock) == at(22, 0))
        let empty = ActivityWindow(start: 360, end: 360)
        check("起止相同不显示也不唤醒", !empty.contains(now) && empty.nextBoundary(after: now) == nil)
        let sms = PickupCode(code: "0000", createdAt: now)
        let east = PickupCode(code: "A-1-7788", station: "东门", carrier: "圆通",
                              platform: .jd, createdAt: now - 3 * hour, note: "衣服", rawText: "原文")
        let west = PickupCode(code: "123456", station: "西门", platform: .taobao, createdAt: now - 24 * hour)
        let other = PickupCode(code: "7777", station: "东门", createdAt: now - 49 * hour)
        let done = PickupCode(code: "9999", station: "东门", createdAt: now - 60 * hour,
                              isPickedUp: true, pickedUpAt: now)
        let items = [sms, east, west, other, done]
        func results(_ term: String = "", _ status: StatusFilter = .all,
                     _ platform: PickupPlatform? = nil) -> PickupResults {
            PickupResults(items, query: term, status: status, platform: platform)
        }
        let all = results()
        check("站点顺序及短信兜底", all.groups.map(\.station) == ["东门", "西门", "短信"])
        check("组内保留原有顺序", all.groups.first?.items == [east, other])
        check("全选包含已取", all.ids == Set(items.map(\.uuid)))
        check("筛选不选中隐藏记录", results("东门", .pending).ids == [east.uuid, other.uuid])
        check("状态和平台组合", results("", .done, .taobao).count == 0)
        check("全角搜索", results(" ａ－１ ").ids == [east.uuid])
        check("备注搜索", results("衣服").ids == [east.uuid])
        check("已取筛选", results("", .done).ids == [done.uuid])
        check("平台筛选", results("", .pending, .jd).ids == [east.uuid])
        check("空结果安全", results("北门").ids.isEmpty)

        let summary = PendingSummary(items.reversed())
        check("实时活动仅数待取", summary?.count == 4)
        check("显示最新取件码", summary?.newest == sms)
        check("等待从最早待取计算", summary?.oldest == other.createdAt)
        check("满 24 小时边界", PendingSummary([west])?.deadline == now)
        check("全部已取结束活动", PendingSummary([done]) == nil)
        let plan = PickupReminder.plan(items, now: now, limit: 64)
        check("跳过过期档位和已取", plan.map(\.hours) == [24, 24, 48, 48, 48])
        var firstDay = sms
        var secondDay = west
        firstDay.uuid = UUID(uuidString: "FFFFFFFF-FFFF-FFFF-FFFF-FFFFFFFFFFFF")!
        secondDay.uuid = UUID(uuidString: "00000000-0000-0000-0000-000000000000")!
        check("同时到期按档位排序", PickupReminder.plan([secondDay, firstDay], now: now, limit: 1).first?.hours == 24)
        check("档位唯一", Set(plan.map(\.id)).count == plan.count)
        check("只排未来提醒", plan.allSatisfy { $0.date > now })
        check("容量不足优先最近", PickupReminder.plan(items, now: now, limit: 1).first?.item == east)
        check("零容量", PickupReminder.plan(items, now: now, limit: 0).isEmpty)
        check("恢复待取不补发旧提醒", PickupReminder.plan([other], now: now, limit: 64).isEmpty)

        check("最近四件顺序", summary?.recent.map(\.uuid) == [sms, east, west, other].map(\.uuid))
        let bulk = (0..<40).map { PickupCode(code: String(1000 + $0), station: "东门", createdAt: now - Double($0)) }
        let merged = PickupReminder.plan(bulk, now: now, limit: 64, merge: true)
        check("40 件两次提醒均覆盖", merged.map(\.count) == [40, 40])
        check("同站按最晚时间通知", merged.first?.date == now + 24 * hour)
        var snoozed = east
        snoozed.snoozedUntil = now + hour
        let extra = PickupReminder.plan([snoozed], now: now, limit: 64)
        check("稍后提醒", extra.first?.date == snoozed.snoozedUntil && extra.count == 3)
        snoozed.isPickedUp = true
        check("已取取消稍后提醒", PickupReminder.plan([snoozed], now: now, limit: 64).isEmpty)
        let timed = PickupReminder.plan([east], now: now, limit: 64, minuteOfDay: 18 * 60)
        check("下班提醒", timed.count == 2 && timed.allSatisfy { Calendar.current.component(.hour, from:$0.date) == 18 })
        check("不早于原档位", timed[0].date >= east.createdAt + 24 * hour)
        let data = BackupService.exportData(codes: items)!
        var backup = BackupService.decode(data)!
        let restored = BackupService.newRecords(from: backup, existing: [])
        check("备份恢复保留标识", restored.map(\.uuid) == items.map(\.uuid))
        check("备份保留原文和状态", restored[1].rawText == "原文" && restored.last?.isPickedUp == true)
        check("重复导入不新增", BackupService.newRecords(from: backup, existing: items).isEmpty)
        backup.items[1].uuid = UUID().uuidString
        check("不同 UUID 同秒同码同站去重", BackupService.newRecords(from: backup, existing: items).isEmpty)
        backup.items[1].uuid = east.uuid.uuidString.lowercased()
        backup.items[1].station = "其他站"
        check("UUID 大小写归一", BackupService.newRecords(from: backup, existing: items).isEmpty)
        backup.items[1].uuid = "invalid"
        backup.items[2].code = " "
        backup.items.append(backup.items[0])
        check("跳过无效记录及文件内重复项", BackupService.newRecords(from: backup, existing: []).count == 3)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        backup.version = 2
        check("不导入未知版本", BackupService.decode(try encoder.encode(backup)) == nil)
        backup.version = 1
        backup.app = "其他应用"
        check("不导入其他应用文件", BackupService.decode(try encoder.encode(backup)) == nil)
        check("无效 JSON", BackupService.decode(Data("not JSON".utf8)) == nil)
        var archive = PickupArchive(items)
        archive.move([east.uuid, done.uuid], toTrash: true, now: now)
        let saved = try JSONEncoder().encode(archive.active + archive.deleted)
        archive = PickupArchive(try JSONDecoder().decode([PickupCode].self, from: saved), now: now)
        check("重载回收站", archive.deleted.count == 2 && archive.active.count == 3)
        archive.move([done.uuid], toTrash: false, now: now)
        check("恢复保留原取件状态", archive.active.last == done)
        check("30 天后从回收站移除", PickupArchive(archive.deleted, now: now + 31 * 86400).deleted.isEmpty)
        let twins = [PickupCode(code: "9999", createdAt: now), PickupCode(code: "9999", createdAt: now + 0.1)]
        let twinBackup = BackupService.decode(BackupService.exportData(codes: twins)!)!
        check("同秒不同 UUID 完整恢复", BackupService.newRecords(from: twinBackup, existing: []).count == 2)
        check("保留冲突", BackupService.newRecords(from: twinBackup, existing: [twins[0]], keepConflicts: true).count == 1)
        let redacted = BackupService.decode(BackupService.exportData(codes: [east], includeRawText: false)!)!
        check("导出不含短信", redacted.items.first?.rawText == "")
        // 全功能审计修复回归：搜索去连字符/多词、分组键防碰撞、空站合并
        let shelf = PickupCode(code: "8-2-3456", station: "东门菜鸟驿站", carrier: "中通", platform: .taobao, createdAt: now)
        check("搜索去连字符找货架码", PickupResults([shelf], query: "823456", status: .all, platform: nil).count == 1)
        check("搜索多词AND", PickupResults([shelf], query: "菜鸟 东门", status: .all, platform: nil).count == 1)
        let namedStation = PickupCode(code: "1111", station: "短信", createdAt: now)
        let noStation = PickupCode(code: "2222", station: "", createdAt: now)
        check("真驿站短信与短信组不碰撞", PickupResults([namedStation, noStation], query: "", status: .all, platform: nil).groups.count == 2)
        let emptyA = PickupCode(code: "3333", station: "", platform: .jd, createdAt: now - 25 * 3600)
        let emptyB = PickupCode(code: "4444", station: "", platform: .jd, createdAt: now - 25 * 3600 + 300)
        let mergedPlan = PickupReminder.plan([emptyA, emptyB], now: now, limit: 64, merge: true)
        check("空站名同平台合并提醒", mergedPlan.count == 1 && mergedPlan.first?.count == 2)
        let early = PickupCode(code: "1010", station: "菜鸟（东门店）", createdAt: now - 86400 + 60)
        let late = PickupCode(code: "2020", station: "菜鸟(东门店)", createdAt: now - 86400 + 360)
        let pendingGroup = PickupReminder.plan([early, late], now: now, limit: 64)[0]
        check("分组口径一致", pendingGroup.count == 2 && !pendingGroup.mixedStations)
        let held = Dictionary(uniqueKeysWithValues: pendingGroup.additionalIDs.map { ($0, pendingGroup.date) })
        let reopened = PickupReminder.plan([early, late], now: now + 120, limit: 64, pendingGroups: held)
        check("合并窗口中途打开", reopened.map(\.count) == [2, 2])
        let remaining = PickupReminder.plan([early], now: now + 120, limit: 64, pendingGroups: held)
        check("取走较晚的包裹仍提醒另一件", remaining.first?.date == pendingGroup.date)
        check("已送达不补发", PickupReminder.plan([early, late], now: now + 361, limit: 64, pendingGroups: held).count == 1)
        check("不同来源同名不合并", PickupReminder.plan([namedStation, noStation], now: now, limit: 64).count == 4)
        check("全角空格与换行搜索", PickupResults([shelf], query: "东门　中通\n８２３４５６", status: .all, platform: nil).count == 1)
        // 星标提醒：首次打开只提醒一次，标记后永不再弹
        let starDefaults = UserDefaults(suiteName: "starPromptTests")!
        starDefaults.removePersistentDomain(forName: "starPromptTests")
        check("星标提醒首次应弹", StarPrompt.shouldShow(defaults: starDefaults))
        StarPrompt.markShown(defaults: starDefaults)
        check("星标提醒只弹一次", !StarPrompt.shouldShow(defaults: starDefaults))
        starDefaults.removePersistentDomain(forName: "starPromptTests")
        print("\(checks) 项列表、提醒、实时活动与备份检查通过")
    }
}
