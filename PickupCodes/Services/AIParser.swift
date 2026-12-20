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
    private static let keychainService = "com.chris.pickupcodes.ai"
    private static let keychainAccount = "cloudAPIKey"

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
                continue
            }
            guard !rules.blocks(segment) else { continue }
            let safe = redactingCredentials(segment)
            guard looksLikePickupText(safe, rules: rules) else { continue }
            if active == nil { active = Providers.live(allowCloud: allowCloud) }
            guard let active else { continue }
            let input = String(safe.prefix(4000))
            let choices = [("本机", active.device), ("云端", allowCloud ? active.cloud : nil)]
            for (source, parse) in choices {
                guard let parse, !Task.isCancelled else { continue }
                let response = await parse(input)
                guard !Task.isCancelled else { return [] }
                var verified = verifiedItems(response ?? [], in: input, rules: rules)
                for index in verified.indices {
                    verified[index].aiParsed = true
                    if safe != segment { verified[index].rawText = "" }
                    let own = verified[index].rawText
                    if own.contains("免费") || own.contains("收费开始") {
                        verified[index].freeUntil = LockerDeadline.detect(own)
                    }
                }
                recordTrigger(channel: channel, source: source, success: !verified.isEmpty, count: verified.count)
                merged += verified
                // 本机正常返回空结果也视为完成，只有调用失败才考虑用户启用的云端。
                if response != nil { break }
            }
        }
        return PickupCodeParser.deduplicated(merged)
    }

    /// 把验证码/动态密码等凭据数字打码，AI 只看到上下文看不到凭据。
    static func redactingCredentials(_ text: String) -> String {
        // 连续数字、字母数字混合（AB1234）、空格分组数字（123 456）三种凭据形态都打码；
        // 打不掉的形态由 looksLikePickupText 的凭据词检查整段拦下，不外发。
        let word = #"(?:验证码|动态密码|动态口令|动态码|安全码|一次性密码|登录码|支付密码|校验码|认证码|短信口令)"#
        var result = text.replacingOccurrences(
            of: word + #"[为是：:\s]*[0-9０-９Ａ-Ｚａ-ｚA-Za-z]{4,10}(?=$|[\s，,。；;！!？?、】）\p{Han}])(?![\s，,、]+[0-9０-９Ａ-Ｚａ-ｚA-Za-z])"#,
            with: "凭据已隐藏", options: .regularExpression)
        result = result.replacingOccurrences(
            of: word + #"[为是：:\s]*[0-9０-９]{2,4}(?:[ ][0-9０-９]{2,4}){1,3}(?=$|[\s，,。；;！!？?、】）\p{Han}])"#,
            with: "凭据已隐藏", options: .regularExpression)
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
            return candidate
        }
        return PickupCodeParser.applyRules(rules, to: verified)
    }

    /// 只对像取件短信的文本调 AI，避免验证码/营销短信白白调用与误报。
    static func looksLikePickupText(_ text: String, rules: CustomRules = CustomRules()) -> Bool {
        let context = ["取件", "提货", "自提", "驿站", "快递柜", "丰巢", "包裹", "快递", "出库", "货架", "代收", "开柜"]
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
            var carrier: String?
            var platform: String?
            var note: String?
        }
        var items: [Item]
    }

    private static let instructions = """
    你是快递取件短信解析器。从用户给的短信/OCR文本中提取所有取件码，输出 JSON，不要解释。
    格式：{"items":[{"code":"取件码","station":"驿站或网点名","carrier":"快递公司","platform":"淘宝/拼多多/京东/抖音/菜鸟/短信","note":"取件密码等备注"}]}
    规则：只提取真实取件码，验证码、手机号、订单号、金额、年份不是取件码；没有取件码时输出 {"items":[]}；字段不确定就留空字符串。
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
