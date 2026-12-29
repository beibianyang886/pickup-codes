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
    /// 自助取件柜柜号，如 "1号柜"、"2号柜"、"6号格"；无柜号为空串。
    /// 旧版 JSON 无此字段时容错解码为空串，加载时再从 rawText 回填。
    var locker = ""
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
    var pinned = false
    var freeUntil: Date?
    var aiParsed = false

    var platform: PickupPlatform {
        get { PickupPlatform(rawValue: platformRaw) ?? .other }
        set { platformRaw = newValue.rawValue }
    }

    init(uuid: UUID = UUID(),
         code: String,
         station: String = "",
         locker: String = "",
         carrier: String = "",
         platform: PickupPlatform = .other,
         createdAt: Date = Date(),
         isPickedUp: Bool = false,
         pickedUpAt: Date? = nil,
         note: String = "",
         rawText: String = "", freeUntil: Date? = nil, aiParsed: Bool = false) {
        self.uuid = uuid
        self.code = code
        self.station = station
        self.locker = locker
        self.carrier = carrier
        self.platformRaw = platform.rawValue
        self.createdAt = createdAt
        self.isPickedUp = isPickedUp
        self.pickedUpAt = pickedUpAt
        self.note = note
        self.rawText = rawText
        self.freeUntil = freeUntil
        self.aiParsed = aiParsed
    }

    // 容错解码：旧备份 / 未来字段缺失时给默认值，不整批失败。
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        uuid = try c.decodeIfPresent(UUID.self, forKey: .uuid) ?? UUID()
        code = try c.decodeIfPresent(String.self, forKey: .code) ?? ""
        station = try c.decodeIfPresent(String.self, forKey: .station) ?? ""
        locker = try c.decodeIfPresent(String.self, forKey: .locker) ?? ""
        carrier = try c.decodeIfPresent(String.self, forKey: .carrier) ?? ""
        platformRaw = try c.decodeIfPresent(String.self, forKey: .platformRaw)
            ?? PickupPlatform.other.rawValue
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        isPickedUp = try c.decodeIfPresent(Bool.self, forKey: .isPickedUp) ?? false
        pickedUpAt = try c.decodeIfPresent(Date.self, forKey: .pickedUpAt)
        note = try c.decodeIfPresent(String.self, forKey: .note) ?? ""
        snoozedUntil = try c.decodeIfPresent(Date.self, forKey: .snoozedUntil)
        pinned = try c.decodeIfPresent(Bool.self, forKey: .pinned) ?? false
        freeUntil = try c.decodeIfPresent(Date.self, forKey: .freeUntil)
        aiParsed = try c.decodeIfPresent(Bool.self, forKey: .aiParsed) ?? false
        deletedAt = try c.decodeIfPresent(Date.self, forKey: .deletedAt)
        rawText = try c.decodeIfPresent(String.self, forKey: .rawText) ?? ""
    }
}


