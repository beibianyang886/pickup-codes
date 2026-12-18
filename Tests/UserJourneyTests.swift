import Foundation

/// 所有读写都在模拟用户的独立目录内，平台及系统通知只记录调用，不发送。
@main
struct UserJourneyTests {
    @MainActor
    static func main() async throws {
        var checks = 0
        func check(_ condition: Bool, _ name: String) {
            precondition(condition, name)
            checks += 1
        }
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let preferences = UserDefaults.standard
        let keys = ["privacy.saveSMS", "autoImport.importedFingerprints"]
        let saved = keys.map { preferences.object(forKey: $0) }
        defer { for (key, value) in zip(keys, saved) { preferences.set(value, forKey: key) } }
        preferences.set(false, forKey: "privacy.saveSMS")
        preferences.removeObject(forKey: keys[1])
        var store = PickupStore(support: root)
        check(store.codes.isEmpty && store.readyToSync, "首次安装")
        var synced: [PickupCode] = []
        @MainActor func receive(_ message: String) async -> String {
            await AutoImport.importInBackground(text: message, store: store) { snapshot in
                precondition(store.readyToSync)
                synced = snapshot
            }
        }
        let sms = "【菜鸟驿站】您的中通快递已到【幸福路菜鸟驿站】，取件码：6-1-1024。"
        let another = sms.replacingOccurrences(of: "中通", with: "申通")
        check(await receive("【银行】验证码123456").contains("未识别"), "验证码拦截")
        check(await receive(sms).contains("已导入"), "后台首次入库")
        check(await receive(sms).contains("未重复"), "同一自动化重复触发")
        check(await receive(another).contains("同码"), "同码不同快递")
        check(store.codes.count == 2 && synced.count == 2, "存储和提醒同步")
        check(store.codes.allSatisfy { $0.rawText.isEmpty }, "关闭原文")
        check(await receive(sms + another).contains("未重复"), "不同快递重放")
        preferences.set(true, forKey: "privacy.saveSMS")
        let west = "【京东快递】包裹已到西门店，取件码为123456、234567。"
        let first = Task { @MainActor in await receive(west) }
        let again = Task { @MainActor in await receive(west) }
        _ = await (first.value, again.value)
        check(store.codes.count == 4, "并发到达只保存一份")
        check(store.codes.filter { $0.rawText == west }.count == 2, "开启原文")
        let link = URL(string: "pickupcodes://import?code=%20A888%20&station=West&carrier=JD&note=book")!
        let draft = AutoImport.parseImportURL(link)!.parsed
        check(draft.first?.code == "A888" && draft.first?.note == "book", "链接带备注")
        check(AutoImport.parseImportURL(URL(string: "pickupcodes://import?code=1%0A2")!)!.parsed.isEmpty, "控制字符")
        check(AutoImport.parseImportURL(URL(string: "https://example.com/")!) == nil, "无关链接")
        var corrected = draft[0]
        corrected.station = "西门店"
        corrected.platform = .jd
        AutoImport.insert([corrected], rawText: "", into: store)
        check(await store.waitForWrites(), "手工核对后提交")
        let filtered = PickupResults(store.codes, query: "西门 book", status: .pending, platform: .jd)
        check(filtered.count == 1, "多条件筛选")
        let id = filtered.groups[0].items[0].uuid
        store.update(id: id) { $0.snoozedUntil = Date().addingTimeInterval(1800) }
        check(PickupReminder.plan(store.codes, now: Date(), limit: 64).first?.hours == 0, "稍后提醒")
        store.markPickedUp(ids: filtered.ids)
        check(store.item(id: id)?.snoozedUntil == nil && store.codes.filter(\.isPickedUp).count == 1, "筛选组内全选")
        store.setPickedUp(id: id, pickedUp: false)
        let visible = PickupResults(store.codes, query: "", status: .pending, platform: nil)
        let east = visible.groups.first { $0.station == "幸福路菜鸟驿站" }!
        let batch = Set(east.items.map(\.uuid))
        store.markPickedUp(ids: batch)
        check(PendingSummary(store.codes)?.count == 3, "到站只完成本站")
        store.togglePickedUp(id: east.items[0].uuid)
        check(PendingSummary(store.codes)?.count == 4, "撤销上次取件")
        store.delete(ids: batch)
        check(await store.waitForWrites(), "误删落盘")
        let restart = PickupStore(support: root)
        check(restart.deleted.count == 2 && restart.codes.count == 3, "冷启动隔离回收站")
        restart.restore(ids: [east.items[0].uuid])
        restart.permanentlyDelete(ids: batch)
        check(await restart.waitForWrites(), "恢复一个并彻底删除另一个")
        let clean = PickupStore(support: root)
        check(clean.deleted.isEmpty && clean.codes.count == 4, "永久删除后重启")
        let exported = BackupService.exportData(codes: clean.codes, includeRawText: false)!
        let backup = BackupService.decode(exported)!
        let replacement = PickupStore(support: root.appendingPathComponent("new-device"))
        replacement.insert(contentsOf: BackupService.newRecords(from: backup, existing: []))
        check(await replacement.waitForWrites(), "新机导入")
        check(replacement.codes.count == 4 && replacement.codes.allSatisfy { $0.rawText.isEmpty }, "备份脱敏")
        check(BackupService.newRecords(from: backup, existing: replacement.codes).isEmpty, "重复导入备份")

        // 模拟写入目录不可用。恢复目录后重放相同短信，不能因内存已有而跳过保存。
        store = clean
        let folder = root.appendingPathComponent("PickupCodes")
        let moved = root.appendingPathComponent("offline")
        try fm.moveItem(at: folder, to: moved)
        let retry = "【丰巢】开柜码998877"
        let unsaved = await receive(retry)
        check(unsaved.contains("失败") && !store.readyToSync, "写入失败不报成功")
        check(!AutoImport.isImported(fingerprint: AutoImport.fingerprint(of: retry)), "失败不标记")
        try fm.moveItem(at: moved, to: folder)
        _ = await receive(retry)
        check(store.readyToSync && PickupStore(support: root).codes.filter { $0.code == "998877" }.count == 1, "重试只存一条")
        check(AutoImport.isImported(fingerprint: AutoImport.fingerprint(of: retry)), "成功标记")
        let file = folder.appendingPathComponent("codes.json")
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        var expired = PickupCode(code: "过期", rawText: "不再保留的原文")
        expired.deletedAt = Date().addingTimeInterval(-31 * 86400)
        let valid = PickupCode(code: "135790")
        try encoder.encode([valid, expired]).write(to: file)
        let afterMonth = PickupStore(support: root)
        check(await afterMonth.waitForWrites(), "过期清理落盘")
        let cleanedData = try String(contentsOf: file, encoding: .utf8)
        check(afterMonth.deleted.isEmpty && !cleanedData.contains(expired.rawText), "过期原文从本地记录中移除")
        let mixed = try encoder.encode([valid, valid, PickupCode(code: "")])
        try mixed.write(to: file)
        let repaired = PickupStore(support: root)
        check(await repaired.waitForWrites() && repaired.codes.count == 1, "坏行和重复标识修复")
        let files = try fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        check(files.contains { (try? Data(contentsOf: $0)) == mixed }, "修复前保留副本")
        try Data("[".utf8).write(to: file)
        store = PickupStore(support: root)
        check(await receive(sms).contains("恢复"), "恢复期禁止后台写入")
        try store.clearAfterRecovery()
        check(store.readyToSync && store.codes.isEmpty && !store.needsRecovery, "已保留副本后重新开始")
        for index in 0..<40 {
            store.insert(PickupCode(code: "\(120000 + index)", station: index % 2 == 0 ? "东门" : "西门"))
        }
        let toPick = PickupResults(store.codes, query: "东门", status: .pending, platform: nil).ids
        store.markPickedUp(ids: toPick)
        store.delete(ids: toPick)
        store.restore(ids: toPick)
        check(await store.waitForWrites(), "连续写入队列完成")
        let afterBurst = PickupStore(support: root)
        check(afterBurst.codes.count == 40 && PendingSummary(afterBurst.codes)?.count == 20, "连续操作后重启件数正确")
        check(Set(afterBurst.codes.filter(\.isPickedUp).map(\.uuid)) == toPick, "未误操作其他站点")
        check(AutoImport.fingerprint(of: "a  b") == AutoImport.fingerprint(of: "a\nb"), "剪贴板空白归一")
        check(AutoImport.fingerprint(of: "abc") == "ba7816bf8f01cfea", "指纹跨平台一致")
        var aliases = StationAliases()
        let eastNames = ["菜鸟驿站幸福路店", "幸福路菜鸟驿站", "菜鸟驿站（幸福路店）"]
        check(Set(eastNames.map(StationAliases.signature)).count == 1, "相似站名建议")
        aliases.assign(eastNames, to: "小区东门")
        check(aliases.name("幸福路菜鸟驿站") == "小区东门", "新到件匹配别名")
        check(aliases.name("西门") == "西门", "其他门店不受影响")
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var one = PickupCode(code: "123456", station: eastNames[0], carrier: "圆通", createdAt: now,
                             note: "私密备注", rawText: "隐私原文", freeUntil: now + 7200)
        let two = PickupCode(code: "A-1-2345", station: eastNames[1], createdAt: now + 1, freeUntil: now + 600)
        func sorted(_ order: PickupOrder, query: String = "") -> PickupResults {
            PickupResults([one,two], query: query, status: .pending, platform: nil, aliases: aliases, order: order)
        }
        check(sorted(.smart).groups.count == 1 && sorted(.smart).groups[0].items.first?.uuid == two.uuid, "到期排序及合并")
        check(sorted(.oldest).groups[0].items.first?.uuid == one.uuid, "最早在前")
        check(sorted(.newest).groups[0].items.first?.uuid == two.uuid, "最新在前")
        check(sorted(.smart, query: "小区东门").count == 2 && sorted(.smart, query: eastNames[0]).count == 1, "按别名和原名搜索")
        one.pinned = true
        check(sorted(.smart).groups[0].items.first?.uuid == one.uuid, "置顶优先")
        let card = PickupShare(sorted(.smart).groups[0].items)
        check(card.text.contains("圆通") && card.text.contains("A-1-2345") && !card.text.contains("私") && !card.text.contains("备注"), "分享内容白名单")
        var retired = two
        retired.isPickedUp = true
        check(PickupShare([retired]).items.isEmpty, "已取不分享")
        let restored = BackupService.newRecords(from: BackupService.decode(BackupService.exportData(codes: [one])!)!, existing: [])[0]
        check(restored.pinned && restored.freeUntil == one.freeUntil, "截止与置顶备份往返")
        let deadlines = PickupReminder.plan([one,two], now: now, limit: 64)
        check(deadlines[0].hours == -2 && deadlines[0].date == two.freeUntil, "临近到期兜底提醒")
        check(deadlines[1].hours == -1 && deadlines[1].date == now + 3600, "提前一小时提醒")
        check(PickupReminder.plan([one], now: now, limit: 64, deadlineMinutes: 0).count == 2, "关闭免费期提醒")
        check(PickupReminder.plan([retired], now: now, limit: 64).isEmpty, "已取取消到期通知")
        let date = LockerDeadline.detect("免费保管至2027年1月25日 18:30", now: now)
        check(date != nil && Calendar.current.component(.hour, from: date!) == 18, "明确的截止时间")
        check(LockerDeadline.detect("免费保管12小时，营业至22:00", now: now) == nil, "不猜测相对时长")
        check(LockerDeadline.detect("免费保管至2027-02-30 20:30", now: now) == nil, "排除无效日期")
        let shots = AutoImport.screenshotCandidates(PickupCodeParser.parseAll(sms) + PickupCodeParser.parseAll(sms + another))
        check(shots.count == 2 && shots.allSatisfy { $0.rawText.isEmpty }, "截图批量去重并移除原文")
        let undoStore = PickupStore(support: root.appendingPathComponent("undo"))
        undoStore.insert(contentsOf: [one, two])
        undoStore.perform("删除", ids: [one.uuid]) { undoStore.delete(id: one.uuid) }
        undoStore.insert(PickupCode(code: "999888"))
        undoStore.undoRecent()
        check(undoStore.codes.count == 3 && undoStore.deleted.isEmpty, "撤销删除保留后台新增")
        undoStore.perform("已取", ids: [one.uuid, two.uuid]) { undoStore.markPickedUp(ids: [one.uuid, two.uuid]) }
        undoStore.undoRecent()
        check(undoStore.codes.allSatisfy { !$0.isPickedUp }, "整批撤销")
        check(await undoStore.waitForWrites(), "撤销正常保存")
        print("通过 \(checks) 项跨功能场景检查")
    }
}
