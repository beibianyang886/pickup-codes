import Foundation

/// 每次识别读取一次设置，同一批的每条短信独立匹配。
struct CustomRules {
    struct Rule: Codable, Identifiable, Equatable {
        var id = UUID()
        var keyword: String
        var station: String
        var platform: String = ""
    }

    private static let rulesKey = "customRules.rules"
    private static let blocklistKey = "customRules.blocklist"

    static var rules: [Rule] {
        get {
            guard let data = UserDefaults.standard.data(forKey: rulesKey),
                  let decoded = try? JSONDecoder().decode([Rule].self, from: data) else { return [] }
            return decoded
        }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: rulesKey) }
    }

    static var blocklist: [String] {
        get { UserDefaults.standard.stringArray(forKey: blocklistKey) ?? [] }
        set { UserDefaults.standard.set(newValue, forKey: blocklistKey) }
    }

    private let mappings = CustomRules.rules.filter { !$0.keyword.isEmpty }
    private let blocked = CustomRules.blocklist.filter { !$0.isEmpty }

    func blocks(_ text: String) -> Bool {
        blocked.contains { text.contains($0) }
    }

    func apply(_ pickup: ParsedPickup) -> ParsedPickup? {
        guard !blocks(pickup.rawText), !blocked.contains(pickup.code) else { return nil }
        var item = pickup
        for rule in mappings where item.rawText.contains(rule.keyword) {
            if !rule.station.isEmpty { item.station = rule.station }
            if let platform = PickupPlatform(rawValue: rule.platform) { item.platform = platform }
        }
        return item
    }

    // MARK: - 口令分享

    private struct Payload: Codable {
        var rules: [Rule]
        var blocklist: [String]
    }

    static func exportCode() -> String {
        let payload = Payload(rules: rules, blocklist: blocklist)
        guard let data = try? JSONEncoder().encode(payload) else { return "" }
        return data.base64EncodedString()
    }

    static func clean(_ value: String) -> String {
        String(value.trimmingCharacters(in: .whitespacesAndNewlines).prefix(64))
    }

    /// 兼容原有 Base64 口令。先规范化再去重，保留屏蔽词原有顺序。
    static func importCode(_ code: String) -> (rules: Int, blocked: Int)? {
        let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.utf8.count <= 1_048_576, let data = Data(base64Encoded: trimmed),
              let payload = try? JSONDecoder().decode(Payload.self, from: data) else { return nil }
        var merged = rules
        var words = blocklist
        let oldCounts = (merged.count, words.count)
        var known = Set(merged.map { [$0.keyword, $0.station, $0.platform] })
        for rule in payload.rules {
            let keyword = clean(rule.keyword)
            let station = clean(rule.station)
            let platform = PickupPlatform(rawValue: rule.platform)?.rawValue ?? ""
            guard !keyword.isEmpty, !station.isEmpty || !platform.isEmpty,
                  known.insert([keyword, station, platform]).inserted else { continue }
            merged.append(Rule(keyword: keyword, station: station, platform: platform))
        }
        var seen = Set(words)
        for word in payload.blocklist.map(clean) where !word.isEmpty && seen.insert(word).inserted {
            words.append(word)
        }
        rules = merged
        blocklist = words
        return (merged.count - oldCounts.0, words.count - oldCounts.1)
    }
}
