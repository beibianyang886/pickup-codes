import Foundation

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


enum StatusFilter: String, CaseIterable {
    case all = "全部"
    case pending = "待取"
    case done = "已取"
}

/// Store 已按时间倒序排列。分组只遍历一次，同一时间的站点保持输入次序。
struct PickupResults {
    struct StationGroup: Identifiable {
        var id: String { station }
        let station: String
        var items: [PickupCode]
    }

    private(set) var groups: [StationGroup] = []
    private(set) var done: [PickupCode] = []
    private(set) var pendingCount = 0
    var count: Int { pendingCount + done.count }
    var ids: Set<UUID> {
        var result = Set(done.map(\.uuid))
        for group in groups { result.formUnion(group.items.map(\.uuid)) }
        return result
    }

    init(_ items: [PickupCode], query: String, status: StatusFilter, platform: PickupPlatform?) {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        var indexes: [String: Int] = [:]
        for item in items {
            if status == .pending && item.isPickedUp || status == .done && !item.isPickedUp { continue }
            if let platform, item.platform != platform { continue }
            if !term.isEmpty {
                let matches = [item.code, item.station, item.carrier, item.platformRaw, item.note]
                    .contains { $0.range(of: term, options: [.caseInsensitive, .widthInsensitive]) != nil }
                guard matches else { continue }
            }
            if item.isPickedUp {
                done.append(item)
                continue
            }
            pendingCount += 1
            var station = item.station.trimmingCharacters(in: .whitespacesAndNewlines)
            if station.isEmpty {
                station = item.platform == .other ? "短信" : item.platformRaw
            }
            if let index = indexes[station] {
                groups[index].items.append(item)
            } else {
                indexes[station] = groups.count
                groups.append(StationGroup(station: station, items: [item]))
            }
        }
        if let index = indexes["短信"], index != groups.count - 1 {
            let sms = groups.remove(at: index)
            groups.append(sms)
        }
    }
}

struct PendingSummary {
    let count: Int
    let newest: PickupCode
    /// 最近 4 条待取件（灵动岛展开态多条展示）
    let recent: [PickupCode]
    let oldest: Date
    var deadline: Date { oldest.addingTimeInterval(24 * 3600) }

    init?(_ items: [PickupCode]) {
        var newestItem: PickupCode?
        var earliest = Date.distantFuture
        var total = 0
        for item in items where !item.isPickedUp {
            total += 1
            if newestItem == nil || item.createdAt > (newestItem?.createdAt ?? .distantPast) {
                newestItem = item
            }
            earliest = min(earliest, item.createdAt)
        }
        guard let newestItem else { return nil }
        count = total
        newest = newestItem
        recent = items.filter { !$0.isPickedUp }
            .sorted { $0.createdAt > $1.createdAt }
            .prefix(4).map { $0 }
        oldest = earliest
    }
}

struct PickupReminder {
    let item: PickupCode
    let hours: Int
    let date: Date
    static let prefix = "pickup-timeout-"
    var id: String { Self.prefix + item.uuid.uuidString + "-\(hours)h" }

    /// iOS 有待处理通知数量限制，先安排最近到期的档位。
    static func plan(_ items: [PickupCode], now: Date, limit: Int) -> [Self] {
        guard limit > 0 else { return [] }
        var scheduled: [Self] = []
        for item in items where !item.isPickedUp {
            for hours in [24, 48] {
                let date = item.createdAt.addingTimeInterval(TimeInterval(hours * 3600))
                if date > now { scheduled.append(Self(item: item, hours: hours, date: date)) }
            }
        }
        scheduled.sort { $0.date == $1.date ? $0.id < $1.id : $0.date < $1.date }
        return Array(scheduled.prefix(limit))
    }
}
