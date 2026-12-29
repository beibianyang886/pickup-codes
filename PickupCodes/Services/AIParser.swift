#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Foundation
#if canImport(Security)
import Security
#endif
#if canImport(FoundationModels)
import FoundationModels
#endif

/// AI 增强解析：规则解析优先，规则没解析出且文本像取件短信时才走 AI 兜底。
/// - iOS 26 且支持 Apple Intelligence：本机 Foundation Models，离线、数据不出手机。
/// - 其他设备：用户自愿在设置里填云端 API Key（OpenAI 兼容接口），默认关闭；
///   开启后仅把「规则解析失败的短信文本」发到用户填写的接口。
/// AI 结果必须过防误报校验（码格式、验证码上下文排除）才入库。
enum AIParser {

    static let cloudEnabledKey = "ai.cloudEnabled"
    static let cloudBaseURLKey = "ai.cloudBaseURL"
    static let cloudModelKey = "ai.cloudModel"
    static let freeProxyEnabledKey = "ai.freeProxyEnabled"
    /// 免费体验代理端点（Cloudflare Worker，上游 Workers AI）。
    /// 默认关闭，用户手动开启并确认脱敏转发说明后才走这一档；
    /// 服务端限流或失败时静默降级，不阻塞导入。
    static let freeProxyEndpoint = "https://pickupcodes-ai.beibianyang886.workers.dev"
    /// 与 Worker 的 APP_SHARED_SECRET 一致。写在 App 里可被逆向，只是防滥用
    /// 摩擦层，不是安全边界；真防线是服务端限流+固定 prompt+形态校验。
    static let freeProxySharedSecret = "64016249d197deb8bba4ce5bea8b239c"
    static var freeProxyConfigured: Bool { !freeProxyEndpoint.isEmpty }
    static var freeProxyEnabled: Bool {
        UserDefaults.standard.bool(forKey: freeProxyEnabledKey)
    }
    private static let keychainService = "com.chris.pickupcodes.ai"
    private static let keychainAccount = "cloudAPIKey"
    private static let deviceIDAccount = "freeProxyDeviceID"

    static var cloudEnabled: Bool {
        UserDefaults.standard.bool(forKey: cloudEnabledKey)
    }

    static var cloudBaseURL: String {
        UserDefaults.standard.string(forKey: cloudBaseURLKey) ?? "https://api.deepseek.com/v1"
    }

    static var cloudModel: String {
        UserDefaults.standard.string(forKey: cloudModelKey) ?? "deepseek-chat"
    }