/// 自助取件柜柜号提取与归一：统一存成「1号柜」形式（格/机保留原字，
/// 自助柜/快递柜等长后缀收成「柜」，中文数字转阿拉伯数字）。
/// 带室内/室外区分的存成「2号室内柜」，同码室内外是两件不合并。
/// 放记录层而非解析器：Store 加载回填旧记录时不依赖解析器，
/// 解析器与 AI 结果归一共用同一套口径。
enum LockerLabel {
    private static let number = #"[0-9]{1,2}|[一二两三四五六七八九十]{1,3}|[A-Za-z]"#
    private static let suffix = #"自助取件柜|智能快递柜|自助快递柜|自助柜|快递柜|智能柜|自提柜|包裹柜|取件柜|柜|格|机"#
    /// 室内/室外与柜后缀之间的品牌词（2号室内兔喜快递柜）；只认已知品牌，
    /// 防「2号室内有快递柜」这类句子被误认成柜号。
    private static let brand = #"(?:兔喜生活|兔喜|丰巢|菜鸟|京东|妈妈|多多|小兵|快宝|邻里|溪鸟|康泰|格格|近邻宝|速递易|收件宝|递易|喵站|熊猫快收)?"#
    /// 写法：室内柜号2、柜号3 / 柜号：3号格、
    /// 2号室内兔喜快递柜 / 3号室外快递柜 / 2号室内柜、
    /// 室内2号柜 / 室外1号自助柜、2号自助柜 / 四号柜 / 6号格、
    /// 室内快递柜2号、快递柜2号。
    /// 柜台（服务柜台）、号楼/号门/号店/门牌号不是柜号，排除：
    /// 「春天大道2号楼室内快递柜」「春天大道2号，室内快递柜」都不认。
    private static let patterns: [NSRegularExpression] = [
        #"(室内|室外)\s*(柜|格|机)\s*号\s*[为是：:]?\s*("# + number + #")\s*号?\s*("# + suffix + #")?(?![0-9A-Za-z])"#,
        #"(柜|格|机)\s*号\s*[为是：:]?\s*("# + number + #")\s*号?\s*("# + suffix + #")?(?![0-9A-Za-z])"#,
        #"(?<![0-9A-Za-z])("# + number + #")\s*号\s*(室内|室外)\s*"# + brand + #"\s*("# + suffix + #")(?!台)"#,
        #"(室内|室外)\s*(?<![0-9A-Za-z])("# + number + #")\s*号\s*"# + brand + #"\s*("# + suffix + #")(?!台)"#,
        #"(?<![0-9A-Za-z])("# + number + #")\s*号\s*("# + suffix + #")(?!台)"#,
        #"(室内|室外)\s*"# + brand + #"\s*(?:自助取件柜|自助柜|快递柜|智能柜|自提柜|包裹柜|取件柜)\s*("# + number + #")\s*号(?![0-9楼门店]|室内|室外)"#,
        #"(?:自助取件柜|自助柜|快递柜|智能柜|自提柜|包裹柜|取件柜)\s*("# + number + #")\s*号(?![0-9楼门店]|室内|室外)"#
    ].map { try! NSRegularExpression(pattern: $0) }

    /// 从一段文本里提取第一个柜号；没有返回空串。
    static func extract(from text: String) -> String {
        let folded = text.folding(options: .widthInsensitive, locale: nil)
            .replacingOccurrences(of: "櫃", with: "柜")
            .replacingOccurrences(of: "號", with: "号")
        var candidates: [(location: Int, order: Int, label: String)] = []
        for (order, pattern) in patterns.enumerated() {
            for match in pattern.matches(in: folded, range: NSRange(folded.startIndex..., in: folded)) {
                func group(_ index: Int) -> String? {
                    guard index < match.numberOfRanges,
                          let range = Range(match.range(at: index), in: folded) else { return nil }
                    return String(folded[range])
                }
                let label: String?
                switch order {
                case 0: // 室内柜号2：后缀缺省用标签字
                    label = group(3).flatMap { value(group(2), $0, group(4), location: group(1)) }
                case 1: // 柜号3：后缀缺省用标签字（柜号→柜、格号→格）
                    label = group(2).flatMap { value(group(1), $0, group(3)) }
                case 2: // 2号室内兔喜快递柜
                    label = group(1).flatMap { value(nil, $0, group(3), location: group(2)) }
                case 3: // 室内2号柜
                    label = group(2).flatMap { value(nil, $0, group(3), location: group(1)) }
                case 4: // 2号自助柜
                    label = group(1).flatMap { value(nil, $0, group(2)) }
                case 5: // 室内快递柜2号：后缀恒为柜
                    label = group(2).flatMap { value("柜", $0, nil, location: group(1)) }
                default: // 快递柜2号：后缀恒为柜
                    label = group(1).flatMap { value("柜", $0, nil) }
                }
                if let label {
                    candidates.append((match.range.location, order, label))
                }
            }
        }
        guard let first = candidates.min(by: { ($0.location, $0.order) < ($1.location, $1.order) })
        else { return "" }
        // 同一柜号带室内/室外限定的写法更具体：
        // 「快递柜2号室内柜」不能只取成 2号柜丢掉室内外区分。
        let numberPrefix = first.label.split(separator: "号").first.map(String.init) ?? ""
        if !first.label.contains("室内") && !first.label.contains("室外"),
           let qualified = candidates
               .filter({ $0.label.hasPrefix(numberPrefix + "号")
                   && ($0.label.contains("室内") || $0.label.contains("室外")) })
               .min(by: { ($0.location, $0.order) < ($1.location, $1.order) }) {
            return qualified.label
        }
        return first.label
    }

