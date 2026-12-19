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

    /// 触发记录只保留最近 7 天、最多 20 条，读取时自动清理过期记录。
    static var triggerLogs: [TriggerLog] {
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
        UserDefaults.standard.removeObject(forKey: triggerLogKey)
    }

    private static func recordTrigger(channel: String, source: String, success: Bool, count: Int) {
        var logs = triggerLogs
        logs.insert(TriggerLog(channel: channel, source: source, success: success, count: count), at: 0)
        if let data = try? JSONEncoder().encode(Array(logs.prefix(20))) {
            UserDefaults.standard.set(data, forKey: triggerLogKey)
        }
    }

    // MARK: - 入口

    /// 规则优先，逐段兜底：整块多条时每行先走规则，规则为空且像取件
    /// 短信的行单独走 AI，不再因整块认出几条就放弃其余条目；含验证码
    /// 的行先把凭据数字打码再送 AI，凭据本身不离开手机。
    static func parseWithFallback(_ text: String, allowCloud: Bool = true,
                                  channel: String = "导入") async -> [ParsedPickup] {
        let rules = CustomRules()
        let whole = PickupCodeParser.parseAll(text, rules: rules)
        let lines = text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard lines.count >= 2 else {
            if !whole.isEmpty { return whole }
            return await aiFallback(for: text, rules: rules, allowCloud: allowCloud, channel: channel)
        }
        var merged: [ParsedPickup] = []
        var aiItems: [ParsedPickup] = []
        for line in lines {
            let ruled = PickupCodeParser.parseAll(line, rules: rules)
            if !ruled.isEmpty {
                merged += ruled
            } else {
                let ai = await aiFallback(for: line, rules: rules, allowCloud: allowCloud, channel: channel)
                aiItems += ai
                merged += ai
            }
        }
        let perLine = PickupCodeParser.applyRules(rules, to: merged)
        // 逐行结果不少于整块时用逐行（驿站/平台不串行）；
        // 逐行拆散上下文导致更少时，整块结果补上 AI 认出的条目。
        if perLine.count >= whole.count - 1 { return perLine }
        return PickupCodeParser.applyRules(rules, to: whole + aiItems)
    }

    /// 单段 AI 兜底：打码凭据后判断与调用，结果标记 aiParsed 并记录触发。
    private static func aiFallback(for text: String, rules: CustomRules,
                                   allowCloud: Bool, channel: String) async -> [ParsedPickup] {
        let redacted = redactingCredentials(text)
        guard looksLikePickupText(redacted, rules: rules),
              onDeviceAvailable || (allowCloud && cloudEnabled) else { return [] }
        let (ai, source) = await aiParse(redacted, allowCloud: allowCloud)
        var verified = verifiedItems(ai, in: redacted, rules: rules)
        for index in verified.indices {
            verified[index].aiParsed = true
            verified[index].rawText = PickupCodeParser.containsCredential(text) ? "" : text
            if verified[index].freeUntil == nil, text.contains("免费") {
                verified[index].freeUntil = LockerDeadline.detect(text)
            }
        }
        recordTrigger(channel: channel, source: source,
                      success: !verified.isEmpty, count: verified.count)
        return verified
    }

    /// 把验证码/动态密码等凭据数字打码，AI 只看到上下文看不到凭据。
    static func redactingCredentials(_ text: String) -> String {
        text.replacingOccurrences(
            of: #"(?:验证码|动态密码|动态口令|动态码|安全码|一次性密码|登录码|支付密码|校验码)[为是：:\s]*[0-9０-９]{4,8}"#,
            with: "凭据已隐藏", options: .regularExpression)
    }

    /// 多条短信一起交给模型时，只保留能定位到唯一一条原文的结果。
    static func verifiedItems(_ items: [ParsedPickup], in text: String, rules: CustomRules) -> [ParsedPickup] {
        guard !items.isEmpty else { return [] }
        let source = String(text.prefix(4000))
        let messages = PickupCodeParser.separateMessages(source) ?? [source]
        let verified = items.compactMap { item -> ParsedPickup? in
            let matches = messages.filter { validate(item, in: $0) }
            guard matches.count == 1 else { return nil }
            var result = item
            result.rawText = matches[0]
            return result
        }
        return PickupCodeParser.applyRules(rules, to: verified)
    }

    /// 只对像取件短信的文本调 AI，避免验证码/营销短信白白调用与误报。
    static func looksLikePickupText(_ text: String, rules: CustomRules = CustomRules()) -> Bool {
        let context = ["取件", "提货", "自提", "驿站", "快递柜", "丰巢", "包裹", "快递", "出库", "货架", "代收", "开柜", "码是"]
        // AI 接收整批文本。任一短信含屏蔽词或凭据，都不能把整批交给模型。
        let compact = text.folding(options: .widthInsensitive, locale: nil).filter { !$0.isWhitespace }
        guard !rules.blocks(text), !rules.blocks(compact),
              !PickupCodeParser.containsCredential(compact) else { return false }
        return context.contains(where: { compact.contains($0) })
    }

    /// 与本地解析共用号码、日期和长度限制，避免从电话或运单中截取一段数字。
    static func validate(_ item: ParsedPickup, in text: String) -> Bool {
        let code = item.code
        guard code.count >= 4, PickupCodeParser.isValidCode(code),
              code.range(of: #"^[A-Za-z0-9]+(?:-[A-Za-z0-9]+)*\z"#, options: .regularExpression) != nil else {
            return false
        }
        let compact = text.folding(options: .widthInsensitive, locale: nil).filter { !$0.isWhitespace }
        guard !PickupCodeParser.containsCredential(compact) else { return false }
        let token = #"(?<![A-Za-z0-9-])"# + code + #"(?![A-Za-z0-9-])"#
        var start = compact.startIndex
        while let match = compact.range(of: token, options: [.regularExpression, .caseInsensitive],
                                         range: start..<compact.endIndex) {
            let before = compact[..<match.lowerBound].suffix(12)
            let after = compact[match.upperBound...]
            if before.range(of: #"(?:尾号|电话|手机号码?|订单号|运单号|快递单号|单号)[为是:]?$"#,
                            options: .regularExpression) == nil && !after.hasPrefix("年") {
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

    private static func aiParse(_ text: String, allowCloud: Bool) async -> (items: [ParsedPickup], source: String) {
        let capped = String(text.prefix(4000))
        if onDeviceAvailable, let items = await onDeviceParse(capped) {
            return (items, "本机")
        }
        if allowCloud, cloudEnabled, let items = await cloudParse(capped) {
            return (items, "云端")
        }
        return ([], onDeviceAvailable ? "本机" : "云端")
    }

    private static func map(_ result: AIResult, rawText: String) -> [ParsedPickup] {
        result.items.map { item in
            ParsedPickup(
                code: item.code.trimmingCharacters(in: .whitespaces),
                station: String((item.station ?? "").prefix(64)),
                carrier: String((item.carrier ?? "").prefix(32)),
                platform: ["淘宝", "菜鸟"].contains(item.platform ?? "") ? .taobao
                    : PickupPlatform(rawValue: item.platform ?? "") ?? .sms,
                note: String((item.note ?? "").prefix(128)),
                rawText: rawText)
        }
    }

    private static func decode(_ json: String, rawText: String) -> [ParsedPickup]? {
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

    private static func cloudParse(_ text: String) async -> [ParsedPickup]? {
        guard let key = cloudAPIKey, !key.isEmpty,
              let url = URL(string: cloudBaseURL.trimmingCharacters(in: .whitespaces) + "/chat/completions"),
              url.scheme == "https" else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        let body: [String: Any] = [
            "model": cloudModel,
            "temperature": 0,
            "messages": [
                ["role": "system", "content": instructions],
                ["role": "user", "content": text],
            ],
        ]
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        guard let (data, response) = try? await URLSession.shared.data(for: request),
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
