import Foundation

/// 用户确认的别名仅影响分组，不改写原始驿站名或合并包裹。
struct StationAliases: Equatable {
    static let preference = "station.alias.v1"
    var names: [String: String] = [:]

    static func load() -> Self {
        Self(names: UserDefaults.standard.dictionary(forKey: preference) as? [String: String] ?? [:])
    }

    func name(_ original: String) -> String {
        guard !names.isEmpty, !original.isEmpty else { return original }
        return names[PickupCode.normalizedStation(original)] ?? original
    }

    func projected(_ item: PickupCode) -> PickupCode {
        var copy = item
        copy.station = name(item.station)
        return copy
    }

    mutating func assign(_ sources: [String], to destination: String) {
        let label = destination.trimmingCharacters(in: .whitespacesAndNewlines)
        let target = PickupCode.normalizedStation(label)
        guard !target.isEmpty else { return }
        let keys = Set(sources.map(PickupCode.normalizedStation)).subtracting([""])
        // 合并已命名组时拍平映射，保留每个原始门店的独立解绑能力。
        let original = names
        names.removeValue(forKey: target)
        for (key, value) in original where key != target && keys.contains(PickupCode.normalizedStation(value)) {
            names[key] = label
        }
        for key in keys where key != target { names[key] = label }
    }

    static func signature(_ name: String) -> String {
        var result = PickupCode.normalizedStation(name)
        for word in ["菜鸟驿站", "妈妈驿站", "兔喜生活", "多多驿站", "快递超市", "快递代收点", "驿站", "(", ")", " "] {
            result = result.replacingOccurrences(of: word, with: "")
        }
        if result.hasSuffix("店") { result.removeLast() }
        return result
    }
}

enum PickupOrder: String, CaseIterable {
    case smart = "优先到期"
    case newest = "最新入库"
    case oldest = "最早入库"
    case station = "驿站名称"

    func precedes(_ a: PickupCode, _ b: PickupCode) -> Bool {
        if a.pinned != b.pinned { return a.pinned }
        if self == .smart, a.freeUntil != b.freeUntil {
            return (a.freeUntil ?? .distantFuture) < (b.freeUntil ?? .distantFuture)
        }
        if self == .station && a.station != b.station {
            return a.station.localizedStandardCompare(b.station) == .orderedAscending
        }
        return self == .oldest ? a.createdAt < b.createdAt : a.createdAt > b.createdAt
    }
}