    /// AI 返回的 locker 字段归一：容忍「柜号1」「一号柜」「2号自助柜」
    /// 「2号室内柜」「室内2号」与裸数字/字母「1」「A」；
    /// 认不出的形态丢弃为空串，不整条失败。
    static func normalized(_ raw: String?) -> String {
        let trimmed = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: .widthInsensitive, locale: nil)
        guard !trimmed.isEmpty else { return "" }
        let extracted = extract(from: trimmed)
        if !extracted.isEmpty { return extracted }
        // AI 可能只回「2号室内」「室内2号」，缺柜字也认。
        let bare = try! NSRegularExpression(
            pattern: #"^(室内|室外)?\s*("# + number + #")\s*号\s*(室内|室外)?$"#)
        if let match = bare.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)) {
            func group(_ index: Int) -> String? {
                guard let range = Range(match.range(at: index), in: trimmed) else { return nil }
                return String(trimmed[range])
            }
            if let location = group(1) ?? group(3), let rawNumber = group(2),
               let label = value("柜", rawNumber, nil, location: location) {
                return label
            }
        }
        if let label = value("柜", trimmed, nil) { return label }
        if trimmed.count == 2, trimmed.hasSuffix("柜"),
           let label = value("柜", String(trimmed.dropLast()), nil) { return label }
        return ""
    }

    /// 数字（阿拉伯/中文/字母）+ 后缀拼成规范柜号；数字形态不合法返回 nil。
    /// location 为室内/室外时拼成「2号室内柜」。
    private static func value(_ label: String?, _ rawNumber: String, _ rawSuffix: String?,
                              location: String? = nil) -> String? {
        guard let number = converted(rawNumber) else { return nil }
        let suffix: String
        switch rawSuffix {
        case "格": suffix = "格"
        case "机": suffix = "机"
        case nil: suffix = (label == "格" || label == "机") ? label! : "柜"
        default: suffix = "柜"
        }
        return "\(number)号\(location ?? "")\(suffix)"
    }

    private static func converted(_ raw: String) -> String? {
        let digits: [Character: Int] = ["零": 0, "一": 1, "二": 2, "两": 2, "三": 3,
                                        "四": 4, "五": 5, "六": 6, "七": 7, "八": 8, "九": 9]
        if raw.count == 1, let letter = raw.first, letter.isASCII, letter.isLetter {
            return raw.uppercased()
        }
        if let arabic = Int(raw), (0...99).contains(arabic) { return String(arabic) }
        if raw.contains("十") {
            let parts = raw.split(separator: "十", omittingEmptySubsequences: false)
            guard parts.count == 2, parts[0].count <= 1, parts[1].count <= 1,
                  parts[0].first.map({ digits[$0] != nil }) ?? true,
                  parts[1].first.map({ digits[$0] != nil }) ?? true else { return nil }
            let tens = parts[0].first.flatMap { digits[$0] } ?? 1
            let ones = parts[1].first.flatMap { digits[$0] } ?? 0
            return String(tens * 10 + ones)
        }
        if raw.count == 1, let digit = raw.first.flatMap({ digits[$0] }) {
            return String(digit)
        }
        return nil
    }
}

extension PickupCode {
    /// 旧记录回填：locker 为空且原始短信里有柜号时补上，其余原样返回。
    /// Store 加载 codes 后对每条调用；已落盘的 locker 不被原文覆盖。
    func backfilledLocker() -> PickupCode {
        guard locker.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return self }
        let found = LockerLabel.extract(from: rawText)
        guard !found.isEmpty else { return self }
        var copy = self
        copy.locker = found
        return copy
    }
}

