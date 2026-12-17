import Foundation

/// 从短信全文中解析取件码信息
struct ParsedPickup {
    var code: String = ""
    var station: String = ""
    var carrier: String = ""
    var platform: PickupPlatform = .sms
}

enum PickupCodeParser {

    /// 常见快递公司关键词
    private static let carriers = [
        "顺丰", "中通", "圆通", "韵达", "申通", "极兔", "京东", "德邦",
        "邮政", "EMS", "菜鸟", "丰巢", "百世", "丹鸟", "宅急送", "跨越"
    ]

    /// 常见驿站/网点关键词，用于截取网点名
    private static let stationKeywords = [
        "菜鸟驿站", "妈妈驿站", "兔喜", "丰巢", "快递柜", "驿站", "网点", "代收点", "自提点", "服务站"
    ]

    /// 解析短信，返回 nil 表示没找到取件码
    static func parse(_ text: String) -> ParsedPickup? {
        let cleaned = text.replacingOccurrences(of: "\n", with: " ")
        guard let code = extractCode(from: cleaned) else { return nil }
        var result = ParsedPickup()
        result.code = code
        result.carrier = extractCarrier(from: cleaned)
        result.station = extractStation(from: cleaned)
        result.platform = detectPlatform(from: cleaned)
        return result
    }

    /// 判断一段文本里是否含有疑似取件码（剪贴板检测用）
    static func containsPickupCode(_ text: String) -> Bool {
        parse(text) != nil
    }

    // MARK: - 取件码提取

    private static func extractCode(from text: String) -> String? {
        // 按优先级尝试多种常见格式
        let patterns: [String] = [
            // 取件码：8-2-3456 / 取件码123456 / 凭取件码 1234-5678
            "取件码[：:\\s]*([0-9A-Za-z][0-9A-Za-z\\-]{2,15})",
            // 凭8-2-3456取件 / 凭123456到...取件
            "凭\\s*([0-9][0-9\\-]{3,15})\\s*(?:取件|到|至|前往)",
            // 柜码/开柜码/提货码/出库码：123456
            "(?:开柜码|柜码|提货码|出库码|取货码)[：:\\s]*([0-9A-Za-z\\-]{4,16})",
            // 验证码式纯数字（短信里明确提到取件时）
            "([0-9]{1,3}-[0-9]{1,3}-[0-9]{3,6})",
            // 「123456」书名号/引号包裹的数字
            "[「『\"]([0-9\\-]{4,12})[」』\"]"
        ]
        for pattern in patterns {
            if let match = firstMatch(pattern: pattern, in: text) {
                let code = match.trimmingCharacters(in: CharacterSet(charactersIn: "- "))
                // 过滤掉手机号、日期等明显不是取件码的
                if code.count >= 4 && !isPhoneNumber(code) {
                    return code
                }
            }
        }
        return nil
    }

    private static func isPhoneNumber(_ s: String) -> Bool {
        let digits = s.filter { $0.isNumber }
        return digits.count == 11 && digits.hasPrefix("1") && !s.contains("-")
    }

    // MARK: - 快递公司

    private static func extractCarrier(from text: String) -> String {
        for carrier in carriers where text.contains(carrier) {
            return carrier
        }
        return ""
    }

    // MARK: - 驿站名

    private static func extractStation(from text: String) -> String {
        // 形如「已到达XX菜鸟驿站」「请到XX驿站取件」「存放于XX丰巢柜」
        let patterns: [String] = [
            "(?:到达|已到|存放于|存放在|请到|前往|至)([^，。,；;]{2,24}?(?:菜鸟驿站|妈妈驿站|兔喜生活|丰巢[^，。,；;]{0,6}|驿站|代收点|自提点|服务站))",
            "([^，。,；;\\s]{2,20}?(?:菜鸟驿站|妈妈驿站|驿站|丰巢柜|快递柜))"
        ]
        for pattern in patterns {
            if let match = firstMatch(pattern: pattern, in: text) {
                var station = match.trimmingCharacters(in: .whitespaces)
                // 去掉句首的动词残留
                for prefix in ["您的包裹", "包裹", "快递", "已", "请"] where station.hasPrefix(prefix) {
                    station = String(station.dropFirst(prefix.count))
                }
                if station.count >= 2 && station.count <= 30 {
                    return station
                }
            }
        }
        // 兜底：只返回命中的网点类型
        for keyword in stationKeywords where text.contains(keyword) {
            return keyword
        }
        return ""
    }

    // MARK: - 平台识别

    private static func detectPlatform(from text: String) -> PickupPlatform {
        if text.contains("拼多多") || text.contains("多多") { return .pinduoduo }
        if text.contains("淘宝") || text.contains("天猫") || text.contains("菜鸟") { return .taobao }
        if text.contains("京东") { return .jd }
        if text.contains("抖音") { return .douyin }
        return .sms
    }

    // MARK: - 工具

    private static func firstMatch(pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        guard let match = regex.firstMatch(in: text, range: range),
              match.numberOfRanges > 1,
              let r = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[r])
    }
}
