import Foundation

/// 从短信全文中解析出的取件码信息
struct ParsedPickup: Identifiable, Equatable {
    var code: String = ""
    var station: String = ""
    /// 自助取件柜柜号，如 "1号柜"；无柜号为空串
    var locker: String = ""
    var carrier: String = ""
    var platform: PickupPlatform = .sms
    /// 备注（如手机尾号）
    var note: String = ""
    /// 该码所属那一条短信的原文（多条整块导入时只存自己那一段，
    /// 详情页「原始短信」不再显示整块文本）
    var rawText: String = ""
    var freeUntil: Date?
    /// 是否由 AI 兜底解析（核对页/详情标记用）
    var aiParsed = false

    var id: String { [code, station, locker, carrier, note].joined(separator: "\u{1F}") }

    /// 两边都明确且不同才算不同包裹：同码同站分属 1号柜/2号柜是两件，
    /// 一边没写柜号（催取短信常省略）仍按同一件合并，不重复入库。
    func differentParcel(carrier otherCarrier: String, note otherNote: String,
                         locker otherLocker: String = "") -> Bool {
        (!carrier.isEmpty && !otherCarrier.isEmpty && carrier != otherCarrier) ||
        (!locker.isEmpty && !otherLocker.isEmpty && locker != otherLocker) ||
        (note.hasPrefix("尾号") && otherNote.hasPrefix("尾号") && note.prefix(6) != otherNote.prefix(6))
    }

    /// 两个明确且不同的平台同码更可能是两件包裹，不合并。
    /// 判断必须与导入顺序无关：旧版只看自身站名是否为空，
    /// 「淘宝无站名在前、京东有站名在后」会被吞成一件，反序却保留两件。
    /// 同站同码分属两个平台同样按两件处理，宁可多一件待核对，
    /// 不把另一件的截止时间绑到这件上。
    func platformConflicts(with other: PickupPlatform) -> Bool {
        platform != other
            && platform != .sms && platform != .other
            && other != .sms && other != .other
    }
}

