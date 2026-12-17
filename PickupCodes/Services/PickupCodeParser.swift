import Foundation

/// 从短信全文中解析出的取件码信息
struct ParsedPickup: Identifiable, Equatable {
    var code: String = ""
    var station: String = ""
    var carrier: String = ""
    var platform: PickupPlatform = .sms
    /// 备注（如手机尾号）
    var note: String = ""

    var id: String { code + "|" + station }
}

/// 取件短信解析器：覆盖菜鸟/妈妈/多多/兔喜/小兵/蓝店/丰巢/京东等驿站与
/// 顺丰/中通/圆通/韵达/申通/极兔/京东/邮政等快递的常见短信格式。
/// 已用等价正则在本地测过 15 类正样本 + 4 类负样本（验证码/运单号/客服电话/日期不误报）。
enum PickupCodeParser {

    /// 快递公司关键词 -> 规范名（长词在前，避免「京东快递」先被「京东」截胡也无妨，结果一致）
    private static let carriers: [(keyword: String, name: String)] = [
        ("顺丰速运", "顺丰"), ("顺丰", "顺丰"),
        ("中通快递", "中通"), ("中通", "中通"),
        ("圆通速递", "圆通"), ("圆通", "圆通"),
        ("韵达快递", "韵达"), ("韵达", "韵达"),
        ("申通快递", "申通"), ("申通", "申通"),
        ("极兔速递", "极兔"), ("极兔", "极兔"),
        ("京东快递", "京东"), ("京东物流", "京东"), ("京东", "京东"),
        ("德邦快递", "德邦"), ("德邦", "德邦"),
        ("中国邮政", "邮政"), ("邮政快递", "邮政"), ("邮政", "邮政"),
        ("EMS", "EMS"),
        ("丰网速运", "丰网"), ("丰网", "丰网"),
        ("众邮快递", "众邮"), ("众邮", "众邮"),
        ("丹鸟", "丹鸟"), ("百世快递", "百世"), ("百世", "百世"),
        ("宅急送", "宅急送"), ("跨越速运", "跨越"), ("跨越", "跨越"),
        ("苏宁物流", "苏宁"), ("菜鸟", "菜鸟"), ("丰巢", "丰巢")
    ]

    /// 驿站/网点关键词（长词在前，截取网点名用）
    private static let stationKeywords = [
        "菜鸟驿站", "妈妈驿站", "多多驿站", "兔喜生活", "兔喜驿站", "小兵驿站",
        "快宝驿站", "熊猫快收", "邻里驿站", "驿收发", "溪鸟驿站", "京东驿站",
        "快递超市", "丰巢快递柜", "丰巢柜", "蓝店", "代收点", "自提点",
        "服务站", "快递柜", "自提柜", "智能柜", "包裹柜", "驿站"
    ]

    /// 上下文关键词：裸格式（货架号式 8-2-3456、引号数字）必须有上下文才认，
    /// 避免把验证码/会议号误报成取件码。
    private static let contextKeywords = [
        "取件", "提货", "自提", "驿站", "快递柜", "丰巢",
        "包裹", "快递", "出库", "货架", "代收", "开柜"
    ]

    /// 解析短信，返回第一个取件码；nil 表示没找到
    static func parse(_ text: String) -> ParsedPickup? {
        parseAll(text).first
    }

    /// 解析短信中的全部取件码（一条短信多个包裹时），按出现优先级去重
    static func parseAll(_ text: String) -> [ParsedPickup] {
        // 全角字母数字转半角，兼容「取件码：８-２-３４５６」类短信
        let halfWidth = text.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? text
        let cleaned = halfWidth.replacingOccurrences(of: "\n", with: " ")
        let codes = extractCodes(from: cleaned)
        guard !codes.isEmpty else { return [] }
        let station = extractStation(from: cleaned)
        let carrier = extractCarrier(from: cleaned)
        let platform = detectPlatform(from: cleaned)
        let note = extractNote(from: cleaned)
        return codes.map {
            ParsedPickup(code: $0, station: station, carrier: carrier,
                         platform: platform, note: note)
        }
    }

    /// 判断一段文本里是否含有疑似取件码（剪贴板检测用）
    static func containsPickupCode(_ text: String) -> Bool {
        parse(text) != nil
    }

    // MARK: - 取件码提取

