import Foundation

/// 自定义识别规则：关键词 -> 驿站/平台映射 + 屏蔽词。
/// 解决各小区/校园奇葩短信格式：短信含关键词时，解析结果自动归到指定驿站。
/// 规则可导出为文本口令分享给家人，粘贴即可导入。
enum CustomRules {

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
let decoded = try? JSONDecoder().decode([Rule].self, from: data) else { return []}
return decoded
}
set {
UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: rulesKey)
}
}

static var blocklist: [String] {
get { UserDefaults.standard.stringArray(forKey: blocklistKey) ?? [] }
set { UserDefaults.standard.set(newValue, forKey: blocklistKey)}
}

/// 应用规则：屏蔽词命中的结果丢弃；关键词命中的结果归到指定驿站/平台。
static func apply(_ items: [ParsedPickup], to text: String) -> [ParsedPickup] {
let blocked = blocklist.filter {!$0.isEmpty}
var result = items.filter { item in
!blocked.contains { item.rawText.contains($0) || text.contains($0) && item.code == $0}
}
for rule in rules where !rule.keyword.isEmpty && text.contains(rule.keyword) {
result = result.map { item in
var item = item
if !rule.station.isEmpty { item.station = rule.station}
if let platform = PickupPlatform(rawValue: rule.platform) { item.platform = platform}
return item
}
}
return result
}

// MARK: - 口令分享

static let sharePrefix = ""

static func exportCode() -> String {
struct Payload: Codable { var rules: [Rule]; var blocklist: [String]}
let payload = Payload(rules: rules, blocklist: blocklist)
guard let data = try? JSONEncoder().encode(payload) else { return ""}
return sharePrefix + data.base64EncodedString()
}

/// 导入口令，合并去重。返回导入的规则数，nil 表示口令无效。
@discardableResult
static func importCode(_ code: String) -> Int? {
let trimmed = code.trimmingCharacters(in:.whitespacesAndNewlines)
guard trimmed.hasPrefix(sharePrefix) else { return nil}
let body = String(trimmed.dropFirst(sharePrefix.count))
struct Payload: Codable { var rules: [Rule]; var blocklist: [String]}
guard let data = Data(base64Encoded: body),
let payload = try? JSONDecoder().decode(Payload.self, from: data) else { return nil}
var merged = rules
var added = 0
for rule in payload.rules where !merged.contains(where: { $0.keyword == rule.keyword && $0.station == rule.station}) {
merged.append(Rule(keyword: String(rule.keyword.prefix(64)),
station: String(rule.station.prefix(64)),
platform: rule.platform))
added += 1
}
rules = merged
blocklist = Array(Set(blocklist + payload.blocklist.map { String($0.prefix(64))}))
return added
}
}