    /// 本机 AI 是否可用（iOS 26 + Apple Intelligence 机型）
    static var onDeviceAvailable: Bool {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, macOS 26.0, *) {
            if case .available = SystemLanguageModel.default.availability { return true }
        }
        #endif
        return false
    }

    static var anyAvailable: Bool {
        onDeviceAvailable || (cloudEnabled && !(cloudAPIKey ?? "").isEmpty)
            || (freeProxyConfigured && freeProxyEnabled)
    }

    /// 本机 AI 状态文案：区分不支持 / 未开启 / 模型未就绪，不一律报不支持。
    static var onDeviceStatusText: String {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, macOS 26.0, *) {
            switch SystemLanguageModel.default.availability {
            case .available:
                return "可用"
            case .unavailable(.appleIntelligenceNotEnabled):
                return "未开启"
            case .unavailable(.modelNotReady):
                return "模型未就绪"
            case .unavailable:
                return "不支持"
            }
        }
        #endif
        return "不支持"
    }

    /// AI 触发记录（只记元信息，不存短信内容），设置页展示最近 20 次。
    struct TriggerLog: Codable, Identifiable {
        var id = UUID()
        var date = Date()
        var channel: String
        var source: String
        var success: Bool
        var count: Int
    }

    private static let triggerLogKey = "ai.triggerLog"
    private static let logLock = NSRecursiveLock()

    /// 触发记录只保留最近 7 天、最多 20 条，读取时自动清理过期记录。
    static var triggerLogs: [TriggerLog] {
        logLock.lock()
        defer { logLock.unlock() }
        guard let data = UserDefaults.standard.data(forKey: triggerLogKey),
              let logs = try? JSONDecoder().decode([TriggerLog].self, from: data) else { return [] }
        let cutoff = Date().addingTimeInterval(-7 * 86400)
        let kept = Array(logs.filter { $0.date >= cutoff }.prefix(20))
        if kept.count != logs.count, let encoded = try? JSONEncoder().encode(kept) {
            UserDefaults.standard.set(encoded, forKey: triggerLogKey)
        }
        return kept
    }

    static func clearTriggerLogs() {
        logLock.lock()
        defer { logLock.unlock() }
        UserDefaults.standard.removeObject(forKey: triggerLogKey)
    }

    private static func recordTrigger(channel: String, source: String, success: Bool, count: Int) {
        logLock.lock()
        defer { logLock.unlock() }
        var logs = triggerLogs
        logs.insert(TriggerLog(channel: channel, source: source, success: success, count: count), at: 0)
        if let data = try? JSONEncoder().encode(Array(logs.prefix(20))) {
            UserDefaults.standard.set(data, forKey: triggerLogKey)
        }
    }

    // MARK: - 入口

    /// 测试可注入离线模型与 HTTP 响应，正式入口只使用系统模型和用户启用的接口。
    struct Providers {
        typealias Parse = (String) async -> [ParsedPickup]?
        var device: Parse?
        var cloud: Parse?
        var freeProxy: Parse?

        static func live(allowCloud: Bool) -> Providers {
            var providers = Providers()
            if onDeviceAvailable { providers.device = onDeviceParse }
            if allowCloud && cloudEnabled, let key = cloudAPIKey, !key.isEmpty {
                let endpoint = cloudBaseURL
                let model = cloudModel
                providers.cloud = { input in
                    guard cloudEnabled, cloudBaseURL == endpoint else { return nil }
                    return await cloudParse(input, baseURL: endpoint, key: key, model: model) {
                        try await URLSession.shared.data(for: $0)
                    }
                }
            }
            // 第四档免费体验：默认关、用户引导开启；端点未配置（代理未部署）时不构造。
            if allowCloud && freeProxyConfigured && freeProxyEnabled {
                providers.freeProxy = { input in
                    guard freeProxyEnabled else { return nil }
                    return await freeProxyParse(input, endpoint: freeProxyEndpoint,
                                                secret: freeProxySharedSecret,
                                                deviceID: freeProxyDeviceID) {
                        try await URLSession.shared.data(for: $0)
                    }
                }
            }
            return providers
        }
    }

    static func parseWithFallback(_ text: String, allowCloud: Bool = true, channel: String = "导入",
                                  providers: Providers? = nil) async -> [ParsedPickup] {
        let rules = CustomRules()
        var active = providers
        var merged: [ParsedPickup] = []
        // 与本地解析共用分段，不在完整结果和逐行结果之间按数量猜测。
        for segment in PickupCodeParser.inputSegments(text) {
            guard !Task.isCancelled else { return [] }
            let local = PickupCodeParser.parseAll(segment, rules: rules)
            if !local.isEmpty {
                merged += local
                // 同一行混有标准码与暗号时，暗号分句单独走 AI，不漏第二件。
                merged += await secretCodeClauses(in: segment, rules: rules,
                                                  channel: channel, allowCloud: allowCloud,
                                                  providers: &active)
                continue
            }
            merged += await aiParse(segment, rules: rules, channel: channel,
                                    allowCloud: allowCloud, providers: &active)
        }
        return PickupCodeParser.deduplicated(merged)
    }

    /// 规则已命中标准码的段里，含「暗号/口令」的分句可能藏着第二件，
    /// 单独送 AI 核对；普通详情分句不触发，避免白白调用。
    private static func secretCodeClauses(in segment: String, rules: CustomRules,
                                          channel: String, allowCloud: Bool,
                                          providers: inout Providers?) async -> [ParsedPickup] {
        let clauses = segment.components(separatedBy: CharacterSet(charactersIn: "，。；;！？!?\n"))
        var results: [ParsedPickup] = []
        for clause in clauses where clause.contains("暗号") || clause.contains("口令") {
            guard PickupCodeParser.parseAll(clause, rules: rules).isEmpty else { continue }
            results += await aiParse(clause, rules: rules, channel: channel,
                                     allowCloud: allowCloud, providers: &providers)
        }
        return results
    }

    private static func aiParse(_ segment: String, rules: CustomRules,
                                channel: String, allowCloud: Bool,
                                providers: inout Providers?) async -> [ParsedPickup] {
        guard !rules.blocks(segment) else { return [] }
        // 截止时间先在本机从原文提取：脱敏清空原文后不连带丢掉提醒。
        let localDeadline = LockerDeadline.detect(segment)
        let safe = redactingCredentials(segment)
        guard looksLikePickupText(safe, rules: rules) else { return [] }
        if providers == nil { providers = Providers.live(allowCloud: allowCloud) }
        guard let active = providers else { return [] }
        let input = String(safe.prefix(4000))
        // 顺序：本机 → 自带 Key 云端 → 免费体验代理。填了自己 Key 的永远先走自己的。
        let choices = [("本机", active.device), ("云端", allowCloud ? active.cloud : nil),
                       ("免费体验", allowCloud ? active.freeProxy : nil)]
        for (source, parse) in choices {
            guard let parse, !Task.isCancelled else { continue }
            let response = await parse(input)
            guard !Task.isCancelled else { return [] }
            var verified = verifiedItems(response ?? [], in: input, rules: rules)
            for index in verified.indices {
                verified[index].aiParsed = true
                if safe != segment { verified[index].rawText = "" }
                let own = verified[index].rawText
                verified[index].freeUntil = localDeadline
                    ?? LockerDeadline.detect(own)
            }
            recordTrigger(channel: channel, source: source, success: !verified.isEmpty, count: verified.count)
            // 本机正常返回空结果也视为完成，只有调用失败才考虑用户启用的云端。
            if response != nil { return verified }
            if !verified.isEmpty { return verified }
        }
        return []
    }

    /// 常见姓氏字符类（句首/句中姓名脱敏共用）。
    private static let surnameClass = "[赵钱孙李周吴郑王冯陈褚卫蒋沈韩杨朱秦尤许何吕施张孔曹严华金魏陶姜戚谢邹喻柏水窦章云苏潘葛奚范彭郎鲁韦昌马苗凤花方俞任袁柳酆鲍史唐费廉岑薛雷贺倪汤滕殷罗毕郝邬安常乐于时傅皮卞齐康伍余元卜顾孟平黄和穆萧尹姚邵湛汪祁毛禹狄米贝明臧计伏成戴谈宋茅庞熊纪舒屈项祝董梁杜阮蓝闵席季麻强贾路娄危江童颜郭梅盛林刁钟徐邱骆高夏蔡田樊胡凌霍虞万支柯昝管卢莫经房裘缪干解应宗丁宣贲邓郁单杭洪包诸左石崔吉钮龚程嵇邢滑裴陆荣翁荀羊於惠甄曲家封芮羿储靳汲邴糜松井段富巫乌焦巴弓牧隗山谷车侯宓蓬全郗班仰秋仲伊宫宁仇栾暴甘钭厉戎祖武符刘景詹束龙叶幸司韶郜黎蓟薄印宿白怀蒲邰从鄂索咸籍赖卓蔺屠蒙池乔阴胥能苍双闻莘党翟谭贡劳逄姬申扶堵冉宰郦雍郤璩桑桂濮牛寿通边扈燕冀郏浦尚农温别庄晏柴瞿阎充慕连茹习宦艾鱼容向古易慎戈廖庾终暨居衡步都耿满弘匡国文寇广禄阙东欧殳沃利蔚越夔隆师巩厍聂晁勾敖融冷訾辛阚那简饶空曾毋沙乜养鞠须丰巢关蒯相查后荆红游竺权逯盖益桓公]"

    /// 送 AI 前脱敏：凭据整段打码，手机号、详细门牌、姓名不外发。
    /// 先把全角数字/字母折成半角再匹配，全角手机号不能绕过；
    /// 分组凭据的分隔空白不限单个空格，连续空格也不留尾巴。
    /// 打不掉的凭据形态由 looksLikePickupText 的凭据词检查整段拦下。
    static func redactingCredentials(_ text: String) -> String {
        let word = #"(?:验证码|动态密码|动态口令|动态码|安全码|一次性密码|登录码|支付密码|校验码|认证码|短信口令)"#
        // 只折全角字母数字，不动标点：整段折叠会把「，」变「,」，
        // 既让无隐私内容的短信也被判为已脱敏，又破坏姓名等前瞻匹配。
        var result = String(text.map { character -> Character in
            guard character.unicodeScalars.count == 1,
                  let scalar = character.unicodeScalars.first,
                  (0xFF10...0xFF19).contains(scalar.value)
                    || (0xFF21...0xFF3A).contains(scalar.value)
                    || (0xFF41...0xFF5A).contains(scalar.value),
                  let folded = UnicodeScalar(scalar.value - 0xFEE0)
            else { return character }
            return Character(folded)
        })
        // 空格分组凭据先整段遮：12 34  56、12 34 56 78 90、123 456 7 都不留尾巴。
        result = result.replacingOccurrences(
            of: word + #"[为是：:\s]*[0-9]{1,4}(?:\s+[0-9]{1,4}){1,7}(?=$|[\s，,。；;！!？?、】）\p{Han}])"#,
            with: "凭据已隐藏", options: .regularExpression)
        result = result.replacingOccurrences(
            of: word + #"[为是：:\s]*[0-9A-Za-z]{4,10}(?=$|[\s，,。；;！!？?、】）\p{Han}])(?![\s，,、]+[0-9A-Za-z])"#,
            with: "凭据已隐藏", options: .regularExpression)
        // 手机号（含空格/连字符分组）整段移除。
        result = result.replacingOccurrences(
            of: #"(?:联系电话|联系方式|手机号|手机|电话)?[为是：:\s]*1[3-9][0-9](?: ?-? ?[0-9]){8}(?![0-9])"#,
            with: "电话已隐藏", options: .regularExpression)
        // 收件地址整段移除（个人住址不是解析取件码所需信息）。
        result = result.replacingOccurrences(
            of: #"(?:收件地址|收货地址|住址)[为是：:\s]*[^\s，。；;]*[0-9][^\s，。；;]*"#,
            with: "地址已隐藏", options: .regularExpression)
        // 详细门牌：幸福路3号楼101室、幸福路8号3栋1201室等整段移除。
        result = result.replacingOccurrences(
            of: #"(?:(?![包裹快递])[\p{Han}]){1,6}(?:路|街|巷|大道|胡同)\s*[0-9]{0,4}\s*号?(?:\s*[0-9]{1,4}\s*(?:号楼|栋|幢|单元|层|楼|室))+"#,
            with: "地址已隐藏", options: .regularExpression)
        // 春天小区3幢2单元1201室、3栋2单元501室、2单元1201室。
        result = result.replacingOccurrences(
            of: #"(?:(?:(?![包裹快递到放柜站门])[\p{Han}]){1,8}(?:小区|社区|花园|苑|府|城|湾|园|里|村))?\s*[0-9]{1,3}\s*(?:号楼|栋|幢)(?:\s*[0-9]{1,2}\s*单元)?(?:\s*[0-9]{1,4}\s*室)?"#,
            with: "地址已隐藏", options: .regularExpression)
        result = result.replacingOccurrences(
            of: #"[0-9]{1,2}\s*单元\s*[0-9]{1,4}\s*室"#,
            with: "地址已隐藏", options: .regularExpression)
        // 句中姓名：收件人张三，… / 联系张先生。姓氏锚定防误伤站名。
        result = result.replacingOccurrences(
            of: #"(?:收件人|收货人|联系人|姓名)[为是：:\s]*"# + surnameClass
                + #"[\p{Han}]{1,2}?(?=[，。,；;、\s]|$|包裹|快递|电话|手机|地址)"#,
            with: "姓名已隐藏", options: .regularExpression)
        result = result.replacingOccurrences(
            of: surnameClass + #"(?:先生|女士|小姐)"#,
            with: "姓名已隐藏", options: .regularExpression)
        // 句首姓名（张三，包裹…）：常见姓氏+1–2 字，后接包裹语境才移除。
        result = result.replacingOccurrences(
            of: #"^(?:【[^】]*】)?"# + surnameClass
                + #"[\p{Han}]{1,2}(?=[，,]\s*(?:您|你的|您的)?(?:包裹|快递))"#,
            with: "姓名已隐藏", options: .regularExpression)
        return result
    }

    /// 多条短信一起交给模型时，只保留能定位到唯一一条原文的结果。
    static func verifiedItems(_ items: [ParsedPickup], in text: String, rules: CustomRules) -> [ParsedPickup] {
        guard !items.isEmpty else { return [] }
        let source = String(text.prefix(4000))
        let messages = PickupCodeParser.separateMessages(source) ?? [source]
        let verified = items.compactMap { item -> ParsedPickup? in
            var candidate = item
            candidate.code = normalizedCode(candidate.code)
            let matches = messages.filter { validate(candidate, in: $0) }
            guard matches.count == 1 else { return nil }
            candidate.rawText = matches[0]
            // 模型漏填柜号时从本条原文补提取，不借相邻短信的柜号。
            if candidate.locker.isEmpty {
                candidate.locker = LockerLabel.extract(from: matches[0])
            }
            return candidate
        }
        return PickupCodeParser.applyRules(rules, to: verified)
    }

    /// 只对像取件短信的文本调 AI，避免验证码/营销短信白白调用与误报。
    static func looksLikePickupText(_ text: String, rules: CustomRules = CustomRules()) -> Bool {
        let context = ["取件", "取货", "提货", "自提", "驿站", "快递柜", "丰巢", "包裹", "快递", "出库", "货架", "代收", "开柜"]
        // 无法安全打码、尚在运输或用户主动屏蔽的片段不送模型。
        let compact = text.folding(options: .widthInsensitive, locale: nil).filter { !$0.isWhitespace }
        guard !rules.blocks(text), !rules.blocks(compact),
              !PickupCodeParser.containsCredential(compact),
              !PickupCodeParser.transitOnly(compact), !PickupCodeParser.completedOnly(compact),
              compact.contains(where: { $0.isNumber }) else { return false }
        return context.contains(where: { compact.contains($0) })
    }

    /// 与本地解析共用号码、日期和长度限制，避免从电话或运单中截取一段数字。
    static func validate(_ item: ParsedPickup, in text: String) -> Bool {
        let code = normalizedCode(item.code)
        guard code.count >= 4, PickupCodeParser.isValidCode(code),
              code.range(of: #"^[A-Za-z0-9]+(?:-[A-Za-z0-9]+)*\z"#, options: .regularExpression) != nil else {
            return false
        }
        let compact = text.folding(options: .widthInsensitive, locale: nil).filter { !$0.isWhitespace }
        guard !PickupCodeParser.containsCredential(compact), !PickupCodeParser.transitOnly(compact),
              !PickupCodeParser.completedOnly(compact) else { return false }
        let token = #"(?<![A-Za-z0-9-])"# + code + #"(?![A-Za-z0-9-])"#
        var start = compact.startIndex
        while let match = compact.range(of: token, options: [.regularExpression, .caseInsensitive],
                                         range: start..<compact.endIndex) {
            let after = compact[match.upperBound...]
            if !PickupCodeParser.excludesCode(in: compact, range: match),
               !after.hasPrefix("年"), !after.hasPrefix("元"), !after.hasPrefix("号柜") {
                return true
            }
            start = match.upperBound
        }
        return false
    }

    // MARK: - AI 调用

    private struct AIResult: Decodable {
        struct Item: Decodable {
            var code: String
            var station: String?
            var locker: String?
            var carrier: String?
            var platform: String?
            var note: String?
        }
        var items: [Item]
    }

    private static let instructions = """
    你是快递取件短信解析器。从用户给的短信/OCR文本中提取所有取件码，输出 JSON，不要解释。
    格式：{"items":[{"code":"取件码","station":"驿站或网点名","locker":"柜号如1号柜","carrier":"快递公司","platform":"淘宝/拼多多/京东/抖音/菜鸟/短信","note":"取件密码等备注"}]}
    规则：只提取真实取件码，验证码、手机号、订单号、金额、年份不是取件码；没有取件码时输出 {"items":[]}；字段不确定就留空字符串。locker 只填自助取件柜柜号（如"1号柜""2号室内柜""3号室外柜""6号格"，中文数字转阿拉伯数字，室内/室外要保留），没有柜号留空；同码分属不同柜号时分别输出一条。
    """

    /// 与本地解析统一码形态：去首尾空白、全角转半角、减号归一、大写、去掉首尾连字符。
    /// 模型偶尔返回小写或全角码，必须和规则解析得到的码一致才能比对与入库。
    static func normalizedCode(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: .widthInsensitive, locale: nil)
            .replacingOccurrences(of: "[−‐‑–—]", with: "-", options: .regularExpression)
            .replacingOccurrences(of: "\\s+", with: "", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "- "))
            .uppercased()
    }

    /// 模型可能用别名描述平台，统一映射到 App 的枚举值。
    private static func mappedPlatform(_ raw: String?) -> PickupPlatform {
        let value = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.widthInsensitive, .caseInsensitive], locale: nil)
        switch value {
        case "淘宝", "菜鸟", "淘宝/菜鸟", "天猫", "taobao": return .taobao
        case "拼多多", "多多", "pinduoduo": return .pinduoduo
        case "京东", "jd": return .jd
        case "抖音", "douyin": return .douyin
        case "短信", "sms": return .sms
        case "其他", "other": return .other
        default: return .sms
        }
    }

    private static func map(_ result: AIResult, rawText: String) -> [ParsedPickup] {
        result.items.map { item in
            ParsedPickup(
                code: normalizedCode(item.code),
                station: String((item.station ?? "").prefix(64)),
                locker: LockerLabel.normalized(item.locker),
                carrier: String((item.carrier ?? "").prefix(32)),
                platform: mappedPlatform(item.platform),
                note: String((item.note ?? "").prefix(128)),
                rawText: rawText)
        }
    }

    static func decode(_ json: String, rawText: String) -> [ParsedPickup]? {
        // 容忍模型在 JSON 外包一层代码块/说明文字
        guard let start = json.firstIndex(of: "{"), let end = json.lastIndex(of: "}"), start <= end else { return nil }
        let slice = String(json[start...end])
        guard let data = slice.data(using: .utf8),
              let result = try? JSONDecoder().decode(AIResult.self, from: data) else { return nil }
        return map(result, rawText: rawText)
    }

    // MARK: 本机 Foundation Models

    private static func onDeviceParse(_ text: String) async -> [ParsedPickup]? {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, macOS 26.0, *) {
            do {
                let session = LanguageModelSession(instructions: instructions)
                let response = try await session.respond(to: text)
                return decode(response.content, rawText: text)
            } catch {
                return nil
            }
        }
        #endif
        return nil
    }

    // MARK: 云端 OpenAI 兼容接口

    static func cloudParse(_ text: String, baseURL: String, key: String, model: String,
                           send: (URLRequest) async throws -> (Data, URLResponse)) async -> [ParsedPickup]? {
        guard !key.isEmpty,
              let base = URL(string: baseURL.trimmingCharacters(in: .whitespacesAndNewlines)),
              base.scheme?.lowercased() == "https", base.host?.isEmpty == false,
              base.user == nil, base.password == nil, base.query == nil, base.fragment == nil else { return nil }
        let url = base.appendingPathComponent("chat").appendingPathComponent("completions")
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        let body: [String: Any] = [
            "model": model,
            "temperature": 0,
            "messages": [
                ["role": "system", "content": instructions],
                ["role": "user", "content": text],
            ],
        ]
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        guard let (data, response) = try? await send(request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = object["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any],
              let content = message["content"] as? String else { return nil }
        return decode(content, rawText: text)
    }

    // MARK: 免费体验代理（第四档）

    /// 设备随机 ID：首次生成存 Keychain，不随备份导出；服务端按它做每日限流。
    static var freeProxyDeviceID: String {
        #if canImport(Security)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: deviceIDAccount,
            kSecReturnData as String: true,
        ]
        var item: CFTypeRef?
        if SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
           let data = item as? Data, let existing = String(data: data, encoding: .utf8),
           !existing.isEmpty {
            return existing
        }
        let created = UUID().uuidString
        var add = query
        add.removeValue(forKey: kSecReturnData as String)
        add[kSecValueData as String] = Data(created.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(add as CFDictionary, nil)
        return created
        #else
        let key = "ai.freeProxyDeviceID.fallback"
        if let existing = UserDefaults.standard.string(forKey: key) { return existing }
        let created = UUID().uuidString
        UserDefaults.standard.set(created, forKey: key)
        return created
        #endif
    }

    /// sig = hex(HMAC-SHA256(secret, deviceId + "." + ts + "." + sha256hex(text)))
    /// 与 worker.js 对齐；共享密钥只是防滥用摩擦层（见常量注释）。
    static func freeProxySignature(deviceID: String, ts: Int64, text: String, secret: String) -> String {
        let message = "\(deviceID).\(ts).\(sha256Hex(Data(text.utf8)))"
        return hmacSHA256Hex(key: Data(secret.utf8), message: Data(message.utf8))
    }

    static func freeProxyParse(_ text: String, endpoint: String, secret: String, deviceID: String,
                               now: Date = Date(),
                               send: (URLRequest) async throws -> (Data, URLResponse)) async -> [ParsedPickup]? {
        guard let base = URL(string: endpoint.trimmingCharacters(in: .whitespacesAndNewlines)),
              base.scheme?.lowercased() == "https", base.host?.isEmpty == false,
              base.user == nil, base.password == nil, base.query == nil, base.fragment == nil else { return nil }
        let ts = Int64(now.timeIntervalSince1970 * 1000)
        var request = URLRequest(url: base.appendingPathComponent("parse"), timeoutInterval: 8)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: [String: Any] = [
            "text": text,
            "deviceId": deviceID,
            "ts": ts,
            "sig": freeProxySignature(deviceID: deviceID, ts: ts, text: text, secret: secret),
        ]
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        // 限流/上游失败一律 nil 静默降级，不阻塞导入、不弹窗。
        guard let (data, response) = try? await send(request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let content = String(data: data, encoding: .utf8) else { return nil }
        return decode(content, rawText: text)
    }

    // 纯 Swift SHA-256/HMAC：Linux 回归测试无 CryptoKit，与 Worker 向量对齐靠它。
    static func sha256Hex(_ data: Data) -> String {
        sha256(data).map { String(format: "%02x", $0) }.joined()
    }

    static func hmacSHA256Hex(key: Data, message: Data) -> String {
        var blockKey = [UInt8](key)
        if blockKey.count > 64 { blockKey = sha256(Data(blockKey)) }
        blockKey += Array(repeating: 0, count: 64 - blockKey.count)
        let inner = sha256(Data(blockKey.map { $0 ^ 0x36 }) + message)
        let outer = sha256(Data(blockKey.map { $0 ^ 0x5c }) + Data(inner))
        return outer.map { String(format: "%02x", $0) }.joined()
    }

    private static func sha256(_ data: Data) -> [UInt8] {
        let k: [UInt32] = [
            0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
            0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
            0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
            0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
            0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
            0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
            0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
            0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
        ]
        var h: [UInt32] = [0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a,
                           0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19]
        var bytes = [UInt8](data)
        let bitLength = UInt64(bytes.count) * 8
        bytes.append(0x80)
        while bytes.count % 64 != 56 { bytes.append(0) }
        for shift in stride(from: 56, through: 0, by: -8) {
            bytes.append(UInt8((bitLength >> UInt64(shift)) & 0xff))
        }
        func rotr(_ x: UInt32, _ n: UInt32) -> UInt32 { (x >> n) | (x << (32 - n)) }
        for chunkStart in stride(from: 0, to: bytes.count, by: 64) {
            var w = [UInt32](repeating: 0, count: 64)
            for i in 0..<16 {
                let j = chunkStart + i * 4
                w[i] = UInt32(bytes[j]) << 24 | UInt32(bytes[j + 1]) << 16
                    | UInt32(bytes[j + 2]) << 8 | UInt32(bytes[j + 3])
            }
            for i in 16..<64 {
                let s0 = rotr(w[i - 15], 7) ^ rotr(w[i - 15], 18) ^ (w[i - 15] >> 3)
                let s1 = rotr(w[i - 2], 17) ^ rotr(w[i - 2], 19) ^ (w[i - 2] >> 10)
                w[i] = w[i - 16] &+ s0 &+ w[i - 7] &+ s1
            }
            var (a, b, c, d, e, f, g, hh) = (h[0], h[1], h[2], h[3], h[4], h[5], h[6], h[7])
            for i in 0..<64 {
                let s1 = rotr(e, 6) ^ rotr(e, 11) ^ rotr(e, 25)
                let ch = (e & f) ^ (~e & g)
                let t1 = hh &+ s1 &+ ch &+ k[i] &+ w[i]
                let s0 = rotr(a, 2) ^ rotr(a, 13) ^ rotr(a, 22)
                let maj = (a & b) ^ (a & c) ^ (b & c)
                let t2 = s0 &+ maj
                hh = g; g = f; f = e; e = d &+ t1; d = c; c = b; b = a; a = t1 &+ t2
            }
            h = [h[0] &+ a, h[1] &+ b, h[2] &+ c, h[3] &+ d,
                 h[4] &+ e, h[5] &+ f, h[6] &+ g, h[7] &+ hh]
        }
        return h.flatMap { [UInt8($0 >> 24), UInt8(($0 >> 16) & 0xff), UInt8(($0 >> 8) & 0xff), UInt8($0 & 0xff)] }
    }

    // MARK: - API Key（Keychain）

    static var cloudAPIKey: String? {
        #if canImport(Security)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainAccount,
            kSecReturnData as String: true,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
        #else
        return nil
        #endif
    }

    static func setCloudAPIKey(_ key: String) {
        #if canImport(Security)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainAccount,
        ]
        SecItemDelete(query as CFDictionary)
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var add = query
        add[kSecValueData as String] = Data(trimmed.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(add as CFDictionary, nil)
        #endif
    }
}
