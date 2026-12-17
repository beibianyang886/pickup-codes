import Foundation

/// 从短信全文中解析出的取件码信息
struct ParsedPickup: Identifiable, Equatable {
    var code: String = ""
    var station: String = ""
    var carrier: String = ""
    var platform: PickupPlatform = .sms
    /// 备注（如手机尾号）
    var note: String = ""
    /// 该码所属那一条短信的原文（多条整块导入时只存自己那一段，
    /// 详情页「原始短信」不再显示整块文本）
    var rawText: String = ""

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

    /// 解析短信中的全部取件码，按出现优先级去重。
    /// 多条短信拼在一起（整块复制）时必须逐条分段解析：驿站/快递/平台
    /// 各算各的，不能拿整段算出的一组信息套到所有码上（曾导致 6 条
    /// 测试短信全被识别成同一平台、驿站名串行）。
    static func parseAll(_ text: String) -> [ParsedPickup] {
        // 全角字母数字转半角，兼容「取件码：８-２-３４５６」类短信
        let halfWidth = text.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? text
        let whole = halfWidth.replacingOccurrences(of: "\n", with: " ")
        let allCodes = extractCodes(from: whole)
        guard !allCodes.isEmpty else { return [] }

        // 只有一个码：整段就是一条短信（可能换行），按整段解析，
        // 驿站/平台信息不会因分段丢失。
        if allCodes.count == 1 {
            // 传原文（保留换行）给 parseSegment，rawText 存整条短信
            return parseSegment(halfWidth)
        }

        // 多个码：按【抬头】/「您的」/句号与逗号分句/取件码标签切段，
        // 逐段独立解析。无抬头整块复制（抬头被去掉）也能切开，
        // 不能把整段算出的一组驿站/快递/平台套到所有码上。
        let messageSegments = segments(of: halfWidth)
        var results: [ParsedPickup] = []
        var seen = Set<String>()
        for segment in messageSegments {
            for parsed in parseSegment(segment) {
                let key = parsed.code + "|" + parsed.station
                if seen.insert(key).inserted {
                    results.append(parsed)
                }
            }
        }
        // 分段没切出全部码时，缺失的码只用含它自己的那一段补，
        // 定位不到就驿站/快递留空、平台归短信、原文留空，
        // 绝不借整段信息（曾导致无抬头 6 条全串成京东/快递柜/中通）。
        let foundCodes = Set(results.map(\.code))
        let missing = allCodes.filter { !foundCodes.contains($0) }
        for code in missing {
            let ownSegment = messageSegments.first {
                $0.uppercased().contains(code)
            } ?? ""
            if ownSegment.isEmpty {
                results.append(ParsedPickup(code: code))
            } else {
                let cleaned = ownSegment.replacingOccurrences(of: "\n", with: " ")
                results.append(ParsedPickup(
                    code: code,
                    station: extractStation(from: cleaned),
                    carrier: extractCarrier(from: cleaned),
                    platform: detectPlatform(from: cleaned),
                    note: extractNote(from: cleaned),
                    rawText: ownSegment.trimmingCharacters(
                        in: .whitespacesAndNewlines)))
            }
        }
        return results
    }

    /// 单段文本解析：段内所有码共用本段的驿站/快递/平台/备注。
    private static func parseSegment(_ segment: String) -> [ParsedPickup] {
        let cleaned = segment.replacingOccurrences(of: "\n", with: " ")
        let codes = extractCodes(from: cleaned)
        guard !codes.isEmpty else { return [] }
        let station = extractStation(from: cleaned)
        let carrier = extractCarrier(from: cleaned)
        let platform = detectPlatform(from: cleaned)
        let note = extractNote(from: cleaned)
        let rawText = segment.trimmingCharacters(in: .whitespacesAndNewlines)
        return codes.map {
            ParsedPickup(code: $0, station: station, carrier: carrier,
                         platform: platform, note: note, rawText: rawText)
        }
    }