/// 取件短信解析器：覆盖菜鸟/妈妈/多多/兔喜/小兵/蓝店/丰巢/京东等驿站与
/// 顺丰/中通/圆通/韵达/申通/极兔/京东/邮政等快递的常见短信格式。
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
        "菜鸟驿站", "妈妈驿站", "多多驿站", "兔喜生活驿站", "兔喜生活", "兔喜驿站",
        "小兵驿站", "快宝驿站", "熊猫快收", "邻里驿站", "驿收发", "溪鸟驿站",
        "京东驿站", "京东派", "快递超市", "丰巢快递柜", "丰巢智能柜", "丰巢柜",
        "京东快递柜", "京东柜", "格格货栈", "快递服务中心", "大学城快递站",
        "物业办公室", "物业前台", "公司前台", "门卫室", "保安亭", "快递站",
        "近邻宝", "康泰快递柜", "速递易", "收件宝", "递易", "喵站",
        "蓝店", "代收点", "自提点", "服务站", "快递柜", "自提柜", "智能柜",
        "包裹柜", "小卖部", "便利店", "超市", "驿站"
    ]

    /// 上下文关键词：裸格式（货架号式 8-2-3456、引号数字）必须有上下文才认，
    /// 避免把验证码/会议号误报成取件码。
    private static let contextKeywords = [
        "取件", "取货", "提货", "自提", "驿站", "快递柜", "丰巢",
        "包裹", "快递", "出库", "货架", "代收", "开柜"
    ]

    /// 解析短信，返回第一个取件码；nil 表示没找到
    static func parse(_ text: String) -> ParsedPickup? {
        parseAll(text).first
    }

    /// 手动编辑后优先按码和驿站定位原文。多站同码且无法确定驿站时留空。
    static func rawText(for code: String, station: String, in text: String) -> String {
        rawText(for: code, station: station, in: text, parsed: parseAll(text))
    }

    static func rawText(for code: String, station: String, in text: String, parsed: [ParsedPickup]) -> String {
        let matches = parsed.filter { $0.code.caseInsensitiveCompare(code) == .orderedSame }
        let exact = matches.filter { $0.station == station }
        if exact.count == 1 { return exact[0].rawText }
        if matches.count == 1 { return matches[0].rawText }
        return ""
    }

    private static let codeLabel = #"((?:取件|提货|开柜|自提|取货|出库)码[为是：:\s]*)"#
    private static let spokenCode = try! NSRegularExpression(
        pattern: codeLabel + #"([零〇一二三四五六七八九]{4,8})(?![零〇一二三四五六七八九十百千万\d])"#)

    /// 截图 OCR 按视觉行输出，中文词常被换行或空格拆开（如「取\n件码：246810」
    /// 「取 件 码」），标签正则要求连写会漏识别纯数字码。解析前去掉汉字之间的
    /// 空白；标点、数字、字母两侧的空白保留，不影响分段与原文形态。
    /// 繁体短信先归一成简体再匹配（菜鳥驛站/取件碼/南門），原文由调用处恢复。
    private static func simplified(_ text: String) -> String {
        let map: [Character: Character] = [
            "鳥": "鸟", "驛": "驿", "碼": "码", "門": "门", "櫃": "柜", "遞": "递",
            "達": "达", "領": "领", "請": "请", "時": "时", "間": "间", "貨": "货",
            "團": "团", "購": "购", "點": "点", "學": "学", "業": "业", "區": "区",
            "樓": "楼", "東": "东", "車": "车", "馬": "马", "龍": "龙", "豐": "丰",
            "巢": "巢", "郵": "邮", "運": "运", "輸": "输", "開": "开", "關": "关",
            "滯": "滞", "費": "费", "過": "过", "期": "期", "裡": "里", "這": "这",
            "個": "个", "們": "们", "為": "为", "與": "与", "後": "后", "來": "来"
        ]
        return String(text.map { map[$0] ?? $0 })
    }

    private static func normalizeOCRSpacing(_ rawText: String) -> String {
        let text = simplified(rawText)
        func isCJK(_ character: Character) -> Bool {
            character.unicodeScalars.allSatisfy {
                (0x4E00...0x9FFF).contains($0.value) || (0x3400...0x4DBF).contains($0.value)
            }
        }
        var result = ""
        var pendingWhitespace = ""
        for character in text {
            if character.isWhitespace {
                pendingWhitespace.append(character)
                continue
            }
            if !pendingWhitespace.isEmpty {
                let previous = result.last
                let endsAddress = pendingWhitespace.contains(where: \.isNewline) &&
                    previous.map { "店柜站点".contains($0) } == true
                if endsAddress || !(previous.map(isCJK) == true && isCJK(character)) {
                    result += pendingWhitespace
                }
                pendingWhitespace = ""
            }
            result.append(character)
        }
        var joined = result + pendingWhitespace
        // 只拼接明确的货架号和标签后的分组数字。多行独立包裹和时间不能连成一个码。
        joined = joined.replacingOccurrences(
            of: #"(?<=[0-9０-９A-Za-zＡ-Ｚａ-ｚ])\s*([-－−‐‑–—])\s*(?=[0-9０-９])"#,
            with: "$1", options: .regularExpression)
        let label = codeLabel
        // 标签后 OCR 分组的纯数字码：6 位 3+3、8 位 4+4、2+2+4、2+2+2+2，
        // 以及 2+2+2。先长后短，避免 8 位被截成 6 位。
        for (digits, replacement) in [(#"(\d{3})[ \t]+(\d{3})[ \t]+(\d{3})"#, "$1$2$3$4"),
                                      (#"(\d{2})[ \t]+(\d{2})[ \t]+(\d{2})[ \t]+(\d{2})"#, "$1$2$3$4$5"),
                                      (#"(\d{2})[ \t]+(\d{2})[ \t]+(\d{4})"#, "$1$2$3$4"),
                                      (#"(\d{4})[ \t]+(\d{4})"#, "$1$2$3"),
                                      (#"(\d{3})[ \t]+(\d{3})"#, "$1$2$3"),
                                      (#"(\d{2})[ \t]+(\d{2})[ \t]+(\d{2})"#, "$1$2$3$4")] {
            joined = joined.replacingOccurrences(
                of: label + digits + #"(?![\d\-:：]|[ \t]+\d)"#, with: replacement, options: .regularExpression)
        }
        // OCR 把 6 / 8 位纯数字逐位分开（「取件码 1 2 3 4 5 6」）。
        for count in [8, 6] {
            let units = Array(repeating: #"(\d)"#, count: count).joined(separator: "[ \t]+")
            let replacement = "$1" + (2...count + 1).map { "$" + String($0) }.joined()
            joined = joined.replacingOccurrences(
                of: label + units + #"(?![\d\-:：]|[ \t]+\d)"#,
                with: replacement, options: .regularExpression)
        }
        // 只拼明确标签后的 OCR 分隔码，保留原本紧凑的码和多行列表。
        joined = joined.replacingOccurrences(
            of: label + #"([A-Za-zＡ-Ｚａ-ｚ])[ \t]+(\d)[ \t]+(\d)[ \t]+(\d)[ \t]+(\d)(?![ \t]*[\d:：-])"#,
            with: "$1$2$3$4$5$6", options: .regularExpression)
        // OCR 把字母前缀与数字分开（「取件码：JD 552108」「取件码 AB 1234」）。
        joined = joined.replacingOccurrences(
            of: label + #"([A-Za-zＡ-Ｚａ-ｚ]{1,3})[ \t]+(\d{4,8})(?![\d:：-])"#,
            with: "$1$2$3", options: .regularExpression)
        // 仅接受标签后的逐位中文数字，不猜测“十、百”一类自然语言数量。
        for match in spokenCode.matches(in: joined, range: NSRange(joined.startIndex..., in: joined)).reversed() {
            guard let range = Range(match.range(at: 2), in: joined) else { continue }
            let digits = joined[range].compactMap { $0.wholeNumberValue }.map(String.init).joined()
            if digits.count == joined[range].count { joined.replaceSubrange(range, with: digits) }
        }
        // 「取件码6号柜123456」「取件码四号柜 123456」「取件码2号自助柜123456」：
        // N号柜是位置前缀不是码本体，把柜号挪到码后括注，
        // 码才能被标签正则认出，括注里的柜号再由 LockerLabel 提取。
        joined = joined.replacingOccurrences(
            of: #"(取件码|提货码|开柜码|自提码|取货码|柜码|取件密码|开柜密码)\s*([0-9０-９]{1,2}|[一二两三四五六七八九十]{1,3})号(自助取件柜|自助柜|快递柜|智能柜|自提柜|包裹柜|取件柜|柜|格|机)\s*[：:]?\s*([A-Za-z0-9][A-Za-z0-9\-]{2,15})"#,
            with: "$1$4（$2号$3）", options: .regularExpression)
        // 「取件码柜号3：123456」同理，柜号标签夹在取件码标签与码之间。
        joined = joined.replacingOccurrences(
            of: #"(取件码|提货码|开柜码|自提码|取货码|柜码|取件密码|开柜密码)\s*(柜|格|机)号\s*([0-9０-９]{1,2}|[一二两三四五六七八九十]{1,3})\s*[：:]?\s*([A-Za-z0-9][A-Za-z0-9\-]{2,15})"#,
            with: "$1$4（$2号$3）", options: .regularExpression)
        return joined
    }

    /// 分段匹配规范化文本，再恢复可确定归属的单条原文。敏感原文始终留空。
    static func parseAll(_ rawText: String, rules: CustomRules = CustomRules()) -> [ParsedPickup] {
        let items = inputSegments(rawText).flatMap { segment -> [ParsedPickup] in
            let normalized = normalizeOCRSpacing(segment)
            var results = applyRules(rules, to: parseSegments(normalized))
            if normalized != segment && !containsCredential(normalized) {
                for index in results.indices where results[index].rawText == normalized {
                    results[index].rawText = segment
                }
            }
            return results
        }
        return deduplicated(items)
    }

    /// 换行可能是截图折行、同条短信的站点或时限，也可能是下一条短信。
    /// 仅拼接明确的续行，先确定边界再决定哪些段需要 AI。
    static func inputSegments(_ text: String) -> [String] {
        let lines = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
        var groups: [String] = []
        var current = ""
        var previous = ""
        for line in lines where !line.isEmpty {
            if !current.isEmpty {
                let hasHeader = line.hasPrefix("【") && !line.hasPrefix("【取件码】")
                let isDetail = ["免费保管", "免费至", "收费开始", "请于", "请凭码", "请尽快", "超时收费", "逾期"]
                    .contains(where: line.hasPrefix)
                // 续行只认带「码/密码」的完整标签：行尾裸「取件」（请及时取件、
                // 明晚8点半前取件）是上一条的结尾，不是下一行码的标签，
                // 误判会把相邻两条短信合并串站/串快递。
                let followsLabel = previous.range(
                    of: #"(?:取件码|提货码|开柜码|自提码|取货码|出库码|柜码|取件密码|提货密码|开柜密码|取货密码)[为是:：\s]*$|[0-9０-９][-－−‐‑–—]$"#,
                    options: .regularExpression) != nil
                    // OCR 把标签拆成「取件\n码：246810」：下一行以码/密码开头才算续行。
                    || (previous.range(of: #"(?:取件|提货|开柜|自提|取货|出库|柜)$"#,
                                       options: .regularExpression) != nil
                        && (line.hasPrefix("码") || line.hasPrefix("密码")))
                let codeRow = line.range(of: #"^(?:[0-9０-９]{3,8}|[A-Za-z0-9０-９][-－][0-9０-９-]+)(?:[，。,\s]|$)"#,
                                         options: .regularExpression) != nil
                let continuesMessage = previous.hasSuffix("取") && line.hasPrefix("件") ||
                    ["已到", "已到达", "已存入", "已放入", "请到", "送至"].contains(where: previous.hasSuffix) ||
                    previous.hasSuffix("【") || previous.range(of: #"^【[^】]+】$"#, options: .regularExpression) != nil ||
                    (["取件码", "开柜码", "取件密码", "自提码", "取货码", "提货码", "请凭", "【取件码】"].contains(where: line.hasPrefix)
                     && !containsCredential(current) && extractCodes(from: current).isEmpty)
                if hasHeader || !(isDetail || followsLabel || codeRow || continuesMessage) {
                    groups.append(current)
                    current = ""
                }
            }
            if !current.isEmpty { current += "\n" }
            current += line
            previous = line
        }
        if !current.isEmpty { groups.append(current) }
        return groups.flatMap { headerSegments(of: $0) ?? [$0] }
    }

    /// 先按各自短信匹配规则，再按最终驿站去重。含敏感信息的片段不得离开解析器。
    static func applyRules(_ rules: CustomRules, to items: [ParsedPickup]) -> [ParsedPickup] {
        deduplicated(items.compactMap { candidate -> ParsedPickup? in
            guard var item = rules.apply(candidate) else { return nil }
            if containsCredential(item.rawText) { item.rawText = "" }
            return item
        })
    }

    /// 两条解析结果是否可能指同一件包裹：同码、站名相容
    /// （相等/一边为空/品牌泛称对同品牌具体门店）、柜号快递尾号
    /// 无冲突、平台无冲突。判断对两边对称，不依赖导入顺序。
    static func compatible(_ first: ParsedPickup, _ second: ParsedPickup) -> Bool {
        first.code.caseInsensitiveCompare(second.code) == .orderedSame
            && StationName.compatible(first.station, second.station)
            && !first.differentParcel(carrier: second.carrier, note: second.note, locker: second.locker)
            && !first.platformConflicts(with: second.platform)
    }

    /// 同批同码先合并字段再去重：到件短信与催取短信一起导入时，
    /// 截止时间取较早者、滞留状态保留，不因顺序丢失。
    /// 合并规则与顺序无关：身份完全一致的先折叠；其余只合并
    /// 「互为唯一候选」的一对。东西两站同码加一条无站名催取时，
    /// 催取对两站都相容，不绑给排在前面的那件，单独保留待核对，
    /// 调换短信顺序结果不变。
    static func deduplicated(_ items: [ParsedPickup]) -> [ParsedPickup] {
        var results: [ParsedPickup] = []
        for item in items {
            if let index = results.firstIndex(where: { sameIdentity($0, item) }) {
                results[index] = merged(results[index], item)
            } else {
                results.append(item)
            }
        }
        var changed = true
        while changed {
            changed = false
            outer: for index in results.indices {
                let partners = results.indices.filter {
                    $0 != index && compatible(results[index], results[$0])
                }
                guard partners.count == 1, let partner = partners.first else { continue }
                let reverse = results.indices.filter {
                    $0 != partner && compatible(results[partner], results[$0])
                }
                guard reverse == [index] else { continue }
                let keep = min(index, partner)
                let drop = max(index, partner)
                results[keep] = merged(results[keep], results[drop])
                results.remove(at: drop)
                changed = true
                break outer
            }
        }
        return results
    }

    /// 身份完全一致（同码同站同柜同快递同平台且尾号不冲突）必是同一件，
    /// 重复粘贴同一条短信先折叠，避免互唯一判断被三份副本卡住。
    private static func sameIdentity(_ first: ParsedPickup, _ second: ParsedPickup) -> Bool {
        first.code.caseInsensitiveCompare(second.code) == .orderedSame
            && first.station == second.station
            && first.locker == second.locker
            && first.carrier == second.carrier
            && first.platform == second.platform
            && !first.differentParcel(carrier: second.carrier, note: second.note, locker: second.locker)
    }

    private static func merged(_ first: ParsedPickup, _ second: ParsedPickup) -> ParsedPickup {
        var result = first
        // 具体门店优先于品牌泛称：催取在前（丰巢快递柜）、到件在后
        // （东门丰巢快递柜）合并后仍显示具体门店。
        if result.station.isEmpty
            || (StationName.isGeneric(result.station) && !second.station.isEmpty
                && !StationName.isGeneric(second.station)) {
            result.station = second.station
        }
        if result.locker.isEmpty { result.locker = second.locker }
        if result.carrier.isEmpty { result.carrier = second.carrier }
        if result.platform == .sms || result.platform == .other { result.platform = second.platform }
        // 截止时间冲突取较早者先预警。
        switch (result.freeUntil, second.freeUntil) {
        case let (a?, b?): result.freeUntil = min(a, b)
        case (nil, let b?): result.freeUntil = b
        default: break
        }
        let urgentWords = ["滞留", "即将超时", "免费保管即将", "已超时", "已逾期"]
        let secondUrgent = urgentWords.contains(where: second.rawText.contains)
        if secondUrgent || urgentWords.contains(where: first.rawText.contains),
           !result.note.contains("即将超时") {
            result.note = result.note.isEmpty ? "即将超时" : result.note + " · 即将超时"
        }
        if result.note.isEmpty { result.note = second.note }
        // 原文优先保留带截止/滞留信息的那条，详情页能看到催取原文。
        if secondUrgent || (first.freeUntil == nil && second.freeUntil != nil) {
            if !second.rawText.isEmpty { result.rawText = second.rawText }
        } else if result.rawText.isEmpty {
            result.rawText = second.rawText
        }
        result.aiParsed = first.aiParsed && second.aiParsed
        return result
    }

    /// 本地与 AI 结果共用明确的短信边界，避免从其他短信借用上下文。
    static func separateMessages(_ text: String) -> [String]? {
        if let headers = headerSegments(of: text) {
            return headers.flatMap { sentenceSegments(of: $0) ?? [$0] }
        }
        return sentenceSegments(of: text)
    }

    private static func parseSegments(_ text: String) -> [ParsedPickup] {
        if let messages = separateMessages(text) {
            return parseMessages(messages)
        }
        let allCodes = extractCodes(from: text)
        guard !allCodes.isEmpty else { return [] }

        // 只有一个码：整段就是一条短信（可能换行），按整段解析，
        // 驿站/平台信息不会因分段丢失。
        if allCodes.count == 1 || sharesPickupContext(text) {
            return parseSegment(text, knownCodes: allCodes)
        }

        // 无明确边界时按分句、标签推断；只有这类切段可能拆散取件上下文。
        let messageSegments = inferredSegments(of: text)
        var results = parseMessages(messageSegments)
        // 分段没切出全部码时，缺失的码只用含它自己的那一段补，
        // 定位不到就驿站/快递留空、平台归短信、原文留空，
        // 绝不借整段信息（曾导致无抬头 6 条全串成京东/快递柜/中通）。
        let foundCodes = Set(results.map(\.code))
        let missing = allCodes.filter { !foundCodes.contains($0) }
        for code in missing {
            let ownSegment = messageSegments.first {
                $0.range(of: code, options: [.caseInsensitive, .widthInsensitive]) != nil
            } ?? ""
            if ownSegment.isEmpty {
                results.append(ParsedPickup(code: code))
            } else {
                results += parseSegment(ownSegment, knownCodes: [code])
            }
        }
        return results
    }

    /// 一条短信列出几个码时不要把后面的码从驿站、平台和原文中拆走。
    private static func sharesPickupContext(_ text: String) -> Bool {
        let ranges = codeOccurrences(in: text)
        guard ranges.count > 1 else { return false }
        for (previous, next) in zip(ranges, ranges.dropFirst()) {
            let between = text[previous.range.upperBound..<next.range.lowerBound]
            if between.range(of: #"^[\s，,、/和及]+(?:(?:取件|提货|开柜|自提)码[为是：:\s]*)?$"#,
                             options: .regularExpression) == nil { return false }
        }
        return true
    }

    static let credentialWords = ["验证码", "动态密码", "动态口令", "动态码", "安全码", "一次性密码",
                                  "登录码", "支付密码", "校验码", "认证码", "短信口令", "OTP"]
    static func containsCredential(_ text: String) -> Bool {
        credentialWords.contains { text.contains($0) } || text.localizedCaseInsensitiveContains("otp")
    }

    private static let transit = ["正在派件", "派送中", "正在派送", "即将送达", "已发货", "已揽收", "运输中", "正在配送", "配送中", "在途"]
    // 到站动词才算已到站；「取件码」等标签词在途短信也会带，不能放行在途拦截。
    private static let arrived = ["已到", "已放入", "已存入", "已暂存", "已入库", "已入柜",
                                  "已到达", "已送达", "请取件", "请凭码", "滞留"]
    private static let codeLabels = ["取件码", "开柜码", "提货码", "自提码", "取货码", "取件密码", "开柜密码"]
    static func transitOnly(_ text: String) -> Bool {
        transit.contains(where: text.contains) && !arrived.contains(where: text.contains)
    }

    static func completedOnly(_ text: String) -> Bool {
        if ["已取件", "已取走", "已领取", "取件成功", "已完成取件"].contains(where: text.contains) {
            let disclaimer = ["如已", "若已", "如果已", "请忽略", "是否已", "另有", "尚未"]
            return !disclaimer.contains(where: text.contains)
        }
        // 驿站代签后仍需取件，只有纯签收通知才排除。
        return text.contains("已签收") && !arrived.contains(where: text.contains)
            && !codeLabels.contains(where: text.contains) && !text.contains("请凭")
    }

    /// 识别候选所在的分句，不能借相邻包裹的“已到”放行运单、凭据或在途编号。
    static func excludesCode(in text: String, range: Range<String.Index>) -> Bool {
        let before = text[..<range.lowerBound].suffix(32)
        let after = text[range.upperBound...].prefix(32)
        if before.range(of: #"(?:https?://|www\.)[^\s，。；]*$"#, options: [.regularExpression, .caseInsensitive]) != nil { return true }
        if before.range(of: #"(尾号|分机|转接|客服|电话|手机号码?|订单编?号|运单编?号?|快递单号|单号|物流编号|优惠券码|兑换码|邀请码|柜号|验证码|校验码|动态密码|动态口令|动态码|安全码|一次性密码|登录码|支付密码|认证码|短信口令|OTP)[为是：:\s【「“"（(]*$"#,
                        options: [.regularExpression, .caseInsensitive]) != nil { return true }
        if after.range(of: #"^\s*(?:是|为)(?:您|你的|您的|本次|登录|支付)*(?:验证码|动态码|校验码|安全码|登录码)"#,
                       options: .regularExpression) != nil { return true }
        let stops = "，,。；;！？!?\n"
        let prefix = before.split(omittingEmptySubsequences: false, whereSeparator: stops.contains).last ?? ""
        let suffix = after.prefix { !stops.contains($0) }
        let clause = String(prefix) + String(suffix)
        return transitOnly(clause) || completedOnly(clause)
    }

    private static func parseMessages(_ messages: [String]) -> [ParsedPickup] {
        messages.flatMap { parseSegment($0) }
    }

    /// 单段文本解析：段内所有码共用本段的驿站/快递/平台/备注。
    private static func parseSegment(_ segment: String, knownCodes: [String]? = nil) -> [ParsedPickup] {
        // 在途/派件提醒没有取件标签与到站表述时直接跳过，
        // 避免把运单号、派件员尾号误报成取件码。
        guard !transitOnly(segment), !completedOnly(segment) else { return [] }
        let codes = knownCodes ?? extractCodes(from: segment)
        guard !codes.isEmpty else { return [] }
        let cleaned = segment.folding(options: .widthInsensitive, locale: nil)
            .replacingOccurrences(of: "\n", with: " ")
        let station = extractStation(from: cleaned)
        let locker = LockerLabel.extract(from: cleaned)
        let carrier = extractCarrier(from: cleaned)
        let platform = detectPlatform(from: cleaned)
        let note = extractNote(from: cleaned)
        let rawText = segment.trimmingCharacters(in: .whitespacesAndNewlines)
        let deadline = LockerDeadline.detect(cleaned)
        return codes.map {
            ParsedPickup(code: $0, station: station, locker: locker, carrier: carrier,
                         platform: platform, note: note, rawText: rawText, freeUntil: deadline)
        }
    }

    /// 先按标点和换行分组，仍为一段多码时再按取件码标签切分。
    private static func inferredSegments(of text: String) -> [String] {
        let byClause = clauseSegments(of: text)
        if byClause.count >= 2 {
            return byClause
        }
        if let byLabel = labelSegments(of: text) {
            return byLabel
        }
        return byClause.isEmpty ? [text] : byClause
    }

    /// 按【抬头】切段；抬头不足两个返回 nil。
    private static func headerSegments(of text: String) -> [String]? {
        guard text.contains("【") else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        let headers = headerPattern.matches(in: text, range: range)
            .compactMap { Range($0.range, in: text) }
            .filter { range in
                // 「已到【东门店】」和正文中强调的【8-2-3456】【取件码】仍属于当前短信。
                let before = text[..<range.lowerBound].suffix(4)
                if ["到", "到达", "送达", "至", "在", "放入", "存入", "前往", "凭"].contains(where: before.hasSuffix) {
                    return false
                }
                let title = text[range].dropFirst().dropLast().folding(options: .widthInsensitive, locale: nil)
                return !title.contains("取件码") && !title.contains("开柜码")
                    && !(title.contains(where: \.isNumber) && title.allSatisfy {
                        $0.isASCII && ($0.isNumber || $0.isLetter || $0 == "-")
                    })
            }
        guard headers.count >= 2 else { return nil }
        var result: [String] = []
        let prefix = String(text[..<headers[0].lowerBound])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if !prefix.isEmpty { result.append(prefix) }
        for (index, header) in headers.enumerated() {
            let end = index + 1 < headers.count
                ? headers[index + 1].lowerBound : text.endIndex
            let segment = String(text[header.lowerBound..<end])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !segment.isEmpty { result.append(segment) }
        }
        return result
    }

    /// 无抬头时识别句首的「您的」「中通包裹」等。保留同一条短信内的换行和标点。
    private static let sentenceStart = try! NSRegularExpression(pattern: "(?:^|[。！？!?；;\\n])\\s*(?=\\S)")

    private static func sentenceSegments(of text: String) -> [String]? {
        let range = NSRange(text.startIndex..., in: text)
        let starts = sentenceStart.matches(in: text, range: range).compactMap {
            Range($0.range, in: text)?.upperBound
        }.filter { start in
            isMessageStart(String(text[start...].prefix(16)))
        }
        guard starts.count >= 2 else { return nil }
        var chunks: [String] = []
        let prefix = String(text[..<starts[0]])
        if !prefix.isEmpty { chunks.append(prefix) }
        for (index, start) in starts.enumerated() {
            let end = index + 1 < starts.count ? starts[index + 1] : text.endIndex
            chunks.append(String(text[start..<end]))
        }
        // 无码的「您的…」段是下一条的开头，并入下一段；
        // 末尾无码段并回上一段。
        var result: [String] = []
        var pending = ""
        for chunk in chunks {
            // 验证码通知独立判断，不能拼到前后取件短信再匹配引号中的数字。
            if !containsCredential(chunk) && extractCodes(from: chunk).isEmpty {
                pending += chunk
            } else {
                result.append(pending + chunk)
                pending = ""
            }
        }
        if !pending.isEmpty {
            if result.isEmpty {
                result.append(pending)
            } else {
                result[result.count - 1] += pending
            }
        }
        return result.count >= 2 ? result : nil
    }

    /// 按句号/逗号/换行分句后分组：当前组已有码时，下一句含码或
    /// 是新短信开头就断段；无码续句（营业时间/请凭码取件）并入当前组，
    /// 无码开头句（驿站/快递信息）与随后的取件码句同组。
    private static func clauseSegments(of text: String) -> [String] {
        let delimiters = CharacterSet(charactersIn: "。！？!?；;，,\n")
        var units: [String] = []
        var current = ""
        for character in text {
            current.append(character)
            if character.unicodeScalars.contains(where: { delimiters.contains($0) }) {
                units.append(current)
                current = ""
            }
        }
        if !current.isEmpty { units.append(current) }

        var groups: [String] = []
        var group = ""
        var groupHasCode = false
        for unit in units {
            let unitHasCode = !extractCodes(from: unit).isEmpty
            if groupHasCode && (unitHasCode || isMessageStart(unit)) {
                groups.append(group)
                group = unit
                groupHasCode = unitHasCode
            } else {
                // 仅在上下文和裸码可能分居两句时复查合并结果。
                let crossClause = !groupHasCode && !unitHasCode && !group.isEmpty
                    && (unit.contains("-") || unit.contains("－") || unit.contains("「")
                        || unit.contains("『") || unit.contains("\"") || unit.contains("＂")
                        || contextKeywords.contains(where: { unit.contains($0) }))
                group += unit
                groupHasCode = groupHasCode || unitHasCode || (crossClause && !extractCodes(from: group).isEmpty)
            }
        }
        if !group.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            groups.append(group)
        }
        return groups.map {
            $0.trimmingCharacters(in: .whitespacesAndNewlines)
        }.filter { !$0.isEmpty }
    }

    /// 一句是否是新短信的开头（无码时也要断段，避免驿站/快递串到上一条）。
    private static func isMessageStart(_ unit: String) -> Bool {
        let trimmed = unit.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("【") || trimmed.hasPrefix("您的")
            || trimmed.hasPrefix("你好") || trimmed.hasPrefix("亲爱的") {
            return true
        }
        for start in carrierStarts where trimmed.hasPrefix(start) {
            let rest = String(trimmed.dropFirst(start.count))
            if rest.hasPrefix("包裹") || rest.hasPrefix("快递")
                || rest.hasPrefix("速运") || rest.hasPrefix("物流")
                || rest.hasPrefix("驿站") {
                return true
            }
        }
        return trimmed.hasPrefix("包裹已") || trimmed.hasPrefix("快递已")
    }

    private static let carrierStarts = carriers.map(\.keyword)
        + ["拼多多", "淘宝", "天猫", "抖音", "菜鸟", "丰巢"]

    /// 按每个取件码标签位置切段（无句号/逗号分隔时的兜底）：
    /// 每段从上一个码之后、离本码标签最近的分隔符之后开始，
    /// 段内自带的快递/平台词（如「韵达包裹取件码B」）留在本段。
    private static func labelSegments(of text: String) -> [String]? {
        let occurrences = codeOccurrences(in: text)
        guard occurrences.count >= 2 else { return nil }
        let labels = ["取件密码", "提货密码", "开柜密码", "取货密码",
                      "取货编号", "取件编号", "提货编号",
                      "取件码", "提货码", "出库码", "自提码", "开柜码",
                      "取货码", "柜码", "取件号", "提货号"]
        var starts: [String.Index] = [text.startIndex]
        for index in 1..<occurrences.count {
            let codeStart = occurrences[index].range.lowerBound
            // 标签起点：码前紧挨着的取件码类标签
            var anchor = codeStart
            let searchStart = text.index(codeStart, offsetBy: -12,
                                         limitedBy: text.startIndex)
                ?? text.startIndex
            let before = String(text[searchStart..<codeStart])
            for label in labels {
                if let labelRange = before.range(of: label, options: .backwards) {
                    anchor = text.index(searchStart,
                                        offsetBy: before.distance(
                                            from: before.startIndex,
                                            to: labelRange.lowerBound))
                    break
                }
            }
            // 段首：上一个码结束之后、锚点之前最后一个分隔符之后；
            // 没有分隔符就从上一个码结束处开始。
            var start = occurrences[index - 1].range.upperBound
            var cursor = start
            let separators = CharacterSet(charactersIn: "。！？!?；;，, \n")
            while cursor < anchor {
                let next = text.index(after: cursor)
                if text[cursor].unicodeScalars.contains(
                    where: { separators.contains($0) }) {
                    start = next
                }
                cursor = next
            }
            if start <= starts[starts.count - 1] {
                start = occurrences[index - 1].range.upperBound
            }
            starts.append(start)
        }
        var result: [String] = []
        for (index, start) in starts.enumerated() {
            let end = index + 1 < starts.count ? starts[index + 1] : text.endIndex
            let segment = String(text[start..<end])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !segment.isEmpty { result.append(segment) }
        }
        let coded = result.filter { !extractCodes(from: $0).isEmpty }
        return coded.count >= 2 ? result : nil
    }

    /// 文本中每个取件码的出现位置（同码只取首次，按位置排序）。
    private static func codeOccurrences(
        in text: String
    ) -> [(code: String, range: Range<String.Index>)] {
        var found: [(code: String, range: Range<String.Index>)] = []
        var seen = Set<String>()
        let sensitive = containsCredential(text)
        func add(_ raw: String, range: Range<String.Index>) {
            guard raw.last.map({ !"-－−‐‑–—".contains($0) }) == true,
                  !excludesCode(in: text, range: range) else { return }
            let code = raw.replacingOccurrences(of: "[−‐‑–—]", with: "-", options: .regularExpression)
                .trimmingCharacters(
                in: CharacterSet(charactersIn: "-－ "))
                .folding(options: .widthInsensitive, locale: nil).uppercased()
            guard isValidCode(code), !seen.contains(code) else { return }
            // 显式码与裸码重叠命中（如取件码4-2-9910A 与裸码4-2-9910）只留先命中的
            // 更完整一条，重叠 occurrence 进切段会让 Range 崩溃。
            guard !found.contains(where: { $0.range.overlaps(range) }) else { return }
            seen.insert(code)
            found.append((code, range))
        }
        for pattern in explicitCodePatterns {
            for match in allMatchRanges(pattern: pattern, in: text) {
                add(match.text, range: match.range)
                // 只在明确的取件码后接续读同一串中的码，不扫描后面的尾号或电话。
                guard found.last?.range == match.range else { continue }
                // OCR 列表仅在标签后按独立的等长纯数字行续读。
                if match.text.count == 6 && match.text.allSatisfy(\.isNumber) && !sensitive {
                    var cursor = match.range.upperBound
                    while let row = nextNumericRow.firstMatch(in: text, options: .anchored,
                                                              range: NSRange(cursor..., in: text)),
                          let number = Range(row.range(at: 1), in: text) {
                        add(String(text[number]), range: number)
                        cursor = number.upperBound
                    }
                }
                var end = match.range.upperBound
                while end < text.endIndex,
                      let next = followingCode.firstMatch(in: text, options: .anchored,
                                                         range: NSRange(end..., in: text)),
                      let r = Range(next.range(at: 1), in: text) {
                    // 逗号后还有金额、年份或验证码时，不能作为并列取件码。
                    let suffix = text[r.upperBound...].drop(while: { $0 == " " || $0 == "\t" })
                    if let first = suffix.first, !first.isNewline, !"，,。；;、/和及！？!?】」』”".contains(first) &&
                        !suffix.hasPrefix("请") && !suffix.hasPrefix("取件") { break }
                    if containsCredential(String(suffix.prefix(16).prefix { !"，,。；;、".contains($0) })) { break }
                    add(String(text[r]), range: r)
                    end = r.upperBound
                }
            }
        }
        if contextKeywords.contains(where: { text.contains($0) }) {
            // 含凭据时纯数字裸码仍抑制（防验证码误报），但字母+数字码
            // （如京东 JD552108）与凭据形态不同，照常识别。
            let patterns = sensitive ? [bareAlphaPattern] : bareCodePatterns + [bareAlphaPattern]
            for pattern in patterns {
                for match in allMatchRanges(pattern: pattern, in: text) {
                    add(match.text, range: match.range)
                }
            }
        }
        return found.sorted {
            $0.range.lowerBound < $1.range.lowerBound
        }
    }

    /// 判断一段文本里是否含有疑似取件码（剪贴板检测用）
    static func containsPickupCode(_ text: String) -> Bool {
        parse(text) != nil
    }

    // MARK: - 取件码提取

    /// 直接在原文匹配全角字母、数字和连字符，切段时索引和标点保持不变。
    private static let digits = "0-9０-９"
    private static let letters = "A-Za-zＡ-Ｚａ-ｚ"
    private static let alphanumerics = digits + letters

    private static let openQuote = "[【「『“‘\"＂(（\\[]?"
    private static let closeQuote = "[】」』”’\"＂)）\\]]?"

    private static let nextNumericRow = try! NSRegularExpression(
        pattern: #"[ \t]*\r?\n[ \t]*([0-9０-９]{6})(?=[ \t]*(?:\r?\n|$))"#)

    private static let followingCode = try! NSRegularExpression(
        pattern: "\\s*[、，,/和及]\\s*([\(alphanumerics)][-－−‐‑–—\(alphanumerics)]{3,15})(?![-－−‐‑–—\(alphanumerics)])")

    /// 显式标注格式（无需上下文）
    private static let explicitCodePatterns: [NSRegularExpression] = [
        // 取件码8-2-3456 / 取件码为123456 / 提货码：88231 / 开柜码654321 / 自提码A12345
        "(?:取件码|提货码|出库码|自提码|开柜码|取货码|柜码|取件号|提货号|取件密码|提货密码|开柜密码|取货密码|取货编号|取件编号|提货编号)】?(?:分别)?(?:为|是)?[：:\\s-－]*\(openQuote)\\s*([\(alphanumerics)][-－−‐‑–—\(alphanumerics)]{2,15})(?![-－−‐‑–—\(alphanumerics)])",
        // 口语「码是663210」（物业办公室了，码是…）；验证码是…由 excludesCode 拦截
        "(?:^|[，。,；;\\s])码[是为][：:\\s]*([\(alphanumerics)][-－−‐‑–—\(alphanumerics)]{3,15})(?![-－−‐‑–—\(alphanumerics)])",
        // 凭5-2-7788取件 / 凭取件码123456取件
        "凭(?:取件码|取件密码|密码|码)?\\s*\(openQuote)\\s*([\(alphanumerics)][-－−‐‑–—\(alphanumerics)]{3,15})\(closeQuote)\\s*(?:取件|取货|提货|开柜|来拿|领取|取走|到|至|前往)",
        // 凭码/输入/扫码 123456 取件
        "(?:凭码|输入|扫码)\\s*([\(digits)][-－−‐‑–—\(digits)]{3,11})\\s*(?:取件|取货|开柜|提货)",
        // 复合区域码：取件码大件区-12 / 提货码冷链-05 / 自提码灯条A-15
        "(?:取件码|提货码|自提码|取货码|货架码|货位号)(?:为|是)?[：:\\s]*((?:大件区|冷链区|冷藏区|冷冻区|常温区|生鲜区|冷链|生鲜|灯条)[-－]?[\(letters)]?[-－]?[\(digits)]{1,4})"
    ].map { try! NSRegularExpression(pattern: $0) }

    /// 裸格式：必须有取件上下文
    private static let bareCodePatterns: [NSRegularExpression] = [
        // 数字或字母货架号 8-2-3456 / A-1-2345
        "(?<![-－−‐‑–—\(alphanumerics)])((?:[\(digits)]{1,3}|[\(letters)])[-－−‐‑–—][\(digits)]{1,3}[-－−‐‑–—][\(digits)]{3,6}[\(letters)]?)(?![-－−‐‑–—\(alphanumerics)])",
        // 「123456」引号包裹
        "[「『\"＂]([\(digits)][-－−‐‑–—\(digits)]{3,11})[」』\"＂]",
        // 裸复合区域码 大件区-12 / 冷链-05（需取件上下文，见调用处）
        "((?:大件区|冷链|生鲜|灯条)[-－][\(alphanumerics)]{1,5})"
    ].map { try! NSRegularExpression(pattern: $0) }

    /// 裸字母+数字码：京东 JD552108 式（需取件上下文，见调用处）
    private static let bareAlphaPattern = try! NSRegularExpression(
        pattern: "(?:^|[^A-Za-z0-9-])([A-Za-z]{1,3}[0-9]{4,8})(?![A-Za-z0-9-])")

    private static func extractCodes(from text: String) -> [String] {
        codeOccurrences(in: text).map(\.code)
    }

    static func isValidCode(_ code: String) -> Bool {
        // 显式标签下 3 位码（如小柜自提码）也认；裸格式本身最少 4 位，不受影响。
        guard code.count >= 3 && code.count <= 16 else { return false }
        guard code.contains(where: { $0.isNumber }) else { return false }
        let digits = code.filter { $0.isNumber }
        guard !code.contains("--") else { return false }
        if digits.count > 9 && !code.contains("-") { return false }
        if digits.count == 11 && digits.hasPrefix("1") { return false }
        if digits.count == 10 && (digits.hasPrefix("400") || digits.hasPrefix("800")) { return false }
        // 仅排除日历上实际存在的日期，不误伤其他以 20 开头的八位码。
        let dateParts = code.split(separator: "-")
        if dateParts.count == 3, dateParts[0].count == 4, dateParts[0].hasPrefix("20"),
           let year = Int(dateParts[0]), let month = Int(dateParts[1]), let day = Int(dateParts[2]),
           DateComponents(year: year, month: month, day: day).isValidDate(in: Calendar(identifier: .gregorian)) {
            return false
        }
        if digits.count == 8 && digits.hasPrefix("20") &&
            (code == digits || (code.count == 10 && code.hasPrefix(String(digits.prefix(4)) + "-"))) {
            let parts = DateComponents(year: Int(digits.prefix(4)), month: Int(digits.dropFirst(4).prefix(2)),
                                       day: Int(digits.suffix(2)))
            if parts.isValidDate(in: Calendar(identifier: .gregorian)) { return false }
        }
        return true
    }

    // MARK: - 快递公司 / 平台 / 备注

    /// 快递公司只看本段：优先「X包裹/X快递」式表述，其次段内最早
    /// 出现的快递公司词；菜鸟/丰巢是驿站品牌，最后才兜底。
    /// （旧版按固定词表顺序扫整段，整块多条时全串成同一家。）
    private static func extractCarrier(from text: String) -> String {
        func earliest(_ candidates: [(keyword: String, name: String)],
                      suffixes: [String]) -> String? {
            var best: (location: Int, length: Int, name: String)?
            for entry in candidates {
                for suffix in suffixes {
                    let phrase = entry.keyword + suffix
                    guard let range = text.range(of: phrase) else { continue }
                    let location = text.distance(from: text.startIndex,
                                                 to: range.lowerBound)
                    if best == nil || location < best!.location
                        || (location == best!.location
                            && phrase.count > best!.length) {
                        best = (location, phrase.count, entry.name)
                    }
                }
            }
            return best?.name
        }
        let present = carriers.filter {
            text.contains($0.keyword) && $0.name != "菜鸟" && $0.name != "丰巢"
        }
        guard !present.isEmpty else { return "" }
        if let explicit = earliest(present,
                                   suffixes: ["包裹", "快递", "速运", "物流"]) {
            return explicit
        }
        // 驿站品牌不是快递公司，不兜底成 carrier，避免「菜鸟驿站·菜鸟」三重重复。
        // 丰巢快递柜里的「丰巢快递」也不会被当成快递公司。
        return earliest(present, suffixes: [""]) ?? ""
    }

    /// 平台识别：【抬头】优先（发件方最可信），正文关键词次之，
    /// 都没有归「短信」，绝不默认京东。丰巢/妈妈/兔喜等驿站品牌
    /// 本身不对应购物平台，抬头命中它们时继续看正文（如妈妈驿站
    /// 正文的「抖音电商」→ 抖音），正文也没有就归短信。
    private static func detectPlatform(from text: String) -> PickupPlatform {
        // 正文里的真实购物平台优先：先剔除驿站品牌词再找平台词，
        // 「【菜鸟驿站】拼多多包裹」归拼多多、「淘宝包裹到京东驿站」归淘宝。
        var body = text
        for brand in ["菜鸟驿站", "多多驿站", "京东驿站", "妈妈驿站",
                      "兔喜驿站", "小兵驿站", "快宝驿站", "邻里驿站",
                      "溪鸟驿站", "丰巢快递柜", "京东快递柜", "京东柜"] {
            body = body.replacingOccurrences(of: brand, with: "")
        }
        if let platform = platformKeyword(in: body) {
            return platform
        }
        // 正文没写平台时，驿站品牌抬头作兜底（菜鸟→淘宝/菜鸟、多多→拼多多）。
        if let header = firstMatch(pattern: headerPattern, in: text),
           let platform = platformKeyword(in: header) {
            return platform
        }
        return .sms
    }

    /// 平台词只看本段，取段内最早出现的（「抖音电商包裹…京东驿站」
    /// 归抖音、「京东包裹…菜鸟驿站」归京东），不按固定顺序抢。
    private static func platformKeyword(in text: String) -> PickupPlatform? {
        let options: [(keyword: String, platform: PickupPlatform)] = [
            ("拼多多", .pinduoduo), ("多多驿站", .pinduoduo),
            ("多多买菜", .pinduoduo),
            ("淘宝", .taobao), ("天猫", .taobao),
            ("京东", .jd),
            ("抖音", .douyin)
        ]
        var best: (location: Int, length: Int, platform: PickupPlatform)?
        for option in options {
            guard let range = text.range(of: option.keyword) else { continue }
            let location = text.distance(from: text.startIndex,
                                         to: range.lowerBound)
            if best == nil || location < best!.location
                || (location == best!.location
                    && option.keyword.count > best!.length) {
                best = (location, option.keyword.count, option.platform)
            }
        }
        return best?.platform
    }

    private static func extractNote(from text: String) -> String {
        // 催取单独成件（同码多站无法确定归属）时也要带滞留标记，
        // 不能只有合并进旧件时才显示即将超时。
        let urgent = ["滞留", "即将超时", "免费保管即将", "已超时", "已逾期"]
            .contains(where: text.contains)
        if let tail = firstMatch(pattern: notePattern, in: text) {
            return urgent ? "尾号\(tail) · 即将超时" : "尾号\(tail)"
        }
        return urgent ? "即将超时" : ""
    }

    // MARK: - 驿站名

    private static let headerPattern = try! NSRegularExpression(pattern: "【([^】]{1,30})】")
    private static let notePattern = try! NSRegularExpression(pattern: "(?:手机尾号|尾号)\\s*([0-9]{4})(?![0-9])")
    /// 「自提点：幸福路店」「代收点: 东门」这类 网点类型+冒号 的写法。
    private static let pointLabelPattern = try! NSRegularExpression(
        pattern: #"(?:自提点|代收点|提货点|取件点|驿站|网点)\s*[：:]\s*([^，。,；;：:\s]{2,20})"#)
    private static let namedDestination = try! NSRegularExpression(
        pattern: #"(?:已到达|到达|已到|已放入|放入|已存入|存入|已存放至|存放至|已存放于|存放于|已放至|放至|寄存至|寄存于|寄存在|投递至|送至|送达|请到|请前往|前往|到|在)[【「]([^】」\n]{1,28}(?:驿站|柜|店|自提点|代收点|服务站|快递超市|兔喜生活))[】」]"#)
    private static let branchPattern = try! NSRegularExpression(
        pattern: "(?:已到达|已到|送至|请到|放入|前往)【?([^，。,；;：:【】\\s]{1,20}(?:分店|门店|店))】?(?=[，。,；;\\s]|$)")
    /// 「包裹已到创业中等学院，凭28-6-2003取货」：地点无驿站后缀，
    /// 学校/小区/社区等到站地点本身就是取件地点，作驿站名分组。
    private static let placeDestinationPattern = try! NSRegularExpression(
        pattern: "(?:已到达|已到|到达|已送至|送至|送达|请到|请前往|前往|请至|至|到)([^，。,；;：:【】\\s]{2,20}?(?:中等学院|职业学院|学院|学校|大学|中学|小学|校区|小区|社区|公寓|宿舍楼|宿舍|园区|广场|大厦|医院|村委会|村))(?=[，。,；;\\s]|凭|取件|取货|室内|室外|[0-9一二两三四五六七八九十]{1,3}号|$)")
    private static let stationPatterns: [NSRegularExpression] = {
        let keywords = stationKeywords.joined(separator: "|")
        let patterns: [String] = [
            // 已到达阳光小区菜鸟驿站 / 已放入丰巢快递柜 / 已存入快递柜 / 已存放至 / 投递至蓝店
            "(?:已到达|到达|已到|已放入|放入|已存入|存入|已存放至|存放至|已存放于|存放于|已放至|放至|寄存至|寄存于|寄存在|投递至|已送至|送至|送达|已送达|请到|请前往|前往|放到|放在|存到|存于|至|在|放)([^，。,；;：:【】]{0,24}?(?:\(keywords))(?:[（(][^）)]{1,16}[）)])?)",
            // 【妈妈驿站XX店】发件人括号
            "【([^】]{2,26}?(?:驿站|快递柜|丰巢|代收|自提|蓝店|兔喜)[^】]{0,12})】",
            // 通用：XX菜鸟驿站
            "([^，。,；;\\s【】]{2,20}?(?:\(keywords))(?:[（(][^）)]{1,16}[）)])?)"
        ]
        return patterns.map { try! NSRegularExpression(pattern: $0) }
    }()

    /// 地址标签与句首动词不属于网点名。
    private static let stationLabels = ["取件地址", "取件位置", "取件点", "驿站地址",
                                        "收货地址", "地址", "位置", "网点", "站点"]
    private static let stationPrefixes = ["您的包裹", "您的快递", "您的", "包裹", "快递", "快件",
                                          "已存放至", "存放至", "已存放于", "存放于",
                                          "已寄存至", "寄存至", "寄存在", "已放入", "放入",
                                          "已存入", "存入", "投递至", "已送至", "送至",
                                          "存放在", "放在", "已到达", "到达", "已到", "位于",
                                          "滞留提醒", "滞留", "商品已到达", "商品已到", "商品",
                                          "放至", "存至", "投递", "已入", "放", "入"]

    private static let sentenceMarkers = ["包裹", "快件", "您的", "已存入", "已放入",
                                          "已存放", "已放至", "已到达", "已送至",
                                          "请凭", "取件码", "取件密码"]

    private static func cleanStation(_ raw: String) -> String {
        var station = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        // 去掉「地址：」「取件地址：」等标签及分隔符（折叠后全角冒号可能已是半角）。
        var strippedLabel = true
        while strippedLabel {
            strippedLabel = false
            for label in stationLabels where station.hasPrefix(label) {
                var rest = station.dropFirst(label.count)
                while let first = rest.first,
                      first == ":" || first == "：" || first.isWhitespace {
                    rest = rest.dropFirst()
                }
                if rest.count >= 2 {
                    station = String(rest)
                    strippedLabel = true
                    break
                }
            }
        }
        // 反复剥掉句首动词/残留词
        var changed = true
        while changed {
            changed = false
            for prefix in stationPrefixes
            where station.hasPrefix(prefix) && station.count > prefix.count + 1 {
                station = String(station.dropFirst(prefix.count))
                changed = true
            }
        }
        // 「多多买菜商品已到自提点」：动词前的品牌/商品词不是网点名，只留自提点。
        for marker in ["商品已到达", "商品已到", "已到达", "已到"] {
            if let range = station.range(of: marker) {
                let tail = String(station[range.upperBound...])
                if tail.count >= 2 { station = tail }
                break
            }
        }
        // 柜号段不是驿站名，柜号另存 locker 标签；品牌保留好与无柜号短信同组：
        // 「春天大道2号室内兔喜快递柜」→「春天大道兔喜快递柜」，
        // 「东门丰巢快递柜1号柜」→「东门丰巢快递柜」，
        // 「阳光小区2号室内柜」→「阳光小区」。
        // 门牌「幸福路2号菜鸟驿站」号后不是柜后缀，不剥。
        let brandWords = "兔喜生活|兔喜|丰巢|菜鸟|京东|妈妈|多多|小兵|快宝|邻里|溪鸟|康泰|格格|近邻宝|速递易|收件宝|递易|喵站|熊猫快收"
        let suffixWords = "自助取件柜|智能快递柜|自助快递柜|自助柜|快递柜|智能柜|自提柜|包裹柜|取件柜|柜|格|机"
        let lockerSegments = [
            // 2号室内兔喜快递柜 / 1号柜（组1=室内外 组2=品牌 组3=后缀）
            "(?:[0-9]{1,2}|[一二两三四五六七八九十]{1,3})号(室内|室外)?(\(brandWords))?(\(suffixWords))$",
            // 室内2号柜（组1=室内外 组2=品牌 组3=后缀）
            "(室内|室外)(?:[0-9]{1,2}|[一二两三四五六七八九十]{1,3})号(\(brandWords))?(\(suffixWords))$"
        ]
        for source in lockerSegments {
            let pattern = try! NSRegularExpression(pattern: source)
            guard let match = pattern.firstMatch(
                    in: station, range: NSRange(station.startIndex..., in: station)),
                  let whole = Range(match.range, in: station) else { continue }
            func group(_ index: Int) -> String? {
                guard let range = Range(match.range(at: index), in: station) else { return nil }
                return String(station[range])
            }
            let location = group(1), brand = group(2), suffix = group(3) ?? "柜"
            let replacement: String
            if let brand {
                replacement = brand + (suffix == "格" || suffix == "机" ? suffix : "快递柜")
            } else if location != nil, suffix.count > 1 {
                replacement = suffix
            } else {
                replacement = ""
            }
            station.replaceSubrange(whole, with: replacement)
            break
        }
        return station.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 只描述网点类型、不含品牌信息的泛词，不能单独当网点名。
    private static let genericStationWords: Set<String> = [
        "驿站", "快递柜", "代收点", "自提点", "服务站", "自提柜",
        "智能柜", "包裹柜", "小卖部", "便利店", "超市", "快递超市",
        "前台", "物业", "快递站", "快递服务中心"
    ]

    /// 命中范围是否位于【…】/「…」抬头或书名号内。
    private static func isInsideBrackets(_ range: Range<String.Index>, in text: String) -> Bool {
        var before = range.lowerBound
        let after = range.upperBound
        var hasOpen = false
        var hasClose = false
        if before > text.startIndex {
            before = text.index(before: before)
            let ch = text[before]
            hasOpen = ch == "【" || ch == "「" || ch == "["
        }
        if after < text.endIndex {
            let ch = text[after]
            hasClose = ch == "】" || ch == "」" || ch == "]"
        }
        return hasOpen && hasClose
    }

    private static func usableStation(_ name: String) -> Bool {
        // 营销/营业信息不是网点名（积分兑换驿站好礼、网点：营业时间…）
        let junk = ["兑换", "积分", "活动", "好礼", "营业", "关闭", "电话", "秒杀", "领取"]
        return name.count >= 2 && name.count <= 32
            && !genericStationWords.contains(name)
            && !sentenceMarkers.contains(where: { name.contains($0) })
            && !junk.contains(where: { name.contains($0) })
    }

    /// 柜类品牌写法归一：丰巢柜/丰巢智能柜/丰巢/小区门口丰巢柜同一组，
    /// 京东柜=京东快递柜；东门/西门等具体位置前缀保留不合并。
    private static func normalizedStationName(_ name: String) -> String {
        var result = name
        for generic in ["小区门口", "楼下", "门口"] where result.hasPrefix(generic) {
            result = String(result.dropFirst(generic.count))
        }
        for variant in ["丰巢智能柜", "丰巢快递柜", "丰巢柜"] {
            result = result.replacingOccurrences(of: variant, with: "丰巢快递柜")
        }
        if result == "丰巢" { result = "丰巢快递柜" }
        result = result.replacingOccurrences(of: "京东柜", with: "京东快递柜")
        return result
    }

    private static func extractStation(from text: String) -> String {
        normalizedStationName(rawExtractStation(from: text))
    }

    private static func rawExtractStation(from text: String) -> String {
        if let point = firstMatch(pattern: pointLabelPattern, in: text) {
            let name = cleanStation(point)
            // 「网点：营业时间9:00」「代收点：已关闭」「自提点：东门取件」不是网点名
            if usableStation(name),
               !["时间", "取件", "关闭", "营业"].contains(where: { name.contains($0) }) {
                return name
            }
        }
        if let named = firstMatch(pattern: namedDestination, in: text) {
            let name = cleanStation(named)
            if name.count >= 2 { return name }
        }
        // 同一品牌有多家门店，正文的明确地址优先于通用品牌抬头。
        if let destination = firstMatch(pattern: stationPatterns[0], in: text) {
            let name = cleanStation(destination)
            if usableStation(name) { return name }
        }
        if let place = firstMatch(pattern: placeDestinationPattern, in: text) {
            let name = cleanStation(place)
            if usableStation(name) { return name }
        }
        if let branch = firstMatch(pattern: branchPattern, in: text) {
            let name = cleanStation(branch)
            if name.count >= 2 { return name }
        }
        // 「【菜鸟驿站】取件码…，地址：幸福路菜鸟驿站」：正文完整网点名
        // 比品牌抬头更具体，先取正文，再回退到抬头。
        for pattern in [stationPatterns[2], stationPatterns[1]] {
            for match in allMatchRanges(pattern: pattern, in: text) {
                // 抬头【菜鸟驿站】里的品牌词不算正文网点名。
                if isInsideBrackets(match.range, in: text) { continue }
                let name = cleanStation(match.text)
                if usableStation(name) { return name }
            }
        }
        // 没有具体网点时按品牌抬头归类。
        // 【菜鸟驿站】【多多驿站】【妈妈驿站】【兔喜生活】【京东驿站】原样，
        // 【丰巢】+ 正文快递柜 -> 丰巢快递柜。
        // 【顺丰速运】这类快递公司抬头不含驿站词，不会误认。
        if let header = firstMatch(pattern: headerPattern, in: text) {
            let brands = ["菜鸟驿站", "多多驿站", "妈妈驿站", "兔喜生活",
                          "兔喜驿站", "京东驿站", "小兵驿站", "快宝驿站",
                          "熊猫快收", "邻里驿站", "溪鸟驿站", "驿收发", "蓝店",
                          "喵站", "格格货栈", "近邻宝", "速递易", "收件宝", "递易"]
            if brands.contains(where: { header.contains($0) }) {
                return header
            }
            if header.contains("丰巢") {
                return text.contains("快递柜") ? "丰巢快递柜" : "丰巢"
            }
            if header.contains("驿站") || header.contains("快递柜")
                || header.contains("代收") || header.contains("自提") {
                return header
            }
        }
        for pattern in stationPatterns {
            guard let candidate = firstMatch(pattern: pattern, in: text) else { continue }
            let station = cleanStation(candidate)
            if usableStation(station) { return station }
        }
        // 兜底：只返回命中的网点类型
        for keyword in stationKeywords where text.contains(keyword) {
            return keyword
        }
        return ""
    }

    // MARK: - 工具

    private static func allMatchRanges(
        pattern regex: NSRegularExpression, in text: String
    ) -> [(text: String, range: Range<String.Index>)] {
        let range = NSRange(text.startIndex..., in: text)
        return regex.matches(in: text, range: range).compactMap { match in
            guard match.numberOfRanges > 1,
                  let r = Range(match.range(at: 1), in: text) else { return nil }
            return (String(text[r]), r)
        }
    }

    private static func firstMatch(pattern regex: NSRegularExpression, in text: String) -> String? {
        guard let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[range])
    }
}
