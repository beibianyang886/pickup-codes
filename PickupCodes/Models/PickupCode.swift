import Combine
import Foundation
import SQLite3
import SwiftUI

extension PickupPlatform {
    /// 平台点缀色：只用于小标签 / 小图标，饱和度已降低，
    /// 不再作为整张卡片的玻璃 tint。
    var tintColor: Color {
        switch self {
        case .pinduoduo: return Color(red: 0.72, green: 0.30, blue: 0.30)
        case .taobao: return Color(red: 0.76, green: 0.45, blue: 0.24)
        case .jd: return Color(red: 0.70, green: 0.32, blue: 0.32)
        case .douyin: return Color(red: 0.42, green: 0.42, blue: 0.50)
        case .sms: return Color(red: 0.35, green: 0.55, blue: 0.43)
        case .other: return Color(red: 0.42, green: 0.50, blue: 0.62)
        }
    }

    /// 平台真实 App 图标的 asset 名（与平台页平铺图标共用）。
    /// 短信 / 其他没有对应平台图标，返回 nil 走中性 SF Symbol。
    var iconAssetName: String? {
        switch self {
        case .pinduoduo: return "platform-pinduoduo"
        case .taobao: return "platform-taobao"
        case .jd: return "platform-jd"
        case .douyin: return "platform-douyin"
        case .sms, .other: return nil
        }
    }

    var iconName: String {
        switch self {
        case .pinduoduo: return "bag.fill"
        case .taobao: return "shippingbox.fill"
        case .jd: return "cart.fill"
        case .douyin: return "music.note"
        case .sms: return "message.fill"
        case .other: return "qrcode"
        }
    }
}

/// 取件码数据层（替代 SwiftData，iOS 16 起可用）：
/// Codable JSON 文件存 Application Support，ObservableObject 发布变化，
/// 所有增删改都经 Store 方法落盘（原子写），视图只读 `codes`。
///
/// 旧数据迁移：首次启动若新文件不存在，尝试只读解析旧版 SwiftData
/// 的 default.store（底层 SQLite，表/列名动态探测），成功后写新文件；
/// 读不到（表结构不符/文件损坏）则从空列表开始，用户可用关于页
/// 备份导入兜底。迁移失败时不写空文件，避免把可重试状态盖掉。
final class PickupStore: ObservableObject {
    /// 全 App 共用一份：界面与快捷指令后台导入（App Intent）写同一实例，
    /// 后台入库后界面打开即是最新数据，不会出现两份内存副本互相覆盖。
    static let shared = PickupStore()

    @Published private(set) var codes: [PickupCode] = [] {
        didSet { revision &+= 1 }
    }
    private(set) var revision = 0
    @Published var storageWarning: String?
    private var mustPreserveOriginal = false

    private let fileURL: URL
    /// 落盘串行队列：编码+原子写不阻塞主线程（增删/标记瞬间不卡）
    private let saveQueue = DispatchQueue(label: "pickupcodes.store.save")

    init() {
        let support = FileManager.default.urls(
            for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let directory = support.appendingPathComponent("PickupCodes",
                                                       isDirectory: true)
        try? FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true)
        // 数据保护设为「首次解锁后可读写」：重启后解锁过一次，
        // 之后锁屏时快捷指令后台导入仍能读写；未首次解锁前
        // 文件仍受设备加密保护。这也是 iOS App 数据的默认级别，
        // 这里显式固定，避免签名/系统默认值变化导致锁屏写入失败。
        try? FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
            ofItemAtPath: directory.path)
        fileURL = directory.appendingPathComponent("codes.json")
        load()
        if FileManager.default.fileExists(atPath: fileURL.path) {
            try? FileManager.default.setAttributes(
                [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
                ofItemAtPath: fileURL.path)
        }
    }

    // MARK: - 查询

    func item(id: UUID) -> PickupCode? {
        codes.first { $0.uuid == id }
    }

    // MARK: - 增删改（统一落盘）

    func insert(_ item: PickupCode) {
        insert(contentsOf: [item])
    }

    func insert(contentsOf items: [PickupCode]) {
        guard !items.isEmpty else { return }
        codes = (codes + items).sorted { $0.createdAt > $1.createdAt }
        save()
    }

    func delete(id: UUID) {
        codes.removeAll { $0.uuid == id }
        save()
    }

    func delete(ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        codes.removeAll { ids.contains($0.uuid) }
        save()
    }