enum LockerDeadline {
    /// 识别带明确月日或「今天/明天/后天+时刻」的免费保管截止时间。
    /// 「免费保管24小时」这类相对时长不起算猜测。
    /// 提取分层，互不覆盖：明确的免费截止（免费保管至…）优先，
    /// 其次收费起点，再次退回时间，最后才是「请于…前取件」这类
    /// 通用取件时限。「请于今天17点后取件，免费保管至明天18:00」
    /// 取次日 18:00，不把可取时间当免费截止；
    /// 「免费保管至12月21日18:00，12月24日前未取将退回」取 21 日。
    static func detect(_ text: String, now: Date = Date(), calendar: Calendar = .current) -> Date? {
        let input = text.folding(options: .widthInsensitive, locale: nil)
        if let explicit = relativeDayDeadline(input, explicitOnly: true, now: now, calendar: calendar) {
            return explicit
        }
        if let absolute = absoluteDeadline(input, now: now, calendar: calendar) {
            return absolute
        }
        // 「48小时后开始收费」：收费起点明确，按导入时刻起算；
        // 「免费保管24小时」无明确起点仍不猜。
        if let hours = firstNumber(pattern: #"(\d{1,3})\s*小时后(?:开始)?收费"#, in: input),
           (1...720).contains(hours) {
            return now.addingTimeInterval(TimeInterval(hours) * 3600)
        }
        // 「12月27日前未取将退回」：明确月日+退回语境，无时刻按当日 23:59。
        // 只在没有明确免费截止时才用退回时间兜底。
        if let returned = returnDeadline(input, now: now, calendar: calendar) {
            return returned
        }
        return relativeDayDeadline(input, explicitOnly: false, now: now, calendar: calendar)
    }

    /// 「免费保管至12月21日18:00」「收费开始时间12月21日18:00」式明确月日时刻。
    private static func absoluteDeadline(_ input: String, now: Date, calendar: Calendar) -> Date? {
        let pattern = #"(?:免费(?:保管|存放|保存|寄存)?(?:期)?(?:截止至|截至|到期时间|截止|至|到)|收费开始时间)[为是: ]*(?:(\d{4})[年/-])?(\d{1,2})[月/-](\d{1,2})日?\s*(\d{1,2}):(\d{2})(?!\d)"#
        guard let re = try? NSRegularExpression(pattern: pattern),
              let match = re.firstMatch(in: input, range: NSRange(input.startIndex..., in: input)) else { return nil }
        func number(_ i: Int) -> Int? {
            Range(match.range(at: i), in: input).flatMap { Int(input[$0]) }
        }
        guard let month = number(2), let day = number(3), var hour = number(4), let minute = number(5) else { return nil }
        // 「12月21日24:00」即次日 00:00，跨月靠日历顺延。
        let nextDay = hour == 24 && minute == 0
        if nextDay { hour = 0 }
        var year = number(1) ?? calendar.component(.year, from: now)
        if number(1) == nil && month == 1 && calendar.component(.month, from: now) == 12 { year += 1 }
        let parts = DateComponents(year: year, month: month, day: day, hour: hour, minute: minute)
        guard parts.isValidDate(in: calendar), var date = calendar.date(from: parts) else { return nil }
        if nextDay {
            guard let shifted = calendar.date(byAdding: .day, value: 1, to: date) else { return nil }
            date = shifted
        }
        guard date >= now.addingTimeInterval(-86400), date < now.addingTimeInterval(366 * 86400) else { return nil }
        return date
    }

    private static func firstNumber(pattern: String, in input: String) -> Int? {
        guard let re = try? NSRegularExpression(pattern: pattern),
              let match = re.firstMatch(in: input, range: NSRange(input.startIndex..., in: input)),
              let range = Range(match.range(at: 1), in: input) else { return nil }
        return Int(input[range])
    }

    private static func returnDeadline(_ input: String, now: Date, calendar: Calendar) -> Date? {
        let pattern = #"(?:(\d{4})[年/-])?(\d{1,2})[月/-](\d{1,2})日?(?:\s*(\d{1,2}):(\d{2}))?\s*前?(?:未取|未领取|逾期|将退回|退回|将被退回)"#
        guard let re = try? NSRegularExpression(pattern: pattern),
              let match = re.firstMatch(in: input, range: NSRange(input.startIndex..., in: input)) else { return nil }
        func number(_ i: Int) -> Int? {
            Range(match.range(at: i), in: input).flatMap { Int(input[$0]) }
        }
        guard let month = number(2), let day = number(3) else { return nil }
        var year = number(1) ?? calendar.component(.year, from: now)
        if number(1) == nil && month == 1 && calendar.component(.month, from: now) == 12 { year += 1 }
        let parts = DateComponents(year: year, month: month, day: day,
                                   hour: number(4) ?? 23, minute: number(5) ?? 59)
        guard parts.isValidDate(in: calendar), let date = calendar.date(from: parts),
              date >= now.addingTimeInterval(-86400), date < now.addingTimeInterval(366 * 86400) else { return nil }
        return date
    }

    /// 「免费保管至明天18:00」「明天上午9点」「今晚22点」等相对日写法，按导入时刻换算。
    /// explicitOnly 时只认带「免费…至/到」的明确免费截止，
    /// 「请于今天17点后取件」这类可取时间不抢先；通用写法作最后兜底。
    private static func relativeDayDeadline(_ input: String, explicitOnly: Bool,
                                            now: Date, calendar: Calendar) -> Date? {
        let lead = explicitOnly
            ? #"(?:免费(?:保管|存放|保存|寄存)?(?:期)?(?:截止至|截至|截止|至|到)?)"#
            : #"(?:免费(?:保管|存放|保存|寄存)?(?:期)?(?:截止至|截至|截止|至|到)?|请于|请在|务必于|最迟|截止至|截至)"#
        let pattern = lead + #"[为是: ]*(今天|今日|今晚|明天|明日|明早|明晚|后天)\s*(上午|下午|晚上|傍晚|晚|中午|凌晨|早上|早晨)?\s*(\d{1,2})(?:[:：](\d{2})|[点时](半|(\d{1,2})分?)?)(?!\d)"#
        guard let re = try? NSRegularExpression(pattern: pattern),
              let match = re.firstMatch(in: input, range: NSRange(input.startIndex..., in: input)),
              let dayRange = Range(match.range(at: 1), in: input),
              let hourRange = Range(match.range(at: 3), in: input),
              var hour = Int(input[hourRange]) else { return nil }
        let minute: Int
        if Range(match.range(at: 5), in: input).map({ String(input[$0]) }) == "半" {
            minute = 30
        } else {
            let minuteText = Range(match.range(at: 4), in: input).map { String(input[$0]) }
                ?? Range(match.range(at: 6), in: input).map { String(input[$0]) }
            minute = minuteText.flatMap(Int.init) ?? 0
        }
        let period = Range(match.range(at: 2), in: input).map { String(input[$0]) }
        let dayWord = String(input[dayRange])
        var offset = ["今天": 0, "今日": 0, "今晚": 0, "明天": 1, "明日": 1, "明早": 1, "明晚": 1, "后天": 2][dayWord] ?? 0
        // 「今晚12点」「明天晚上12点」是午夜次日 00:00，不是中午 12:00；
        // 「24:00」同理顺延一天。上午/中午 12 点仍是 12:00。
        let evening = period == "晚上" || period == "傍晚" || period == "晚"
            || dayWord == "今晚" || dayWord == "明晚"
        if hour == 24 && minute == 0 {
            hour = 0
            offset += 1
        } else if evening && hour == 12 && minute == 0 {
            hour = 0
            offset += 1
        } else if (period == "下午" || period == "中午" || evening),
                  (1...11).contains(hour) {
            // 下午/晚上/中午/今晚/明晚的 1–11 点按 13–23 点理解
            // （明天中午1点=13:00）；上午/凌晨/明早保持原值。
            hour += 12
        }
        guard (0...23).contains(hour), (0...59).contains(minute) else { return nil }
        guard let day = calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: now)),
              let date = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day),
              date >= now.addingTimeInterval(-86400) else { return nil }
        return date
    }
}