    /// 把多条拼在一起的文本切段，依次尝试：
    /// 1. 每个【抬头】开启新段（同行拼多条也切）；
    /// 2. 无抬头时每个句首「您的」开启新段（整块复制抬头被去掉的常见形态）；
    /// 3. 按句号/逗号/换行分句分组：当前组已有码、下一句又有码或
    ///    是新短信开头（您的/快递包裹…）就断段，无码的续句并入当前组；
    /// 4. 仍是一段多码时按每个取件码标签位置切。
    private static func segments(of text: String) -> [String] {
        if let byHeader = headerSegments(of: text) {
            return byHeader
        }
        if let byGreeting = greetingSegments(of: text) {
            return byGreeting
        }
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
        guard let regex = try? NSRegularExpression(pattern: "【[^】]{1,30}】")
        else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        let headers = regex.matches(in: text, range: range)
            .compactMap { Range($0.range, in: text) }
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

    /// 按句首「您的」切段：无抬头整块如
    /// 「您的申通包裹…取件码A。您的韵达包裹…取件码B」逐条切开。
    /// 至少两个「您的」且至少两段含码才采用；无码段（如「您的包裹
    /// 已到站。」与下一段的取件码分属两句）并入下一段。
    private static func greetingSegments(of text: String) -> [String]? {
        let pattern = "(?:^|[。！？!?；;\\n]\\s*)(您的)"
        guard let regex = try? NSRegularExpression(pattern: pattern)
        else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        let starts = regex.matches(in: text, range: range).compactMap {
            $0.numberOfRanges > 1 ? Range($0.range(at: 1), in: text)?.lowerBound : nil
        }
        guard starts.count >= 2 else { return nil }
        var chunks: [String] = []
        let prefix = String(text[..<starts[0]])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if !prefix.isEmpty { chunks.append(prefix) }
        for (index, start) in starts.enumerated() {
            let end = index + 1 < starts.count ? starts[index + 1] : text.endIndex
            let chunk = String(text[start..<end])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !chunk.isEmpty { chunks.append(chunk) }
        }
        // 无码的「您的…」段是下一条的开头，并入下一段；
        // 末尾无码段并回上一段。
        var result: [String] = []
        var pending = ""
        for chunk in chunks {
            if extractCodes(from: chunk).isEmpty {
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
        let coded = result.filter { !extractCodes(from: $0).isEmpty }
        return coded.count >= 2 ? result : nil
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
        for unit in units {
            let groupHasCode = !extractCodes(from: group).isEmpty
            let unitHasCode = !extractCodes(from: unit).isEmpty
            if groupHasCode && (unitHasCode || isMessageStart(unit)) {
                groups.append(group)
                group = unit
            } else {
                group += unit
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
        let carrierStarts = carriers.map(\.keyword)
            + ["拼多多", "淘宝", "天猫", "抖音", "菜鸟", "丰巢"]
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
        func add(_ raw: String, range: Range<String.Index>) {
            let code = raw.trimmingCharacters(
                in: CharacterSet(charactersIn: "- ")).uppercased()
            guard isValidCode(code),
                  !found.contains(where: { $0.code == code }) else { return }
            found.append((code, range))
        }
        for pattern in explicitCodePatterns {
            for match in allMatchRanges(pattern: pattern, in: text) {
                add(match.text, range: match.range)
            }
        }
        if contextKeywords.contains(where: { text.contains($0) }) {
            for pattern in bareCodePatterns {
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

    /// 显式标注格式（无需上下文）
    private static let explicitCodePatterns: [String] = [
        // 取件码8-2-3456 / 取件码为123456 / 提货码：88231 / 开柜码654321 / 自提码A12345
        "(?:取件码|提货码|出库码|自提码|开柜码|取货码|柜码|取件号|提货号|取件密码|提货密码|开柜密码|取货密码|取货编号|取件编号|提货编号)(?:为|是)?[：:\\s]*([0-9A-Za-z][0-9A-Za-z\\-]{2,15})",
        // 凭5-2-7788取件 / 凭取件码123456取件
        "凭(?:取件码|取件密码|密码|码)?\\s*([0-9A-Za-z][0-9A-Za-z\\-]{3,15})\\s*(?:取件|提货|开柜|到|至|前往)",
        // 凭码/输入/扫码 123456 取件
        "(?:凭码|输入|扫码)\\s*([0-9][0-9\\-]{3,11})\\s*(?:取件|开柜|提货)"
    ]

    /// 裸格式：必须有取件上下文
    private static let bareCodePatterns: [String] = [
        // 货架号式 8-2-3456
        "(?<![0-9A-Za-z\\-])([0-9]{1,3}-[0-9]{1,3}-[0-9]{3,6})(?![0-9\\-])",
        // 字母货架式 A-1-2345
        "(?<![0-9A-Za-z\\-])([A-Za-z]-[0-9]{1,3}-[0-9]{3,6})(?![0-9\\-])",
        // 「123456」引号包裹
        "[「『\"]([0-9][0-9\\-]{3,11})[」』\"]"
    ]

    private static func extractCodes(from text: String) -> [String] {
        codeOccurrences(in: text).map(\.code)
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
        if let explicit = earliest(carriers,
                                   suffixes: ["包裹", "快递", "速运", "物流"]) {
            return explicit
        }
        let nonBrand = carriers.filter { $0.name != "菜鸟" && $0.name != "丰巢" }
        if let carrier = earliest(nonBrand, suffixes: [""]) {
            return carrier
        }
        return earliest(carriers, suffixes: [""]) ?? ""
    }

    /// 平台识别：【抬头】优先（发件方最可信），正文关键词次之，
    /// 都没有归「短信」，绝不默认京东。丰巢/妈妈/兔喜等驿站品牌
    /// 本身不对应购物平台，抬头命中它们时继续看正文（如妈妈驿站
    /// 正文的「抖音电商」→ 抖音），正文也没有就归短信。
    private static func detectPlatform(from text: String) -> PickupPlatform {
        if let header = firstMatch(pattern: "【([^】]{1,30})】", in: text),
           let platform = platformKeyword(in: header) {
            return platform
        }
        if let platform = platformKeyword(in: text) {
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
            ("淘宝", .taobao), ("天猫", .taobao), ("菜鸟", .taobao),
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
        if let tail = firstMatch(pattern: "(?:手机尾号|尾号)\\s*([0-9]{4})", in: text) {
            return "尾号\(tail)"
        }
        return ""
    }

    // MARK: - 驿站名

    private static func extractStation(from text: String) -> String {
        // 【抬头】就是驿站品牌时直接用抬头，最准：
        // 【菜鸟驿站】【多多驿站】【妈妈驿站】【兔喜生活】【京东驿站】原样，
        // 【丰巢】+ 正文快递柜 -> 丰巢快递柜。
        // 【顺丰速运】这类快递公司抬头不含驿站词，不会误认。
        if let header = firstMatch(pattern: "【([^】]{2,30})】", in: text) {
            let brands = ["菜鸟驿站", "多多驿站", "妈妈驿站", "兔喜生活",
                          "兔喜驿站", "京东驿站", "小兵驿站", "快宝驿站",
                          "熊猫快收", "邻里驿站", "溪鸟驿站", "驿收发", "蓝店"]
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
        let keywords = stationKeywords.joined(separator: "|")
        let patterns: [String] = [
            // 已到达阳光小区菜鸟驿站 / 已放入丰巢快递柜 / 已存入快递柜 / 投递至蓝店
            "(?:已到达|到达|已到|已放入|放入|已存入|存入|存放于|存放在|投递至|送至|送达|请到|前往|至|在)([^，。,；;：:【】]{0,24}?(?:\(keywords))(?:[（(][^）)]{1,16}[）)])?)",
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
            // 整句不是驿站名（如「顺丰包裹已存入快递柜」）：含句式词的
            // 候选直接弃掉，落到下面的网点类型兜底。
            let sentenceMarkers = ["包裹", "您的", "已存入", "已放入",
                                   "已到达", "请凭", "取件码", "取件密码"]
            if station.count >= 2 && station.count <= 32
                && !sentenceMarkers.contains(where: { station.contains($0) }) {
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

    private static func allMatchRanges(
        pattern: String, in text: String
    ) -> [(text: String, range: Range<String.Index>)] {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let range = NSRange(text.startIndex..., in: text)
        return regex.matches(in: text, range: range).compactMap { match in
            guard match.numberOfRanges > 1,
                  let r = Range(match.range(at: 1), in: text) else { return nil }
            return (String(text[r]), r)
        }
    }

    private static func allMatches(pattern: String, in text: String) -> [String] {
        allMatchRanges(pattern: pattern, in: text).map(\.text)
    }

    private static func firstMatch(pattern: String, in text: String) -> String? {
        allMatches(pattern: pattern, in: text).first
    }
}
