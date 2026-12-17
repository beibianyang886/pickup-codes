import Foundation
import SwiftData
import SwiftUI

/// 取件码来源平台
enum PickupPlatform: String, Codable, CaseIterable, Identifiable {
    case pinduoduo = "拼多多"
    case taobao = "淘宝/菜鸟"
    case jd = "京东"
    case douyin = "抖音"
    case sms = "短信"
    case other = "其他"

    var id: String { rawValue }

    /// 平台点缀色：只用于小标签 / 小图标，饱和度已降低，
    /// 不再作为整张卡片的玻璃 tint。
    var tintColor: Color {
        switch self {
        case .pinduoduo: return Color(red: 0.72, green: 0.30, blue: 0.30)
        case .taobao: return Color(red: 0.76, green: 0.45, blue: 0.24)
        case .jd: return Color(red: 0.70, green: 0.32, blue: 0.32)
        case .douyin: return Color(red: 0.42, green: 0.42, blue: 0.50)
        case .sms: return Color(red: 0.35, green: 0.55, blue: 0.43)
        case .other: return Color(red: 0.42, green: 0.50, blue: 0.62)
        }
    }

    /// 平台真实 App 图标的 asset 名（与平台页平铺图标共用）。
    /// 短信 / 其他没有对应平台图标，返回 nil 走中性 SF Symbol。
    var iconAssetName: String? {
        switch self {
        case .pinduoduo: return "platform-pinduoduo"
        case .taobao: return "platform-taobao"
        case .jd: return "platform-jd"
        case .douyin: return "platform-douyin"
        case .sms, .other: return nil
        }
    }

    var iconName: String {
        switch self {
        case .pinduoduo: return "bag.fill"
        case .taobao: return "shippingbox.fill"
        case .jd: return "cart.fill"
        case .douyin: return "music.note"
        case .sms: return "message.fill"
        case .other: return "qrcode"
        }
    }
}

/// 一条取件码记录
@Model
final class PickupCode {
    /// 稳定标识：超时提醒通知 ID、备份去重、小组件快照共用。
    /// 带默认值，旧数据轻量迁移自动补齐。
    var uuid: UUID = UUID()
    /// 取件码本身，如 "8-2-3456"、"123456"
    var code: String
    /// 驿站 / 网点 / 快递柜名称
    var station: String
    /// 快递公司，如 "中通"、"顺丰"
    var carrier: String
    /// 平台来源（存 rawValue）
    var platformRaw: String
    /// 添加时间
    var createdAt: Date
    /// 是否已取件
    var isPickedUp: Bool
    /// 已取件时间
    var pickedUpAt: Date?
    /// 备注（如商品名、尾号）
    var note: String
    /// 原始短信全文（解析添加时保留，方便核对）
    var rawText: String

    var platform: PickupPlatform {
        get { PickupPlatform(rawValue: platformRaw) ?? .other }
        set { platformRaw = newValue.rawValue }
    }

    init(code: String,
         station: String = "",
         carrier: String = "",
         platform: PickupPlatform = .other,
         note: String = "",
         rawText: String = "") {
        self.uuid = UUID()
        self.code = code
        self.station = station
        self.carrier = carrier
        self.platformRaw = platform.rawValue
        self.createdAt = Date()
        self.isPickedUp = false
        self.pickedUpAt = nil
        self.note = note
        self.rawText = rawText
    }
}
