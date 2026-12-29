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
        // 驿站关门提醒：下一次提醒时刻（关门 - 提前量，已过顺延明天）
        func fire(_ close: Int, _ lead: Int, _ now: Date) -> Date? {
            StationClosingReminder.nextFireDate(closeMinute: close, leadMinutes: lead,
                                                now: now, calendar: clock)
        }
        check("关门前30分钟提醒", fire(21 * 60 + 30, 30, at(20, 0)) == at(21, 0))
        check("提前15分钟", fire(21 * 60 + 30, 15, at(20, 0)) == at(21, 15))
        check("提前60分钟", fire(21 * 60 + 30, 60, at(20, 0)) == at(20, 30))
        check("今天提醒时刻已过顺延明天", fire(21 * 60 + 30, 30, at(21, 5)) == at(21, 0, day: 2))
        check("恰在提醒时刻顺延明天", fire(21 * 60 + 30, 30, at(21, 0)) == at(21, 0, day: 2))
        check("凌晨关门提前30分钟为零点", fire(30, 30, at(23, 0)) == at(0, 0, day: 2))
        check("凌晨关门提前60分钟为前一晚", fire(30, 60, at(23, 0)) == at(23, 30))
        check("凌晨关门提醒已过顺延明天", fire(30, 60, at(23, 45)) == at(23, 30, day: 2))
        check("非法关门时刻不排", fire(1440, 30, at(20, 0)) == nil && fire(-1, 30, at(20, 0)) == nil)
        check("非法提前量不排", fire(21 * 60, -5, at(20, 0)) == nil && fire(21 * 60, 721, at(20, 0)) == nil)
        // 关门提醒计划：无待取 / 未设置不排，别名归一后对键
        var aliases = StationAliases()
        aliases.assign(["南门菜鸟"], to: "南门驿站")
        let southKey = StationHoursSettings.key(for: "南门菜鸟", aliases: aliases)
        check("别名归一键", southKey == PickupCode.normalizedStation("南门驿站"))
        let southHours = [southKey: StationHours(name: "南门驿站", closeMinute: 21 * 60 + 30, leadMinutes: 30)]
        let southCodes = [
            PickupCode(code: "1", station: "南门菜鸟", createdAt: now),
            PickupCode(code: "2", station: "南门驿站", createdAt: now),
            PickupCode(code: "3", station: "南门菜鸟", createdAt: now, isPickedUp: true),
            PickupCode(code: "4", station: "北门驿站", createdAt: now),
            PickupCode(code: "5", station: "", createdAt: now),
        ]
        let closing = StationClosingReminder.plan(
            southCodes, hours: southHours, aliases: aliases, now: at(20, 0), calendar: clock, limit: 64)
        check("关门计划只含已设且有待取的站", closing.count == 1 && closing[0].station == "南门驿站"
              && closing[0].count == 2 && closing[0].fireDate == at(21, 0)
              && closing[0].fireMinuteOfDay == 21 * 60)
        check("全部取完不排关门提醒", StationClosingReminder.plan(
            southCodes.map { var item = $0; item.isPickedUp = true; return item },
            hours: southHours, aliases: aliases, now: at(20, 0), calendar: clock, limit: 64).isEmpty)
        check("未设置营业时间不排", StationClosingReminder.plan(
            southCodes, hours: [:], aliases: aliases, now: at(20, 0), calendar: clock, limit: 64).isEmpty)
        check("名额为零不排", StationClosingReminder.plan(
            southCodes, hours: southHours, aliases: aliases, now: at(20, 0), calendar: clock, limit: 0).isEmpty)
        // 键规范化：全角/大小写/多余空白与待取件站名对得上
        let widthKey = StationHoursSettings.key(for: " Ａ站 ", aliases: StationAliases())
        let widthPlan = StationClosingReminder.plan(
            [PickupCode(code: "6", station: "a站", createdAt: now)],
            hours: [widthKey: StationHours(name: "A站", closeMinute: 22 * 60, leadMinutes: 30)],
            aliases: StationAliases(), now: at(20, 0), calendar: clock, limit: 64)
        check("站名键规范化匹配", widthPlan.count == 1 && widthPlan[0].fireDate == at(21, 30))
        // 多站计划按提醒时刻排序并受名额限制
        let twoStations = [
            PickupCode(code: "7", station: "早关门站", createdAt: now),
            PickupCode(code: "8", station: "晚关门站", createdAt: now),
        ]
        let twoHours = [
            StationHoursSettings.key(for: "早关门站", aliases: StationAliases()):
                StationHours(name: "早关门站", closeMinute: 20 * 60 + 30, leadMinutes: 30),
            StationHoursSettings.key(for: "晚关门站", aliases: StationAliases()):
                StationHours(name: "晚关门站", closeMinute: 22 * 60, leadMinutes: 30),
        ]
        let ordered = StationClosingReminder.plan(
            twoStations, hours: twoHours, aliases: StationAliases(),
            now: at(19, 0), calendar: clock, limit: 64)
        check("多站按提醒时刻排序", ordered.map(\.station) == ["早关门站", "晚关门站"])
        check("名额不足保留最近提醒", StationClosingReminder.plan(
            twoStations, hours: twoHours, aliases: StationAliases(),
            now: at(19, 0), calendar: clock, limit: 1).map(\.station) == ["早关门站"])
        // 设置列表数据源：待取驿站分组计数，排除已取与空站名
        let pendingList = StationClosingReminder.pendingStations(southCodes, aliases: aliases)
        check("待取驿站列表归一计数", pendingList.count == 2
              && pendingList[0].name == "南门驿站" && pendingList[0].count == 2
              && pendingList[1].name == "北门驿站" && pendingList[1].count == 1)
        // 营业时间表存取往返与清空
        let hoursDefaults = UserDefaults(suiteName: "stationHoursTests")!
        hoursDefaults.removePersistentDomain(forName: "stationHoursTests")
        StationHoursSettings.save(southHours, defaults: hoursDefaults)
        check("营业时间存取往返", StationHoursSettings.load(defaults: hoursDefaults) == southHours)
        StationHoursSettings.save([:], defaults: hoursDefaults)
        check("营业时间清空", StationHoursSettings.load(defaults: hoursDefaults).isEmpty)
        hoursDefaults.removePersistentDomain(forName: "stationHoursTests")
        // 柜号：旧 JSON 无 locker 容错解码、新字段往返、rawText 回填
        let legacyJSON = #"[{"uuid":"00000000-0000-0000-0000-000000000001","code":"123456","station":"东门丰巢快递柜","carrier":"","platformRaw":"短信","createdAt":"2026-01-01T00:00:00Z","isPickedUp":false,"note":"","rawText":"包裹已存入东门丰巢快递柜2号柜，取件码123456"}]"#
        let legacyDecoder = JSONDecoder()
        legacyDecoder.dateDecodingStrategy = .iso8601
        let legacy = try legacyDecoder.decode([PickupCode].self, from: Data(legacyJSON.utf8))
        check("旧JSON无locker解码为空", legacy.first?.locker == "")
        check("旧记录rawText回填柜号", legacy.first?.backfilledLocker().locker == "2号柜")
        let withLocker = PickupCode(code: "123456", station: "东门丰巢快递柜", locker: "1号柜",
                                    createdAt: now, rawText: "包裹在2号柜，取件码123456")
        check("已有柜号不被原文覆盖", withLocker.backfilledLocker().locker == "1号柜")
        check("原文无柜号不回填",
              PickupCode(code: "123456", rawText: "包裹已到东门菜鸟驿站，取件码123456").backfilledLocker().locker == "")
        let lockerData = try JSONEncoder().encode([withLocker])
        check("locker编码往返", try JSONDecoder().decode([PickupCode].self, from: lockerData).first?.locker == "1号柜")
        check("柜号可搜索", PickupResults([withLocker], query: "1号柜", status: .all, platform: nil).count == 1)
        check("柜号归一裸数字", LockerLabel.normalized("1") == "1号柜")
        check("柜号归一中文", LockerLabel.normalized("二号自助柜") == "2号柜")
        check("柜号归一缺失", LockerLabel.normalized(nil) == "" && LockerLabel.normalized("") == "")
        check("柜号归一垃圾丢弃", LockerLabel.normalized("东门柜") == "")
        check("柜台不提取柜号", LockerLabel.extract(from: "请到1号柜台取件") == "")
        check("柜号归一室内", LockerLabel.normalized("2号室内柜") == "2号室内柜"
              && LockerLabel.normalized("室内2号") == "2号室内柜"
              && LockerLabel.normalized("二号室外柜") == "2号室外柜")
        check("旧记录回填室内柜号",
              PickupCode(code: "321704", rawText: "请凭321704至春天大道2号室内兔喜快递柜取件")
                  .backfilledLocker().locker == "2号室内柜")
        // build-206 审计修复：分享分辨柜号、备份合并补另一柜、改别名关门提醒不消失
        let indoor = PickupCode(code: "321704", station: "春天大道兔喜快递柜",
                                locker: "2号室内柜", createdAt: now)
        let outdoor = PickupCode(code: "321704", station: "春天大道兔喜快递柜",
                                 locker: "2号室外柜", createdAt: now)
        let shareText = PickupShare([indoor, outdoor]).text
        check("分享文本分辨室内外柜", shareText.contains("2号室内柜  321704")
              && shareText.contains("2号室外柜  321704"))
        let lockerBackup = BackupService.decode(
            BackupService.exportData(codes: [indoor, outdoor])!)!
        check("备份合并补齐另一柜",
              BackupService.newRecords(from: lockerBackup, existing: [indoor]).map(\.locker)
                  == ["2号室外柜"])
        check("备份合并同柜仍去重",
              BackupService.newRecords(from: lockerBackup, existing: [indoor, outdoor]).isEmpty)
        var aliasAfter = StationAliases()
        let springCodes = [indoor, outdoor]
        let springHours = [
            PickupCode.normalizedStation("春天大道兔喜快递柜"):
                StationHours(name: "春天大道兔喜快递柜", closeMinute: 21 * 60 + 30, leadMinutes: 30)
        ]
        check("改别名前关门计划", StationClosingReminder.plan(
            springCodes, hours: springHours, aliases: aliasAfter,
            now: at(20, 0), calendar: clock, limit: 64).count == 1)
        aliasAfter.assign(["春天大道兔喜快递柜"], to: "家门口")
        let aliasPlan = StationClosingReminder.plan(
            springCodes, hours: springHours, aliases: aliasAfter,
            now: at(20, 0), calendar: clock, limit: 64)
        check("改别名后按原站名回退关门提醒", aliasPlan.count == 1
              && aliasPlan[0].station == "家门口" && aliasPlan[0].fireDate == at(21, 0))
        let migratedHours = StationHoursSettings.migrated(
            springHours, from: [PickupCode.normalizedStation("春天大道兔喜快递柜")],
            to: PickupCode.normalizedStation("家门口"), name: "家门口")
        check("营业时间随别名迁移", migratedHours.count == 1
              && migratedHours[PickupCode.normalizedStation("家门口")]?.name == "家门口"
              && StationClosingReminder.plan(
                    springCodes, hours: migratedHours, aliases: aliasAfter,
                    now: at(20, 0), calendar: clock, limit: 64).count == 1)
        print("\(checks) 项列表、提醒、实时活动与备份检查通过")
    }
}
