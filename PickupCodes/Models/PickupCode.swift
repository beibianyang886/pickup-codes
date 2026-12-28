import Foundation
import SQLite3
#if canImport(SwiftUI)
import Combine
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

#endif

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
    @Published var aliases = StationAliases.load() {
        didSet { UserDefaults.standard.set(aliases.names, forKey: StationAliases.preference) }
    }

    struct RecentAction {
        let id = UUID()
        let label: String
        let previous: [UUID: PickupCode]
        let changed: [UUID: PickupCode]
    }
    @Published private(set) var recentAction: RecentAction?

    /// 只跟踪本次操作涉及的记录。后台新导入或之后又被修改的记录不做回滚。
    func perform(_ label: String, ids: Set<UUID>, action: () -> Void) {
        guard !ids.isEmpty else { return }
        let before = Dictionary(uniqueKeysWithValues: codes.filter { ids.contains($0.uuid) }.map { ($0.uuid, $0) })
        action()
        let changed = allRecords.filter { ids.contains($0.uuid) && before[$0.uuid] != $0 }
        guard !changed.isEmpty else { return }
        let entry = RecentAction(label: label, previous: before,
                                 changed: Dictionary(uniqueKeysWithValues: changed.map { ($0.uuid, $0) }))
        recentAction = entry
        let token = entry.id
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
            if self?.recentAction?.id == token { self?.recentAction = nil }
        }
    }

    func undoRecent() {
        guard let entry = recentAction, !needsRecovery else { return }
        recentAction = nil
        let records = allRecords.map { current -> PickupCode in
            guard entry.changed[current.uuid] == current else { return current }
            return entry.previous[current.uuid] ?? current
        }
        let archive = PickupArchive(records)
        deleted = archive.deleted
        codes = archive.active
        save()
    }

    @Published private(set) var codes: [PickupCode] = [] {
        didSet { revision &+= 1 }
    }
    private(set) var revision = 0
    @Published var storageWarning: String?
    @Published private(set) var needsRecovery = false
    @Published private(set) var deleted: [PickupCode] = []
    @Published private(set) var persistedRevision = 0
    var readyToSync: Bool { !needsRecovery && persistedRevision == revision }
    var allRecords: [PickupCode] { codes + deleted }

    private let support: URL
    private let fileURL: URL
    /// 落盘串行队列：编码+原子写不阻塞主线程（增删/标记瞬间不卡）
    private let saveQueue = DispatchQueue(label: "pickupcodes.store.save")

    init(support: URL = FileManager.default.urls(
            for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory) {
        self.support = support
        let directory = support.appendingPathComponent("PickupCodes",
                                                       isDirectory: true)
        try? FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true)
        // 数据保护设为「首次解锁后可读写」：重启后解锁过一次，
        // 之后锁屏时快捷指令后台导入仍能读写；未首次解锁前
        // 文件仍受设备加密保护。显式固定，避免系统默认值变化
        // 导致锁屏后台写入失败。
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

    /// 一批新增和滞留更新只发布一次，成功回调以同一份磁盘快照为准。
    func insert(contentsOf items: [PickupCode], replacements: [UUID: PickupCode] = [:],
                onSaved: (() -> Void)? = nil, onFailed: (() -> Void)? = nil) {
        guard !needsRecovery, !items.isEmpty || !replacements.isEmpty else { onFailed?(); return }
        var seen = Set(allRecords.map(\.uuid))
        let fresh = items.filter { seen.insert($0.uuid).inserted }
        guard !fresh.isEmpty || !replacements.isEmpty else { onSaved?(); return }
        let current = replacements.isEmpty ? codes : codes.map { replacements[$0.uuid] ?? $0 }
        codes = fresh.isEmpty ? current : (current + fresh).sorted { $0.createdAt > $1.createdAt }
        save(onSaved: onSaved, onFailed: onFailed)
    }

    func delete(id: UUID) { delete(ids: [id]) }

    func delete(ids: Set<UUID>) { move(ids, toTrash: true) }
    func restore(ids: Set<UUID>) { move(ids, toTrash: false) }

    private func move(_ ids: Set<UUID>, toTrash: Bool) {
        guard !ids.isEmpty, !needsRecovery else { return }
        var archive = PickupArchive(allRecords)
        archive.move(ids, toTrash: toTrash)
        deleted = archive.deleted
        codes = archive.active
        save()
    }

    func expireTrash() {
        guard !needsRecovery else { return }
        let cutoff = Date().addingTimeInterval(-30 * 86400)
        guard deleted.contains(where: { ($0.deletedAt ?? .distantPast) <= cutoff }) else { return }
        revision &+= 1
        deleted.removeAll { ($0.deletedAt ?? .distantPast) <= cutoff }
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
            $0.snoozedUntil = nil
            $0.isPickedUp = pickedUp
            $0.pickedUpAt = pickedUp ? Date() : nil
        }
    }

    func togglePickedUp(id: UUID) {
        guard let item = item(id: id) else { return }
        setPickedUp(id: id, pickedUp: !item.isPickedUp)
    }

    /// 批量标记已取（只动待取件）。
    @discardableResult
    func markPickedUp(ids: Set<UUID>, pickedUp: Bool = true,
                      onSaved: (() -> Void)? = nil,
                      onFailed: (() -> Void)? = nil) -> Bool {
        guard !ids.isEmpty else { onSaved?(); return false }
        let now = Date()
        var updated = codes
        var changed = false
        for index in updated.indices
        where ids.contains(updated[index].uuid) && updated[index].isPickedUp != pickedUp {
            updated[index].snoozedUntil = nil
            updated[index].isPickedUp = pickedUp
            updated[index].pickedUpAt = pickedUp ? now : nil
            changed = true
        }
        guard changed else { onSaved?(); return false }
        codes = updated
        save(onSaved: onSaved, onFailed: onFailed)
        return true
    }

    // MARK: - 持久化

    func retrySave() {
        save()
    }

    /// 等待串行写入及其主队列回调，避免快捷指令用固定延时猜测保存结果。
    @MainActor
    func waitForWrites() async -> Bool {
        while !readyToSync && !needsRecovery {
            let target = revision
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                saveQueue.async {
                    DispatchQueue.main.async { continuation.resume() }
                }
            }
            if revision == target { break }
        }
        return readyToSync
    }

    private func save(onSaved: (() -> Void)? = nil, onFailed: (() -> Void)? = nil) {
        guard !needsRecovery else { onFailed?(); return }
        let snapshot = allRecords
        let targetRevision = revision
        let url = fileURL
        saveQueue.async {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            do {
                let data = try encoder.encode(snapshot)
                try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
                DispatchQueue.main.async { [weak self] in
                    self?.persistedRevision = targetRevision
                    self?.storageWarning = nil
                    onSaved?()
                }
            } catch {
                DispatchQueue.main.async { [weak self] in
                    self?.storageWarning = "取件码未能保存，请检查设备存储空间后重试。"
                    onFailed?()
                }
            }
        }
    }

    /// 恢复副本只保留最近 2 份，生成新副本后清理更旧的，避免堆积。
    private func pruneRecoveryCopies() {
        let directory = fileURL.deletingLastPathComponent()
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.contentModificationDateKey])
        else { return }
        let copies = files
            .filter { $0.lastPathComponent.hasPrefix("codes-recovery-")
                && $0.pathExtension == "json" }
            .sorted {
                let a = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]))?
                    .contentModificationDate ?? .distantPast
                let b = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]))?
                    .contentModificationDate ?? .distantPast
                return a > b
            }
        for old in copies.dropFirst(2) {
            try? FileManager.default.removeItem(at: old)
        }
    }

    func retryLoad() {
        guard needsRecovery else { return }
        load()
    }

    func originalDataForRecovery() throws -> Data {
        guard needsRecovery else { throw CocoaError(.fileReadNoPermission) }
        return try Data(contentsOf: fileURL)
    }

    /// 只在用户明确选择从有效备份恢复时替换不可读的文件，并先保存原始字节。
    func recover(from backup: BackupService.BackupFile) throws {
        guard needsRecovery else { return }
        // 跳过备份里的无效/重复条目，能恢复多少恢复多少，不整份陪葬。
        let records = BackupService.newRecords(from: backup, existing: [])
        guard !records.isEmpty else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let copy = fileURL.deletingLastPathComponent()
            .appendingPathComponent("codes-recovery-\(UUID().uuidString).json")
        try FileManager.default.copyItem(at: fileURL, to: copy)
        pruneRecoveryCopies()
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(records).write(to: fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        load()
    }

    /// 恢复页出口：先复制损坏原文件，再清空从头开始（无备份用户不被锁死）。
    func clearAfterRecovery() throws {
        guard needsRecovery else { return }
        let copy = fileURL.deletingLastPathComponent()
            .appendingPathComponent("codes-recovery-\(UUID().uuidString).json")
        try FileManager.default.copyItem(at: fileURL, to: copy)
        pruneRecoveryCopies()
        try JSONEncoder().encode([PickupCode]())
            .write(to: fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        load()
    }

    /// 最近删除里彻底删除（连短信原文一起清掉），不可恢复。
    func permanentlyDelete(ids: Set<UUID>) {
        guard !ids.isEmpty, !needsRecovery else { return }
        revision &+= 1
        deleted.removeAll { ids.contains($0.uuid) }
        save()
    }

    func mergeLegacy() -> Int {
        guard !needsRecovery, let old = LegacySwiftDataMigration.load(support: support) else { return 0 }
        let known = allRecords
        var ids = Set(known.map(\.uuid))
        let byCode = Dictionary(grouping: known, by: \.code)
        let fresh = old.filter { record in
            ids.insert(record.uuid).inserted &&
            !(byCode[record.code] ?? []).contains {
                $0.station == record.station && abs($0.createdAt.timeIntervalSince(record.createdAt)) < 1
            }
        }
        insert(contentsOf: fresh)
        return fresh.count
    }

    private func load() {
        do {
            let data = try Data(contentsOf: fileURL)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let decoded = try decoder.decode([PickupCode].self, from: data)
            // 剔除空码/重复 UUID 的坏记录、保留其余，不整库进恢复页；
            // 一条都救不回来才走恢复流程。
            var seenIDs = Set<UUID>()
            let salvaged = decoded.filter {
                !$0.code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    && seenIDs.insert($0.uuid).inserted
            }
            guard decoded.isEmpty || !salvaged.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
            if salvaged.count < decoded.count {
                // 修复不完整记录前保留原始字节。复制失败时保持只读。
                let copy = fileURL.deletingLastPathComponent()
                    .appendingPathComponent("codes-recovery-\(UUID().uuidString).json")
                try FileManager.default.copyItem(at: fileURL, to: copy)
                pruneRecoveryCopies()
            }
            // 旧版记录无 locker 字段：从原始短信回填柜号，有变化随即落盘。
            let backfilled = salvaged.map { $0.backfilledLocker() }
            let archive = PickupArchive(backfilled)
            codes = archive.active
            deleted = archive.deleted
            needsRecovery = false
            if decoded.count != codes.count + deleted.count || backfilled != salvaged {
                save()
            } else {
                persistedRevision = revision
            }
            return
        } catch CocoaError.fileReadNoSuchFile {
            // 只有文件不存在才尝试迁移，避免因读取失败而覆盖已有文件。
        } catch {
            needsRecovery = true
            return
        }
        needsRecovery = false
        // 首次启动（或升级自 SwiftData 版）：尝试迁移旧库。
        if let migrated = LegacySwiftDataMigration.load(support: support),
           !migrated.isEmpty {
            codes = PickupArchive(migrated.map { $0.backfilledLocker() }).active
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
    static func load(support: URL) -> [PickupCode]? {
        let candidates = [
            support.appendingPathComponent("default.store"),
            support.appendingPathComponent("PickupCodes/default.store"),
        ]
        for url in candidates
        where FileManager.default.fileExists(atPath: url.path) {
            if let items = readSQLite(at: url), !items.isEmpty {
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
        while true {
            let step = sqlite3_step(statement)
            if step == SQLITE_DONE { break }
            guard step == SQLITE_ROW else { return nil }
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
            guard !code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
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
              AND name NOT GLOB 'Z_*'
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