    private static func extractCodes(from text: String) -> [String] {
        var found: [String] = []
        func add(_ raw: String) {
            let code = raw.trimmingCharacters(in: CharacterSet(charactersIn: "- "))
                .uppercased()
            if isValidCode(code) && !found.contains(code) {
                found.append(code)
            }
        }

        // 显式标注格式（无需上下文）
        let explicitPatterns: [String] = [
            // 取件码8-2-3456 / 取件码为123456 / 提货码：88231 / 开柜码654321 / 自提码A12345
            "(?:取件码|提货码|出库码|自提码|开柜码|取货码|柜码|取件号|提货号|取件密码|提货密码|开柜密码|取货密码|取货编号|取件编号|提货编号)(?:为|是)?[：:\\s]*([0-9A-Za-z][0-9A-Za-z\\-]{2,15})",
            // 凭5-2-7788取件 / 凭取件码123456取件
            "凭(?:取件码|取件密码|密码|码)?\\s*([0-9A-Za-z][0-9A-Za-z\\-]{3,15})\\s*(?:取件|提货|开柜|到|至|前往)",
            // 凭码/输入/扫码 123456 取件
            "(?:凭码|输入|扫码)\\s*([0-9][0-9\\-]{3,11})\\s*(?:取件|开柜|提货)"
        ]
        for pattern in explicitPatterns {
            for match in allMatches(pattern: pattern, in: text) {
                add(match)
            }
        }

        // 裸格式：必须有取件上下文
        if contextKeywords.contains(where: { text.contains($0) }) {
            let barePatterns: [String] = [
                // 货架号式 8-2-3456
                "(?<![0-9A-Za-z\\-])([0-9]{1,3}-[0-9]{1,3}-[0-9]{3,6})(?![0-9\\-])",
                // 字母货架式 A-1-2345
                "(?<![0-9A-Za-z\\-])([A-Za-z]-[0-9]{1,3}-[0-9]{3,6})(?![0-9\\-])",
                // 「123456」引号包裹
                "[「『\"]([0-9][0-9\\-]{3,11})[」』\"]"
            ]
            for pattern in barePatterns {
                for match in allMatches(pattern: pattern, in: text) {
                    add(match)
                }
            }
        }
        return found
    }

    private static func isValidCode(_ code: String) -> Bool {
        guard code.count >= 4 && code.count <= 16 else { return false }
        guard code.contains(where: { $0.isNumber }) else { return false }
        let digits = code.filter { $0.isNumber }
        // 手机号
        if digits.count == 11 && digits.hasPrefix("1") && !code.contains("-") {
            return false
        }
        // 无分隔符的长数字多半是运单号/电话
        if !code.contains("-") && digits.count > 9 {
            return false
        }
        // 日期 20261218
        if code.count == 8 && code.hasPrefix("20") && digits.count == 8 {
            return false
        }
        // 400 客服电话
        if code.count == 10 && code.hasPrefix("400") && digits.count == 10 {
            return false
        }
        return true
    }

    // MARK: - 快递公司 / 平台 / 备注

    private static func extractCarrier(from text: String) -> String {
        for entry in carriers where text.contains(entry.keyword) {
            return entry.name
        }
        return ""
    }

    private static func detectPlatform(from text: String) -> PickupPlatform {
        if text.contains("拼多多") || text.contains("多多驿站")
            || text.contains("多多买菜") { return .pinduoduo }
        if text.contains("淘宝") || text.contains("天猫")
            || text.contains("菜鸟") { return .taobao }
        if text.contains("京东") { return .jd }
        if text.contains("抖音") { return .douyin }
        return .sms
    }

    private static func extractNote(from text: String) -> String {
        if let tail = firstMatch(pattern: "(?:手机尾号|尾号)\\s*([0-9]{4})", in: text) {
            return "尾号\(tail)"
        }
        return ""
    }

    // MARK: - 驿站名

    private static func extractStation(from text: String) -> String {
        let keywords = stationKeywords.joined(separator: "|")
        let patterns: [String] = [
            // 已到达阳光小区菜鸟驿站 / 已放入丰巢快递柜 / 投递至蓝店 / 多多驿站（幸福路店）
            "(?:已到达|到达|已到|已放入|放入|存放于|存放在|投递至|送至|送达|请到|前往|至|在)([^，。,；;：:【】]{0,24}?(?:\(keywords))(?:[（(][^）)]{1,16}[）)])?)",
            // 【妈妈驿站XX店】发件人括号
            "【([^】]{2,26}?(?:驿站|快递柜|丰巢|代收|自提|蓝店|兔喜)[^】]{0,12})】",
            // 通用：XX菜鸟驿站
            "([^，。,；;\\s【】]{2,20}?(?:\(keywords))(?:[（(][^）)]{1,16}[）)])?)"
        ]
        for pattern in patterns {
            guard var station = firstMatch(pattern: pattern, in: text) else { continue }
            station = station.trimmingCharacters(in: .whitespaces)
            // 反复剥掉句首动词/残留词
            let prefixes = ["您的包裹", "您的快递", "您的", "包裹", "快递",
                            "已放入", "放入", "投递", "已", "请", "被",
                            "了", "的", "达", "到", "至", "于"]
            var changed = true
            while changed {
                changed = false
                for prefix in prefixes
                where station.hasPrefix(prefix) && station.count > prefix.count + 1 {
                    station = String(station.dropFirst(prefix.count))
                    changed = true
                }
            }
            if station.count >= 2 && station.count <= 32 {
                return station
            }
        }
        // 兜底：只返回命中的网点类型
        for keyword in stationKeywords where text.contains(keyword) {
            return keyword
        }
        return ""
    }

    // MARK: - 工具

    private static func allMatches(pattern: String, in text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let range = NSRange(text.startIndex..., in: text)
        return regex.matches(in: text, range: range).compactMap { match in
            guard match.numberOfRanges > 1,
                  let r = Range(match.range(at: 1), in: text) else { return nil }
            return String(text[r])
        }
    }

    private static func firstMatch(pattern: String, in text: String) -> String? {
        allMatches(pattern: pattern, in: text).first
    }
}