struct PickupShare: Identifiable {
    let id = UUID()
    let items: [PickupCode]

    /// 仅把待取码、网点和快递公司写入分享内容。
    init(_ source: [PickupCode]) {
        items = source.filter { !$0.isPickedUp && $0.deletedAt == nil }
    }

    static func safe(_ text: String) -> String {
        text.split(whereSeparator: \.isNewline).joined(separator: " ")
            .replacingOccurrences(of: #"1[3-9]\d{9}"#, with: "••••", options: .regularExpression)
    }

    var text: String {
        var labels: [String] = []
        var seen = Set<String>()
        let groups = Dictionary(grouping: items) { item -> String in
            let key = item.stationGroupKey
            if seen.insert(key).inserted { labels.append(key) }
            return key
        }
        return labels.compactMap { label -> String? in
            guard let rows = groups[label], let first = rows.first else { return nil }
            let title = Self.safe(first.station.isEmpty ? first.platformRaw : first.station)
            // 取件码本身不做手机号脱敏（11 位码会被误伤），只去换行。
            // 柜号必须带上：同站同码分属室内/室外柜时，代取人靠柜号分辨。
            let codes = rows.map { [Self.safe($0.carrier), Self.safe($0.locker),
                                    $0.code.split(whereSeparator: \.isNewline).joined(separator: " ")]
                .filter { !$0.isEmpty }.joined(separator: "  ") }
            return "\(title) · \(rows.count) 件\n" + codes.joined(separator: "\n")
        }.joined(separator: "\n\n")
    }
}

/// 星标提醒：首次打开 App 时只提醒一次（新安装首次启动；
/// 老用户升级到含此功能版本后的首次打开也算一次），之后永不再弹。
/// 预告式文案，不等用满天数/导入次数，也没有稍后再问。
enum StarPrompt {
    static let repoURL = URL(string: "https://github.com/beibianyang886/pickup-codes")!
    private static let shownKey = "starPrompt.shownOnce"

    static func shouldShow(defaults: UserDefaults = .standard) -> Bool {
        !defaults.bool(forKey: shownKey)
    }

