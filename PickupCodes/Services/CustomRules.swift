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

    private let mappings: [Rule]
    private let blocked: [String]

    init() {
        mappings = CustomRules.rules.filter { !$0.keyword.isEmpty }
        blocked = CustomRules.blocklist.filter { !$0.isEmpty }
    }

    private init(mappings: [Rule], blocked: [String]) {
        self.mappings = mappings
        self.blocked = blocked
    }

    /// 不带任何自定义规则的空规则集（识别测试对照用）。
    static var none: CustomRules { CustomRules(mappings: [], blocked: []) }

    /// 识别测试的可解释说明：命中了哪些屏蔽词/关键词规则。
    func explain(_ text: String) -> [String] {
        var lines: [String] = []
        for word in blocked where text.contains(word) {
            lines.append("被屏蔽词「\(word)」拦截")
        }
        for rule in mappings where text.contains(rule.keyword) {
            var target = rule.station.isEmpty ? "" : "驿站 \(rule.station)"
            if !rule.platform.isEmpty {
                target += (target.isEmpty ? "" : " · ") + "平台 \(rule.platform)"
            }
            lines.append("命中规则「\(rule.keyword)」→ \(target)")
        }
        return lines
    }

    /// 凭据词不整条拦截：解析器已单独抑制验证码数字，整条拦截会
    /// 把同短信里的真取件码一起误杀（如京东短信附带验证码）。
    private static let credentialWords = ["验证码", "动态密码", "动态口令",
                                          "安全码", "校验码", "一次性密码", "登录码"]

    func blocks(_ text: String) -> Bool {
        blocked.contains {
            !Self.credentialWords.contains($0) && text.contains($0)
        }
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
        .init(keyword: "兔喜快递", station: "兔喜快递超市"),
        .init(keyword: "小兵驿站", station: "小兵驿站"),
        .init(keyword: "蓝店", station: "蓝店驿站"),
        .init(keyword: "熊猫快收", station: "熊猫快收"),
        .init(keyword: "驿收发", station: "驿收发"),
        .init(keyword: "速递易", station: "速递易"),
        .init(keyword: "中邮驿站", station: "中邮驿站"),
        .init(keyword: "邮政驿站", station: "邮政驿站"),
        .init(keyword: "喵站", station: "", platform: "淘宝/菜鸟"),
        .init(keyword: "菜鸟乡村", station: "", platform: "淘宝/菜鸟"),
        // 快递公司名只作兜底归类（放平台名之前，明写平台时以平台为准）
        .init(keyword: "顺丰", station: "", platform: "其他"),
        .init(keyword: "中通快递", station: "", platform: "其他"),
        .init(keyword: "圆通速递", station: "", platform: "其他"),
        .init(keyword: "申通快递", station: "", platform: "其他"),
        .init(keyword: "韵达快递", station: "", platform: "其他"),
        .init(keyword: "极兔速递", station: "", platform: "其他"),
        .init(keyword: "德邦快递", station: "", platform: "其他"),
        .init(keyword: "邮政快递", station: "", platform: "其他"),
        .init(keyword: "EMS", station: "", platform: "其他"),
        .init(keyword: "多多买菜", station: "", platform: "拼多多"),
        .init(keyword: "拼多多", station: "", platform: "拼多多"),
        .init(keyword: "天猫", station: "", platform: "淘宝/菜鸟"),
        .init(keyword: "淘宝", station: "", platform: "淘宝/菜鸟"),
        .init(keyword: "京东快递", station: "", platform: "京东"),
        .init(keyword: "京东物流", station: "", platform: "京东"),
        .init(keyword: "抖音电商", station: "", platform: "抖音"),
        .init(keyword: "抖音", station: "", platform: "抖音"),
        .init(keyword: "闲鱼", station: "", platform: "淘宝/菜鸟"),
        .init(keyword: "快手", station: "", platform: "其他"),
        .init(keyword: "唯品会", station: "", platform: "其他"),
        .init(keyword: "得物", station: "", platform: "其他"),
        .init(keyword: "苏宁易购", station: "", platform: "其他"),
        .init(keyword: "美团优选", station: "", platform: "其他"),
        .init(keyword: "盒马", station: "", platform: "其他"),
        .init(keyword: "小红书", station: "", platform: "其他"),
    ]

    /// 屏蔽词只放取件短信几乎不会出现的强营销词。
    /// 「退订」「优惠券」曾在包内，但正规取件短信常带
    /// 「退订回T」尾巴、也会夹带优惠券广告，会误杀取件码，已移除。
    static let presetBlocklist = ["抽奖", "中奖", "贷款", "借款",
                                  "信用卡", "办卡", "刷单", "博彩",
                                  "积分兑换", "免费领取", "限时秒杀", "代开发票"]

    /// 旧版规则包带入、会误杀取件短信的屏蔽词，重新导入时自动清掉。
    static let riskyBlocklist = ["退订", "优惠券"]

    /// 一键导入通用规则：与现有规则合并去重，返回新增条数。
    @discardableResult
    /// 一键导入/更新通用规则：同关键词的旧规则被通用包覆盖（旧版本
    /// 规则残留会导致归类异常），屏蔽词重置为通用包；用户自建的
    /// 其他关键词规则保留。返回（覆盖/新增规则数，屏蔽词数）。
    static func importPreset() -> (rules: Int, blocked: Int) {
        let presetKeywords = Set(presetRules.map(\.keyword))
        var merged = rules.filter { !presetKeywords.contains($0.keyword) }
        merged += presetRules
        rules = merged
        blocklist = presetBlocklist
        return (presetRules.count, presetBlocklist.count)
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