    /// 按 id 修改一条记录；闭包里改字段，改完统一发布 + 落盘。
    func update(id: UUID, _ mutate: (inout PickupCode) -> Void) {
        guard let index = codes.firstIndex(where: { $0.uuid == id })
        else { return }
        mutate(&codes[index])
        save()
    }

    func setPickedUp(id: UUID, pickedUp: Bool) {
        update(id: id) {
            $0.isPickedUp = pickedUp
            $0.pickedUpAt = pickedUp ? Date() : nil
        }
    }

    func togglePickedUp(id: UUID) {
        guard let item = item(id: id) else { return }
        setPickedUp(id: id, pickedUp: !item.isPickedUp)
    }

    /// 批量标记已取（只动待取件）。
    func markPickedUp(ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        let now = Date()
        var updated = codes
        var changed = false
        for index in updated.indices
        where ids.contains(updated[index].uuid) && !updated[index].isPickedUp {
            updated[index].isPickedUp = true
            updated[index].pickedUpAt = now
            changed = true
        }
        guard changed else { return }
        codes = updated
        save()
    }

    // MARK: - 持久化

    func retrySave() {
        save()
    }

    private func save() {
        // 读取失败时，只有确认已另存原文件才允许写新数据。
        if mustPreserveOriginal {
            do {
                let backup = fileURL.deletingLastPathComponent()
                    .appendingPathComponent("codes-recovery-\(UUID().uuidString).json")
                try FileManager.default.copyItem(at: fileURL, to: backup)
                mustPreserveOriginal = false
            } catch {
                storageWarning = "无法保留原文件，本次更改暂未保存。请检查设备存储空间，解锁后重试。"
                return
            }
        }
        let snapshot = codes
        saveQueue.async {
            do {
                try self.writeToDisk(snapshot)
            } catch {
                DispatchQueue.main.async { [weak self] in
                    self?.storageWarning = "取件码未能保存，请检查设备存储空间后重试。"
                }
            }
        }
    }

    /// 同步等落盘完成（快捷指令后台导入用：返回结果前确保已写盘，
    /// 进程随后被系统挂起也不会丢数据）。返回是否保存成功。
    @discardableResult
    func flushSave() -> Bool {
        // 读取失败且原文件还没保留成功时，绝不覆盖原文件。
        guard !mustPreserveOriginal else { return false }
        let snapshot = codes
        var succeeded = true
        saveQueue.sync {
            do {
                try writeToDisk(snapshot)
            } catch {
                succeeded = false
            }
        }
        if !succeeded {
            storageWarning = "取件码未能保存，请检查设备存储空间后重试。"
        }
        return succeeded
    }

    private func writeToDisk(_ snapshot: [PickupCode]) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(snapshot)
        // 原子写 + 首次解锁后可读写，保证锁屏后台导入能落盘。
        try data.write(to: fileURL,
                       options: [.atomic, .completeUntilFirstUserAuthentication])
    }

    private func load() {
        do {
            let data = try Data(contentsOf: fileURL)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let decoded = try decoder.decode([PickupCode].self, from: data)
            codes = decoded.sorted { $0.createdAt > $1.createdAt }
            return
        } catch CocoaError.fileReadNoSuchFile {
            // 只有文件不存在才尝试迁移，避免因读取失败而覆盖已有文件。
        } catch {
            mustPreserveOriginal = true
            storageWarning = "无法读取原取件码文件，当前显示空列表。可在关于页导入备份。写入新数据前会先保留原文件。"
            return
        }
        // 首次启动（或升级自 SwiftData 版）：尝试迁移旧库。
        if let migrated = LegacySwiftDataMigration.load(),
           !migrated.isEmpty {
            codes = migrated.sorted { $0.createdAt > $1.createdAt }
            save()
        }
    }
}

/// 旧版 SwiftData 数据迁移（best-effort，只读）。
/// SwiftData 默认库在 Application Support/default.store，底层是
/// Core Data 风格 SQLite：实体表名形如 ZPICKUPCODE，属性列 Z 前缀大写，
/// UUID 存 16 字节 BLOB，Date 存 2001 参考时间秒数。
/// 这里动态探测含 ZCODE 列的表并按列名映射，探测不到返回 nil。
enum LegacySwiftDataMigration {
    static func load() -> [PickupCode]? {
        guard let support = FileManager.default.urls(
            for: .applicationSupportDirectory, in: .userDomainMask).first
        else { return nil }
        let candidates = [
            support.appendingPathComponent("default.store"),
            support.appendingPathComponent("PickupCodes/default.store"),
        ]
        for url in candidates
        where FileManager.default.fileExists(atPath: url.path) {
            if let items = readSQLite(at: url) {
                return items
            }
        }
        return nil
    }

