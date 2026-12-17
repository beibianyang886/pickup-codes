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
        check("档位唯一", Set(plan.map(\.id)).count == plan.count)
        check("只排未来提醒", plan.allSatisfy { $0.date > now })
        check("容量不足优先最近", PickupReminder.plan(items, now: now, limit: 1).first?.item == east)
        check("零容量", PickupReminder.plan(items, now: now, limit: 0).isEmpty)
        check("恢复待取不补发旧提醒", PickupReminder.plan([other], now: now, limit: 64).isEmpty)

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
        print("\(checks) 项列表、提醒、实时活动与备份检查通过")
    }
}