/// 驿站名相容判断：品牌泛称（「丰巢快递柜」「菜鸟驿站」）不是具体门店，
/// 催取短信只写品牌时应与同品牌的具体门店（「东门丰巢快递柜」）视为
/// 可能同一件，而不是新开一个品牌站；不同品牌泛称之间仍是不同站。
enum StationName {
    /// 泛称 -> 品牌核心词，具体站名含核心词才相容。
    private static let genericCores: [(name: String, core: String)] = [
        ("丰巢快递柜", "丰巢"), ("菜鸟驿站", "菜鸟"), ("妈妈驿站", "妈妈"),
        ("多多驿站", "多多"), ("兔喜生活", "兔喜"), ("兔喜快递超市", "兔喜"),
        ("小兵驿站", "小兵"), ("蓝店驿站", "蓝店"), ("熊猫快收", "熊猫快收"),
        ("驿收发", "驿收发"), ("速递易", "速递易"), ("中邮驿站", "中邮"),
        ("邮政驿站", "邮政"), ("快递柜", "快递柜"), ("自提柜", "自提柜"),
        ("智能柜", "智能柜"), ("包裹柜", "包裹柜"), ("快递超市", "快递超市"),
        ("代收点", "代收点"), ("驿站", "驿站")
    ]

    static func isGeneric(_ station: String) -> Bool {
        let name = PickupCode.normalizedStation(station)
        return genericCores.contains { PickupCode.normalizedStation($0.name) == name }
    }