    /// 弹窗真正呈现时立刻落标记：无论点知道了还是去看看，
    /// 都只弹这一次；呈现前被其他弹窗挡住则不落标记，下次进主界面再弹。
    static func markShown(defaults: UserDefaults = .standard) {
        defaults.set(true, forKey: shownKey)
    }
}

// MARK: - 驿站营业时间与关门提醒

/// 单个驿站的营业时间设置。时刻一律存「当日分钟数」0..<1440，
/// 关门 00:30 存 30（次日凌晨关门），与 ActivityWindow 口径一致。
struct StationHours: Codable, Equatable {
    /// 展示名（别名归一后的驿站名）；无待取件时列表靠它显示。
    var name: String = ""
    /// 开门时刻（可选，仅展示，不参与提醒调度）。
    var openMinute: Int?
    /// 关门时刻，必填。
    var closeMinute: Int = 21 * 60 + 30
    /// 提前量（分钟），默认 30，界面提供 15 / 30 / 60。
    var leadMinutes: Int = 30

    init(name: String = "", openMinute: Int? = nil,
         closeMinute: Int = 21 * 60 + 30, leadMinutes: Int = 30) {
        self.name = name
        self.openMinute = openMinute
        self.closeMinute = closeMinute
        self.leadMinutes = leadMinutes
    }

    // 容错解码：旧数据 / 未来字段缺失时给默认值，不整表丢失。
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        openMinute = try c.decodeIfPresent(Int.self, forKey: .openMinute)
        closeMinute = try c.decodeIfPresent(Int.self, forKey: .closeMinute) ?? 21 * 60 + 30
        leadMinutes = try c.decodeIfPresent(Int.self, forKey: .leadMinutes) ?? 30
    }

    /// "21:30" 形式的时刻文本（关门 / 开门展示共用）。
    static func clockText(_ minute: Int) -> String {
        let value = ((minute % 1440) + 1440) % 1440
        return String(format: "%02d:%02d", value / 60, value % 60)
    }

    var closeText: String { Self.clockText(closeMinute) }
}

/// 驿站营业时间的存取：整表 JSON 存 UserDefaults，
/// 键为别名归一 + 规范化后的驿站名（见 `key(for:aliases:)`）。
enum StationHoursSettings {
    static let preference = "station.hours.v1"

    /// 驿站名的存储键：先经别名归一，再做与分组一致的规范化
    /// （去多余空白、全半角与大小写折叠），保证设置与待取件对得上。
    static func key(for station: String, aliases: StationAliases) -> String {
        PickupCode.normalizedStation(aliases.name(station))
    }

    static func load(defaults: UserDefaults = .standard) -> [String: StationHours] {
        guard let data = defaults.data(forKey: preference),
              let table = try? JSONDecoder().decode([String: StationHours].self, from: data)
        else { return [:] }
        return table
    }

    static func save(_ table: [String: StationHours], defaults: UserDefaults = .standard) {
        if table.isEmpty {
            defaults.removeObject(forKey: preference)
        } else if let data = try? JSONEncoder().encode(table) {
            defaults.set(data, forKey: preference)
        }
    }

    /// 别名变更时把营业时间迁到新键下：改别名前按原站名存的设置
    /// 不能因为展示名变了就失效（关门提醒整条消失）。
    /// 新键已有设置时以新键为准，旧键条目移除，避免同站两份设置打架。
    static func migrated(_ table: [String: StationHours],
                         from oldKeys: [String], to newKey: String,
                         name: String) -> [String: StationHours] {
        var result = table
        let moving = oldKeys.filter { $0 != newKey }
        if result[newKey] == nil,
           let found = moving.compactMap({ result[$0] }).first {
            var hours = found
            hours.name = name
            result[newKey] = hours
        }
        for key in moving { result.removeValue(forKey: key) }
        return result
    }

    static func migrate(from oldKeys: [String], to newKey: String, name: String,
                        defaults: UserDefaults = .standard) {
        let table = load(defaults: defaults)
        guard !table.isEmpty else { return }
        save(migrated(table, from: oldKeys, to: newKey, name: name), defaults: defaults)
    }
}

/// 关门提醒的纯逻辑：下一次提醒时刻 + 按站汇总的提醒计划。
/// 调度（本地通知）由 ReminderService 消费计划，每天重复触发；
/// 无待取件或未设置营业时间的驿站不进计划，对应通知随之取消。
enum StationClosingReminder {
    static let prefix = "station-closing-"

