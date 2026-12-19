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

    // MARK: - 通用预置规则

    /// 通用规则包：常见驿站品牌与平台归类、营销短信屏蔽词。
    /// 顺序即优先级（后命中覆盖先命中）：驿站品牌在前，
    /// 短信明写的平台名在后，避免「菜鸟驿站的拼多多包裹」归错平台。
    static let presetRules: [Rule] = [
        .init(keyword: "多多驿站", station: "", platform: "拼多多"),
        .init(keyword: "菜鸟驿站", station: "", platform: "淘宝/菜鸟"),
        .init(keyword: "京东派", station: "", platform: "京东"),
        .init(keyword: "京东驿站", station: "", platform: "京东"),
        .init(keyword: "丰巢", station: "丰巢柜"),
        .init(keyword: "妈妈驿站", station: "妈妈驿站"),
        .init(keyword: "兔喜生活", station: "兔喜生活"),
        .init(keyword: "多多买菜", station: "", platform: "拼多多"),
        .init(keyword: "拼多多", station: "", platform: "拼多多"),
        .init(keyword: "天猫", station: "", platform: "淘宝/菜鸟"),
        .init(keyword: "淘宝", station: "", platform: "淘宝/菜鸟"),
        .init(keyword: "京东快递", station: "", platform: "京东"),
        .init(keyword: "京东物流", station: "", platform: "京东"),
        .init(keyword: "抖音电商", station: "", platform: "抖音"),
        .init(keyword: "抖音", station: "", platform: "抖音"),
    ]

    static let presetBlocklist = ["退订", "优惠券", "抽奖", "贷款",
                                  "信用卡", "积分兑换", "免费领取", "限时秒杀"]

    /// 一键导入通用规则：与现有规则合并去重，返回新增条数。
    @discardableResult
    static func importPreset() -> (rules: Int, blocked: Int) {
        var merged = rules
        var known = Set(merged.map { [$0.keyword, $0.station, $0.platform] })
        var addedRules = 0
        for rule in presetRules
        where known.insert([rule.keyword, rule.station, rule.platform]).inserted {
            merged.append(rule)
            addedRules += 1
        }
        var words = blocklist
        var addedBlocked = 0
        for word in presetBlocklist where !words.contains(word) {
            words.append(word)
            addedBlocked += 1
        }
        rules = merged
        blocklist = words
        return (addedRules, addedBlocked)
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