    /// 两站名是否可能指同一门店：相等、一边为空、或一边为泛称且
    /// 另一边含其品牌核心词。两边都是具体门店且不同则不相容。
    static func compatible(_ first: String, _ second: String) -> Bool {
        let a = PickupCode.normalizedStation(first)
        let b = PickupCode.normalizedStation(second)
        if a == b || a.isEmpty || b.isEmpty { return true }
        for entry in genericCores {
            let generic = PickupCode.normalizedStation(entry.name)
            if a == generic && b.contains(entry.core) { return true }
            if b == generic && a.contains(entry.core) { return true }
        }
        return false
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

extension PickupCode {
    var stationGroupKey: String {
        let name = station.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty { return "platform:" + (platform == .other ? "短信" : platformRaw) }
        return "station:" + Self.normalizedStation(name)
    }

    static func normalizedStation(_ name: String) -> String {
        name.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            .folding(options: [.widthInsensitive, .caseInsensitive], locale: nil)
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

        /// 到站时展开当前驿站的所有待取件，不沿用搜索过滤条件。
        func expanded(in codes: [PickupCode], aliases: StationAliases, order: PickupOrder) -> StationGroup {
            let all = codes.lazy.filter { !$0.isPickedUp }.map(aliases.projected)
                .filter { $0.stationGroupKey == key }.sorted(by: order.precedes)
            return StationGroup(key: key, station: station, items: all)
        }

        /// 固定本次取件范围，手动翻到中间后也能回绕到前面的未取件。
        func nextPending(after page: Int, pending: Set<UUID>) -> Int? {
            guard items.indices.contains(page) else { return nil }
            for step in 1..<items.count {
                let next = (page + step) % items.count
                if pending.contains(items[next].uuid) { return next }
            }
            return nil
        }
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

    init(_ items: [PickupCode], query: String, status: StatusFilter, platform: PickupPlatform?,
         aliases: StationAliases = StationAliases(), order: PickupOrder? = nil) {
        let words = query.split(whereSeparator: \.isWhitespace).map { token in
            let word = String(token).folding(options: .widthInsensitive, locale: nil)
            let compact = word.filter { !"-−‐‑–—".contains($0) }
            let needsFolding = word.unicodeScalars.contains { $0.isASCII && $0.properties.isAlphabetic }
            return (word, compact, needsFolding)
        }
        var indexes: [String: Int] = [:]
        for item in items {
            if status == .pending && item.isPickedUp || status == .done && !item.isPickedUp { continue }
            if let platform, item.platform != platform { continue }
            if !words.isEmpty {
                if Task.isCancelled { break }
                let matches = words.allSatisfy { word, compact, needsFolding in
                    func contains(_ field: String) -> Bool {
                        guard !field.isEmpty else { return false }
                        if !needsFolding && !word.contains(where: { $0.isASCII }) {
                            return field.contains(word)
                        }
                        return field.range(of: word, options: [.caseInsensitive, .widthInsensitive]) != nil
                    }
                    if contains(item.code) || contains(item.station) || contains(item.locker) || (!aliases.names.isEmpty && contains(aliases.name(item.station))) || contains(item.carrier)
                        || contains(item.platformRaw) || contains(item.note)
                        || (item.station.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            && item.platform == .other && contains("短信")) { return true }
                    guard !compact.isEmpty, compact.contains(where: \.isNumber) else { return false }
                    return item.code.filter { !"-－−‐‑–—".contains($0) }
                        .range(of: compact, options: [.caseInsensitive, .widthInsensitive]) != nil
                }
                guard matches else { continue }
            }
            if item.isPickedUp {
                done.append(item)
                continue
            }
            pendingCount += 1
            let item = aliases.projected(item)
            var station = item.station.trimmingCharacters(in: .whitespacesAndNewlines)
            let key = item.stationGroupKey
            if station.isEmpty { station = item.platform == .other ? "短信" : item.platformRaw }
            if let index = indexes[key] {
                groups[index].items.append(item)
            } else {
                indexes[key] = groups.count
                groups.append(StationGroup(key: key, station: station, items: [item]))
            }
        }
        if let order {
            for i in groups.indices { groups[i].items.sort(by: order.precedes) }
            groups.sort { order.precedes($0.items[0], $1.items[0]) }
        } else if let index = indexes["platform:短信"], index != groups.count - 1 {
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

/// 本地时间的左闭右开区间。起止相同表示空时段。
struct ActivityWindow: Equatable {
    let start: Int
    let end: Int

    func contains(_ date: Date, calendar: Calendar = .current) -> Bool {
        let minute = calendar.component(.hour, from: date) * 60 + calendar.component(.minute, from: date)
        return start <= end ? (minute >= start && minute < end) : (minute >= start || minute < end)
    }

    func nextBoundary(after date: Date, calendar: Calendar = .current) -> Date? {
        guard start != end else { return nil }
        let next = contains(date, calendar: calendar) ? end : start
        guard (0..<1440).contains(next) else { return nil }
        let time = DateComponents(hour: next / 60, minute: next % 60, second: 0)
        return calendar.nextDate(after: date, matching: time, matchingPolicy: .nextTime)
    }
}

struct PickupReminder {
    let item: PickupCode
    let hours: Int
    let date: Date
    var additionalIDs: [String] = []
    var count: Int { 1 + additionalIDs.count }
    var mixedStations = false
    static let prefix = "pickup-timeout-"
    var id: String { Self.prefix + item.uuid.uuidString + "-\(hours)h" }

    /// iOS 有待处理通知数量限制，先安排最近到期的档位。
    static func plan(_ items: [PickupCode], now: Date, limit: Int,
                     minuteOfDay: Int? = nil, merge: Bool = true,
                     calendar: Calendar = .current, deadlineMinutes: Int = 60, pendingGroups: [String: Date] = [:]) -> [Self] {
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
                guard date > (item.snoozedUntil ?? .distantPast) else { continue }
                // 原始时刻已过但原合并通知仍待发时，保留这一件，避免重开应用漏件。
                if date <= now {
                    let id = Self(item: item, hours: hours, date: date).id
                    guard let held = pendingGroups[id], held > now, held.timeIntervalSince(date) <= 1800 else { continue }
                    date = held
                }
                if date > now {
                    scheduled.append(Self(item: item, hours: hours, date: date))
                }
            }
            if let deadline = item.freeUntil, deadlineMinutes > 0 {
                let warning = deadline.addingTimeInterval(-Double(deadlineMinutes * 60))
                // 稍后提醒期间不响免费期提醒，与 24/48h 档位口径一致。
                if warning > now, warning > (item.snoozedUntil ?? .distantPast) {
                    scheduled.append(Self(item: item, hours: -1, date: warning))
                } else if deadline > now, deadline > (item.snoozedUntil ?? .distantPast) {
                    scheduled.append(Self(item: item, hours: -2, date: deadline))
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
                let station = reminder.item.stationGroupKey
                let key = "\(reminder.hours)|" + (acrossStations ? "*" : station)
                guard reminder.hours > 0 else {
                    result.append(reminder)
                    continue
                }
                if let index = positions[key],
                   result[index].date.timeIntervalSince(reminder.date) <= 900 {
                    result[index].additionalIDs.append(reminder.id)
                    result[index].additionalIDs.append(contentsOf: reminder.additionalIDs)
                    result[index].mixedStations = result[index].mixedStations || reminder.mixedStations || station != result[index].item.stationGroupKey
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
