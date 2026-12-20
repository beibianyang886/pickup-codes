import Foundation
import SQLite3

/// 只访问独立临时目录，用真实 SQLite、JSON 和主队列保存回调验证恢复路径。
@main
struct PickupStoreTests {
    static func main() throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try manager.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: root) }
        let dbURL = root.appendingPathComponent("default.store")
        let json = root.appendingPathComponent("PickupCodes/codes.json")
        let id = UUID()
        func execute(_ sql: String) {
            var db: OpaquePointer?
            precondition(sqlite3_open(dbURL.path, &db) == SQLITE_OK)
            defer { sqlite3_close(db) }
            precondition(sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK)
        }
        func waitForSave(_ store: PickupStore) {
            let deadline = Date().addingTimeInterval(5)
            while !store.readyToSync && Date() < deadline {
                _ = RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.01))
            }
            precondition(store.readyToSync && store.storageWarning == nil)
        }
        execute("""
          CREATE TABLE Z_METADATA (Z_VERSION INTEGER);
          CREATE TABLE Z_PRIMARYKEY (Z_ENT INTEGER);
          CREATE TABLE ZPICKUPCODE (ZUUID TEXT, ZCODE TEXT, ZSTATION TEXT, ZCREATEDAT REAL);
          INSERT INTO ZPICKUPCODE VALUES ('\(id.uuidString)','123456','东门',123.0);
          """)
        let store = PickupStore(support: root)
        waitForSave(store)
        precondition(store.item(id: id)?.station == "东门")
        execute("INSERT INTO ZPICKUPCODE VALUES ('\(UUID().uuidString)','123456','西门',123.0)")
        precondition(store.mergeLegacy() == 1 && store.mergeLegacy() == 0)
        var saved = false
        var item = PickupCode(code: "8-2-1234", station: "北门")
        item.snoozedUntil = Date(timeIntervalSince1970: 2_000_000_000)
        store.insert(contentsOf: [item], onSaved: { saved = true }, onFailed: { preconditionFailure("写入失败") })
        precondition(!saved && !store.readyToSync)
        store.delete(id: id)
        waitForSave(store)
        precondition(saved)
        let reopened = PickupStore(support: root)
        precondition(reopened.codes.count == 2 && reopened.deleted.first?.uuid == id)
        precondition(reopened.mergeLegacy() == 0)
        reopened.restore(ids: [id])
        waitForSave(reopened)
        let snapshot = PickupStore(support: root)
        precondition(snapshot.codes.count == 3 && snapshot.deleted.isEmpty)
        let backup = BackupService.decode(BackupService.exportData(codes: snapshot.codes)!)!
        let broken = Data("[{".utf8)
        try broken.write(to: json)
        let failed = PickupStore(support: root)
        failed.insert(PickupCode(code: "888888"))
        failed.retryLoad()
        precondition(failed.needsRecovery && !failed.readyToSync && failed.codes.isEmpty)
        let raw = try failed.originalDataForRecovery()
        precondition(raw == broken)
        var invalid = backup
        invalid.items = [invalid.items[0]]
        invalid.items[0].code = ""
        do {
            try failed.recover(from: invalid)
            preconditionFailure("不能覆盖损坏文件")
        } catch CocoaError.fileReadCorruptFile {}
        let original = try Data(contentsOf: json)
        precondition(original == broken)
        var mixed = backup
        mixed.items.append(invalid.items[0])
        try failed.recover(from: mixed)
        precondition(failed.readyToSync && failed.codes.count == 3)
        precondition(failed.item(id: item.uuid)?.snoozedUntil == item.snoozedUntil)
        let copies = try manager.contentsOfDirectory(at: json.deletingLastPathComponent(),
                                                      includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("codes-recovery-") }
        let copy = try Data(contentsOf: copies[0])
        precondition(copies.count == 1 && copy == broken)
        print("PASS 旧库迁移、重复合并、落盘回调、删除恢复、损坏文件保护、备份恢复")
    }
}
