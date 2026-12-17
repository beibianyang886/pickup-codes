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

    /// 平台品牌色，用于液态玻璃 tint
    var tintColor: Color {
        switch self {
        case .pinduoduo: return .red
        case .taobao: return .orange
        case .jd: return .red
        case .douyin: return .purple
        case .sms: return .green
        case .other: return .blue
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