    private static func readSQLite(at url: URL) -> [PickupCode]? {
        var db: OpaquePointer?
        // 只读打开，绝不改旧库；WAL 旁文件由 SQLite 自动合并读取。
        guard sqlite3_open_v2(url.path, &db,
                              SQLITE_OPEN_READONLY, nil) == SQLITE_OK,
              let db else {
            if let db { sqlite3_close(db) }
            return nil
        }
        defer { sqlite3_close(db) }

        // 找含 ZCODE 列的实体表
        guard let table = entityTable(db: db) else { return nil }
        let columns = tableColumns(db: db, table: table)
        guard columns.contains("ZCODE") else { return nil }

        let sql = "SELECT * FROM \"\(table)\""
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK,
              let statement else { return nil }
        defer { sqlite3_finalize(statement) }

        var items: [PickupCode] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            func text(_ column: String) -> String {
                guard let index = columns.firstIndex(of: column),
                      let cString = sqlite3_column_text(
                        statement, Int32(index))
                else { return "" }
                return String(cString: cString)
            }
            func date(_ column: String) -> Date? {
                guard let index = columns.firstIndex(of: column),
                      sqlite3_column_type(statement, Int32(index))
                        != SQLITE_NULL
                else { return nil }
                let seconds = sqlite3_column_double(statement, Int32(index))
                return Date(timeIntervalSinceReferenceDate: seconds)
            }
            func bool(_ column: String) -> Bool {
                guard let index = columns.firstIndex(of: column)
                else { return false }
                return sqlite3_column_int(statement, Int32(index)) != 0
            }
            func uuid(_ column: String) -> UUID {
                guard let index = columns.firstIndex(of: column)
                else { return UUID() }
                let type = sqlite3_column_type(statement, Int32(index))
                if type == SQLITE_BLOB,
                   let bytes = sqlite3_column_blob(statement, Int32(index)),
                   sqlite3_column_bytes(statement, Int32(index)) == 16 {
                    let b = [UInt8](Data(bytes: bytes, count: 16))
                    return UUID(uuid: (b[0], b[1], b[2], b[3], b[4], b[5],
                                       b[6], b[7], b[8], b[9], b[10], b[11],
                                       b[12], b[13], b[14], b[15]))
                }
                if let parsed = UUID(uuidString: text(column)) {
                    return parsed
                }
                return UUID()
            }

            let code = text("ZCODE")
            guard !code.isEmpty else { continue }
            items.append(PickupCode(
                uuid: uuid("ZUUID"),
                code: code,
                station: text("ZSTATION"),
                carrier: text("ZCARRIER"),
                platform: PickupPlatform(rawValue: text("ZPLATFORMRAW"))
                    ?? .other,
                createdAt: date("ZCREATEDAT") ?? Date(),
                isPickedUp: bool("ZISPICKEDUP"),
                pickedUpAt: date("ZPICKEDUPAT"),
                note: text("ZNOTE"),
                rawText: text("ZRAWTEXT")))
        }
        return items
    }

    private static func entityTable(db: OpaquePointer) -> String? {
        let sql = """
            SELECT name FROM sqlite_master
            WHERE type = 'table' AND name NOT LIKE 'sqlite_%'
              AND name NOT LIKE 'Z_%'
            """
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK,
              let statement else { return nil }
        defer { sqlite3_finalize(statement) }
        while sqlite3_step(statement) == SQLITE_ROW {
            guard let cString = sqlite3_column_text(statement, 0)
            else { continue }
            let table = String(cString: cString)
            if tableColumns(db: db, table: table).contains("ZCODE") {
                return table
            }
        }
        return nil
    }

    private static func tableColumns(db: OpaquePointer,
                                     table: String) -> [String] {
        var statement: OpaquePointer?
        let sql = "PRAGMA table_info(\"\(table)\")"
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK,
              let statement else { return [] }
        defer { sqlite3_finalize(statement) }
        var columns: [String] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            if let cString = sqlite3_column_text(statement, 1) {
                columns.append(String(cString: cString).uppercased())
            }
        }
        return columns
    }
}
