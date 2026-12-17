import Combine
import Foundation
import SQLite3
import SwiftUI

/// 取件码来源平台
enum PickupPlatform: String, Codable, CaseIterable, Identifiable {
    case pinduoduo = "拼多多"
    case taobao = "淘宝/菜鸟"
    case jd = "京东"
    case douyin = "抖音"
    case sms = "短信"
    case other = "其他"

    var id: String { rawValue }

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

/// 一条取件码记录（值类型，Codable 文件存储，iOS 16 可用）。
struct PickupCode: Codable, Identifiable, Equatable, Hashable {
    /// 稳定标识：超时提醒通知 ID、备份去重、小组件快照、多选集合共用。
    var uuid: UUID = UUID()
    var id: UUID { uuid }
    /// 取件码本身，如 "8-2-3456"、"123456"
    var code: String
    /// 驿站 / 网点 / 快递柜名称
    var station: String
    /// 快递公司，如 "中通"、"顺丰"
    var carrier: String
    /// 平台来源（存 rawValue）
    var platformRaw: String
    /// 添加时间
    var createdAt: Date
    /// 是否已取件
    var isPickedUp: Bool
    /// 已取件时间
    var pickedUpAt: Date?
    /// 备注（如商品名、尾号）
    var note: String
    /// 原始短信全文（解析添加时保留，方便核对）
    var rawText: String

    var platform: PickupPlatform {
        get { PickupPlatform(rawValue: platformRaw) ?? .other }
        set { platformRaw = newValue.rawValue }
    }

    init(uuid: UUID = UUID(),
         code: String,
         station: String = "",
         carrier: String = "",
         platform: PickupPlatform = .other,
         createdAt: Date = Date(),
         isPickedUp: Bool = false,
         pickedUpAt: Date? = nil,
         note: String = "",
         rawText: String = "") {
        self.uuid = uuid
        self.code = code
        self.station = station
        self.carrier = carrier
        self.platformRaw = platform.rawValue
        self.createdAt = createdAt
        self.isPickedUp = isPickedUp
        self.pickedUpAt = pickedUpAt
        self.note = note
        self.rawText = rawText
    }

    // 容错解码：旧备份 / 未来字段缺失时给默认值，不整批失败。
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        uuid = try c.decodeIfPresent(UUID.self, forKey: .uuid) ?? UUID()
        code = try c.decodeIfPresent(String.self, forKey: .code) ?? ""
        station = try c.decodeIfPresent(String.self, forKey: .station) ?? ""
        carrier = try c.decodeIfPresent(String.self, forKey: .carrier) ?? ""
        platformRaw = try c.decodeIfPresent(String.self, forKey: .platformRaw)
            ?? PickupPlatform.other.rawValue
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        isPickedUp = try c.decodeIfPresent(Bool.self, forKey: .isPickedUp) ?? false
        pickedUpAt = try c.decodeIfPresent(Date.self, forKey: .pickedUpAt)
        note = try c.decodeIfPresent(String.self, forKey: .note) ?? ""
        rawText = try c.decodeIfPresent(String.self, forKey: .rawText) ?? ""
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
    @Published private(set) var codes: [PickupCode] = []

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
        fileURL = directory.appendingPathComponent("codes.json")
        load()
    }

    // MARK: - 查询

    func item(id: UUID) -> PickupCode? {
        codes.first { $0.uuid == id }
    }

    // MARK: - 增删改（统一落盘）

    func insert(_ item: PickupCode) {
        codes.append(item)
        sortAndSave()
    }

    func insert(contentsOf items: [PickupCode]) {
        guard !items.isEmpty else { return }
        codes.append(contentsOf: items)
        sortAndSave()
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
        let now = Date()
        for index in codes.indices
        where ids.contains(codes[index].uuid) && !codes[index].isPickedUp {
            codes[index].isPickedUp = true
            codes[index].pickedUpAt = now
        }
        save()
    }

    func markAllPickedUp() {
        markPickedUp(ids: Set(codes.map(\.uuid)))
    }

    // MARK: - 持久化

    private func sortAndSave() {
        codes.sort { $0.createdAt > $1.createdAt }
        save()
    }

    private func save() {
        let snapshot = codes
        let url = fileURL
        saveQueue.async {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.sortedKeys]
            guard let data = try? encoder.encode(snapshot) else { return }
            try? data.write(to: url, options: [.atomic])
        }
    }

    private func load() {
        if let data = try? Data(contentsOf: fileURL) {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            if let decoded = try? decoder.decode([PickupCode].self,
                                                  from: data) {
                codes = decoded.sorted { $0.createdAt > $1.createdAt }
                return
            }
            // 新文件损坏：保留原文件不覆盖，从空开始，备份导入兜底。
            codes = []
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