    struct Plan: Equatable {
        /// 存储键（归一后的驿站名），通知标识据此稳定生成。
        let key: String
        /// 展示名（别名归一后的驿站名）。
        let station: String
        /// 该站当前待取件数。
        let count: Int
        let hours: StationHours
        /// 下一次提醒时刻（关门前提前量，已过则顺延到明天同一时刻）。
        let fireDate: Date
        var id: String { StationClosingReminder.prefix + key }
        /// 每天重复触发的当日分钟数（关门 - 提前量，跨午夜取模）。
        var fireMinuteOfDay: Int {
            ((hours.closeMinute - hours.leadMinutes) % 1440 + 1440) % 1440
        }
    }

    /// 下一次「关门前提前量」时刻。
    /// - 关门 21:30、提前 30 分钟 → 每天 21:00；今天已过则明天。
    /// - 关门 00:30（凌晨）、提前 30 分钟 → 每天 00:00；
    ///   提前 60 分钟 → 前一晚 23:30。统一按当日分钟数取模，
    ///   再取严格晚于 now 的下一次出现，跨午夜自然成立。
    /// - 时刻或提前量非法（关门不在 0..<1440、提前量不在 0...720）返回 nil。
    static func nextFireDate(closeMinute: Int, leadMinutes: Int,
                             now: Date, calendar: Calendar = .current) -> Date? {
        guard (0..<1440).contains(closeMinute), (0...720).contains(leadMinutes)
        else { return nil }
        let fire = ((closeMinute - leadMinutes) % 1440 + 1440) % 1440
        let time = DateComponents(hour: fire / 60, minute: fire % 60, second: 0)
        return calendar.nextDate(after: now, matching: time, matchingPolicy: .nextTime)
    }

    /// 当前有待取件的驿站（别名归一后分组），供设置列表与计划共用。
    /// 空站名记录不属于任何驿站，不计入。originalKeys 是组内记录
    /// 原站名的存储键：营业时间可能是在改别名前按原站名存的，
    /// 查表时要能回退到原站名，不能改个别名提醒就消失。
    static func pendingStations(_ codes: [PickupCode], aliases: StationAliases)
        -> [(key: String, name: String, count: Int, originalKeys: [String])] {
        var order: [String] = []
        var names: [String: String] = [:]
        var counts: [String: Int] = [:]
        var originals: [String: [String]] = [:]
        for item in codes where !item.isPickedUp && item.deletedAt == nil {
            let display = aliases.name(item.station)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !display.isEmpty else { continue }
            let key = PickupCode.normalizedStation(display)
            if counts[key] == nil {
                order.append(key)
                names[key] = display
            }
            counts[key, default: 0] += 1
            let originalKey = PickupCode.normalizedStation(item.station)
            if !originalKey.isEmpty && originalKey != key
                && !(originals[key] ?? []).contains(originalKey) {
                originals[key, default: []].append(originalKey)
            }
        }
        return order.map {
            (key: $0, name: names[$0] ?? $0, count: counts[$0] ?? 0,
             originalKeys: originals[$0] ?? [])
        }
    }

    /// 查某站的营业时间：先按别名归一键，查不到再按原站名键回退
    /// （改别名前存的设置）。多份时取关门最早的一份先提醒。
    static func hours(key: String, originalKeys: [String],
                      in table: [String: StationHours]) -> StationHours? {
        if let direct = table[key] { return direct }
        return originalKeys.compactMap { table[$0] }
            .min { $0.closeMinute - $0.leadMinutes < $1.closeMinute - $1.leadMinutes }
    }

    /// 生成关门提醒计划：只含「已设置营业时间且仍有待取件」的驿站，
    /// 按下一次提醒时刻升序，超出 limit 时保留最近的。
    static func plan(_ codes: [PickupCode], hours table: [String: StationHours],
                     aliases: StationAliases, now: Date,
                     calendar: Calendar = .current, limit: Int) -> [Plan] {
        guard limit > 0, !table.isEmpty else { return [] }
        var plans: [Plan] = []
        for station in pendingStations(codes, aliases: aliases) {
            guard let hours = hours(key: station.key, originalKeys: station.originalKeys, in: table),
                  let fire = nextFireDate(closeMinute: hours.closeMinute,
                                          leadMinutes: hours.leadMinutes,
                                          now: now, calendar: calendar)
            else { continue }
            plans.append(Plan(key: station.key, station: station.name,
                              count: station.count, hours: hours, fireDate: fire))
        }
        plans.sort {
            if $0.fireDate != $1.fireDate { return $0.fireDate < $1.fireDate }
            return $0.key < $1.key
        }
        return Array(plans.prefix(limit))
    }
}
