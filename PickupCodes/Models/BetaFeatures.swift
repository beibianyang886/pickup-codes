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
    static func detect(_ text: String, now: Date = Date(), calendar: Calendar = .current) -> Date? {
        let input = text.folding(options: .widthInsensitive, locale: nil)
        if let relative = relativeDayDeadline(input, now: now, calendar: calendar) {
            return relative
        }
        // 「48小时后开始收费」：收费起点明确，按导入时刻起算；
        // 「免费保管24小时」无明确起点仍不猜（见下方注释）。
        if let hours = firstNumber(pattern: #"(\d{1,3})\s*小时后(?:开始)?收费"#, in: input),
           (1...720).contains(hours) {
            return now.addingTimeInterval(TimeInterval(hours) * 3600)
        }
        // 「12月27日前未取将退回」：明确月日+退回语境，无时刻按当日 23:59。
        if let returned = returnDeadline(input, now: now, calendar: calendar) {
            return returned
        }
        let pattern = #"(?:免费(?:保管|存放|保存|寄存)?(?:期)?(?:截止至|截至|到期时间|截止|至|到)|收费开始时间)[为是: ]*(?:(\d{4})[年/-])?(\d{1,2})[月/-](\d{1,2})日?\s*(\d{1,2}):(\d{2})(?!\d)"#
        guard let re = try? NSRegularExpression(pattern: pattern),
              let match = re.firstMatch(in: input, range: NSRange(input.startIndex..., in: input)) else { return nil }
        func number(_ i: Int) -> Int? {
            Range(match.range(at: i), in: input).flatMap { Int(input[$0]) }
        }
        guard let month = number(2), let day = number(3), let hour = number(4), let minute = number(5) else { return nil }
        var year = number(1) ?? calendar.component(.year, from: now)
        if number(1) == nil && month == 1 && calendar.component(.month, from: now) == 12 { year += 1 }
        let parts = DateComponents(year: year, month: month, day: day, hour: hour, minute: minute)
        guard parts.isValidDate(in: calendar), let date = calendar.date(from: parts),
              date >= now.addingTimeInterval(-86400), date < now.addingTimeInterval(366 * 86400) else { return nil }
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
    private static func relativeDayDeadline(_ input: String, now: Date, calendar: Calendar) -> Date? {
        let pattern = #"(?:(?:免费(?:保管|存放|保存|寄存)?(?:期)?(?:截止至|截至|截止|至|到)?|请于|请在|务必于|最迟|截止至|截至)[为是: ]*)(今天|今日|今晚|明天|明日|明早|明晚|后天)\s*(上午|下午|晚上|晚|中午)?\s*(\d{1,2})(?:[:：](\d{2})|[点时](半|(\d{1,2})分?)?)(?!\d)"#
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
        // 下午/晚上/中午/今晚/明晚的 1–11 点按 13–23 点理解
        // （明天中午1点=13:00）；上午/明早保持原值。
        let period = Range(match.range(at: 2), in: input).map { String(input[$0]) }
        let dayWord = String(input[dayRange])
        if (period == "下午" || period == "晚上" || period == "晚" || period == "中午"
            || dayWord == "今晚" || dayWord == "明晚"),
           (1...11).contains(hour) { hour += 12 }
        guard (0...23).contains(hour), (0...59).contains(minute) else { return nil }
        let offset = ["今天": 0, "今日": 0, "今晚": 0, "明天": 1, "明日": 1, "明早": 1, "明晚": 1, "后天": 2][dayWord] ?? 0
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
            let codes = rows.map { [Self.safe($0.carrier),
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
