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
    /// nil 为正常记录，旧版 JSON 自动兼容。
    var deletedAt: Date?
    var snoozedUntil: Date?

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
        snoozedUntil = try c.decodeIfPresent(Date.self, forKey: .snoozedUntil)
        deletedAt = try c.decodeIfPresent(Date.self, forKey: .deletedAt)
        rawText = try c.decodeIfPresent(String.self, forKey: .rawText) ?? ""
    }
}


/// 现有 codes.json 数组同时保存正常与最近删除的记录，一次原子写完成移动。
struct PickupArchive {
    var active: [PickupCode]
    var deleted: [PickupCode]

    init(_ items: [PickupCode], now: Date = Date()) {
        var seen = Set<UUID>()
        let unique = items.filter { seen.insert($0.uuid).inserted }
        active = unique.filter { $0.deletedAt == nil }.sorted { $0.createdAt > $1.createdAt }
        deleted = unique.filter { ($0.deletedAt ?? .distantPast) > now.addingTimeInterval(-30 * 86400) }
            .sorted { ($0.deletedAt ?? .distantPast) > ($1.deletedAt ?? .distantPast) }
    }

    mutating func move(_ ids: Set<UUID>, toTrash: Bool, now: Date = Date()) {
        let source = toTrash ? active : deleted
        let moved = source.filter { ids.contains($0.uuid) }.map { record -> PickupCode in
            var copy = record
            copy.deletedAt = toTrash ? now : nil
            return copy
        }
        if toTrash {
            active.removeAll { ids.contains($0.uuid) }
            deleted.insert(contentsOf: moved, at: 0)
        } else {
            deleted.removeAll { ids.contains($0.uuid) }
            active = (active + moved).sorted { $0.createdAt > $1.createdAt }
        }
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
        var id: String { key }
        let key: String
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
                if Task.isCancelled { break }
                // 空格拆词 AND 匹配；码字段去连字符后也可搜（「823456」找「8-2-3456」）。
                let fields = [item.code, item.code.replacingOccurrences(of: "-", with: ""),
                              item.station, item.carrier, item.platformRaw, item.note]
                let words = term.split(separator: " ").map(String.init)
                let matches = words.allSatisfy { word in
                    let needle = word.replacingOccurrences(of: "-", with: "")
                    return fields.contains {
                        $0.range(of: word, options: [.caseInsensitive, .widthInsensitive]) != nil
                            || $0.replacingOccurrences(of: "-", with: "")
                                .range(of: needle, options: [.caseInsensitive, .widthInsensitive]) != nil
                    }
                }
                guard matches else { continue }
            }
            if item.isPickedUp {
                done.append(item)
                continue
            }
            pendingCount += 1
            var station = item.station.trimmingCharacters(in: .whitespacesAndNewlines)
            // 组键带来源前缀：真驿站叫「拼多多/短信」不与无驿站平台组碰撞；
            // 站名归一全半角括号与连续空白，展示名保留首条原文。
            let key: String
            if station.isEmpty {
                station = item.platform == .other ? "短信" : item.platformRaw
                key = "platform:" + station
            } else {
                let normalized = station
                    .replacingOccurrences(of: "（", with: "(")
                    .replacingOccurrences(of: "）", with: ")")
                    .components(separatedBy: .whitespacesAndNewlines)
                    .filter { !$0.isEmpty }.joined(separator: " ")
                key = "station:" + normalized
            }
            if let index = indexes[key] {
                groups[index].items.append(item)
            } else {
                indexes[key] = groups.count
                groups.append(StationGroup(key: key, station: station, items: [item]))
            }
        }
        if let index = indexes["platform:短信"], index != groups.count - 1 {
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
    var count = 1
    var mixedStations = false
    static let prefix = "pickup-timeout-"
    var id: String { Self.prefix + item.uuid.uuidString + "-\(hours)h" }

    /// iOS 有待处理通知数量限制，先安排最近到期的档位。
    static func plan(_ items: [PickupCode], now: Date, limit: Int,
                     minuteOfDay: Int? = nil, merge: Bool = true,
                     calendar: Calendar = .current) -> [Self] {
        guard limit > 0 else { return [] }
        var scheduled: [Self] = []
        for item in items where !item.isPickedUp {
            for hours in [24, 48] {
                var date = item.createdAt.addingTimeInterval(TimeInterval(hours * 3600))
                if let minuteOfDay, (0..<1440).contains(minuteOfDay) {
                    let clock = DateComponents(hour: minuteOfDay / 60, minute: minuteOfDay % 60, second: 0)
                    date = calendar.nextDate(after: date.addingTimeInterval(-1), matching: clock,
                                             matchingPolicy: .nextTime) ?? date
                }
                if date > now && date > (item.snoozedUntil ?? .distantPast) {
                    scheduled.append(Self(item: item, hours: hours, date: date))
                }
            }
            if let date = item.snoozedUntil, date > now {
                scheduled.append(Self(item: item, hours: 0, date: date))
            }
        }
        scheduled.sort {
            if $0.date != $1.date { return $0.date < $1.date }
            if $0.hours != $1.hours { return $0.hours < $1.hours }
            return $0.id < $1.id
        }
        guard merge else { return Array(scheduled.prefix(limit)) }
        // 同站同档位在 15 分钟内合并。名额不足时同一时间段跨站合并，不提前发送。
        func combined(_ input: [Self], acrossStations: Bool) -> [Self] {
            var result: [Self] = []
            var positions: [String: Int] = [:]
            for reminder in input {
                // 空站名按平台/「短信」合并，与列表分组口径一致。
                let station = reminder.item.station.isEmpty
                    ? (reminder.item.platform == .other ? "短信" : reminder.item.platformRaw)
                    : reminder.item.station
                let key = "\(reminder.hours)|" + (acrossStations ? "*" : station)
                guard reminder.hours != 0 else {
                    result.append(reminder)
                    continue
                }
                if let index = positions[key],
                   result[index].date.timeIntervalSince(reminder.date) <= 900 {
                    result[index].count += reminder.count
                    result[index].mixedStations = result[index].mixedStations || station != result[index].item.station
                } else {
                    positions[key] = result.count
                    result.append(reminder)
                }
            }
            return result
        }
        var grouped = combined(scheduled.reversed(), acrossStations: false)
        if grouped.count > limit { grouped = combined(grouped, acrossStations: true) }
        return Array(grouped.reversed().prefix(limit))
    }
}
