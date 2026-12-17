/// 取件码来源平台
enum PickupPlatform: String, Codable, CaseIterable, Identifiable {
    case pinduoduo = "拼多多"
    case taobao = "淘宝/菜鸟"
    case jd = "京东"
    case douyin = "抖音"
    case sms = "短信"
    case other = "其他"

    var id: String { rawValue }
}
