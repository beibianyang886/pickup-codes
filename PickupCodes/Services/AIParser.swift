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

    // MARK: - 入口

    /// 规则优先；规则为空且文本像取件短信时 AI 兜底。
    static func parseWithFallback(_ text: String, allowCloud: Bool = true) async -> [ParsedPickup] {
        let ruled = CustomRules.apply(PickupCodeParser.parseAll(text), to: text)
        if !ruled.isEmpty { return ruled }
        guard looksLikePickupText(text), anyAvailable else { return ruled }
        let ai = await aiParse(text, allowCloud: allowCloud)
        return CustomRules.apply(ai.filter { validate($0, in: text) }, to: text)
    }

    /// 只对像取件短信的文本调 AI，避免验证码/营销短信白白调用与误报。
    static func looksLikePickupText(_ text: String) -> Bool {
        let context = ["取件", "提货", "自提", "驿站", "快递柜", "丰巢", "包裹", "出库", "货架", "代收", "开柜"]
        guard context.contains(where: { text.contains($0) }) else { return false }
        // 纯验证码短信不走 AI
        if ["验证码", "动态密码", "登录码", "支付密码", "校验码"].contains(where: text.contains) { return false }
        return true
    }

    /// 防误报校验：码格式合理、不是验证码语境、长度受限。
    static func validate(_ item: ParsedPickup, in text: String) -> Bool {
        let code = item.code.trimmingCharacters(in: .whitespaces)
        guard (4...24).contains(code.count) else { return false }
        guard code.range(of: #"^[A-Za-z0-9][A-Za-z0-9\-]*$"#, options: .regularExpression) != nil else { return false }
        guard code.contains(where: { $0.isNumber }) else { return false }
        // 码必须真实出现在原文中（允许 OCR 空格差异：去掉空格后比对）
        let squashed = text.filter { !$0.isWhitespace }
        guard squashed.localizedCaseInsensitiveContains(code) else { return false }
        return true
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

    private static func aiParse(_ text: String, allowCloud: Bool) async -> [ParsedPickup] {
        let capped = String(text.prefix(4000))
        if onDeviceAvailable, let items = await onDeviceParse(capped) {
            return items
        }
        if allowCloud, cloudEnabled, let items = await cloudParse(capped) {
            return items
        }
        return []
    }

    private static func map(_ result: AIResult, rawText: String) -> [ParsedPickup] {
        result.items.map { item in
            ParsedPickup(
                code: item.code.trimmingCharacters(in: .whitespaces),
                station: String((item.station ?? "").prefix(64)),
                carrier: String((item.carrier ?? "").prefix(32)),
                platform: PickupPlatform(rawValue: item.platform ?? "") ?? .sms,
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
