import QuartzCore
import SwiftUI
import UIKit

/// CADisplayLink 回调靶子：空转即可，作用是把
/// preferredFrameRateRange 的 120Hz 目标交给系统调度。
final class FrameRateTicker: NSObject {
    static let shared = FrameRateTicker()
    @objc func tick() {}
}

/// 主题强调色：默认中性蓝灰，用户可在「软件主题」页用系统取色器自定义。
/// 自定义色以 hex 存 UserDefaults；AppPalette.accent 实时读取，
/// 根视图 ContentView 观察本对象，改色后全 App 即时跟随。
final class ThemeStore: ObservableObject {
    static let shared = ThemeStore()
    private static let hexKey = "themeAccentHex"
    private static let styleKey = "themeStyle"
    private static let highRefreshKey = "highRefreshRate120Hz"

    /// 设备是否支持 ProMotion 高刷（>60Hz 才显示开关）
    static var supportsHighRefresh: Bool {
        UIScreen.main.maximumFramesPerSecond > 60
    }

    /// 120Hz 高刷新率开关，默认开，UserDefaults 持久化
    @Published private(set) var highRefreshEnabled = true
    private var displayLink: CADisplayLink?

    func setHighRefresh(_ enabled: Bool) {
        highRefreshEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: Self.highRefreshKey)
        applyFrameRate()
    }

    /// 用常驻 CADisplayLink 的 preferredFrameRateRange
    /// 把刷新率目标抬到 120Hz；关掉则停掉恢复系统默认。
    /// 实际帧率仍由系统按内容与功耗调度。
    private func applyFrameRate() {
        displayLink?.invalidate()
        displayLink = nil
        guard highRefreshEnabled, Self.supportsHighRefresh else { return }
        let link = CADisplayLink(target: FrameRateTicker.shared,
                                 selector: #selector(FrameRateTicker.tick))
        link.preferredFrameRateRange = CAFrameRateRange(
            minimum: 80, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    /// 主题风格：默认 / 圣诞夜空蓝金，用户手动切换，不按日期自动变化。
    enum Style: String { case standard, christmas }
    @Published private(set) var style: Style = .standard
    var isChristmas: Bool { style == .christmas }

    func setStyle(_ newStyle: Style) {
        style = newStyle
        UserDefaults.standard.set(newStyle.rawValue, forKey: Self.styleKey)
    }

    /// 自定义强调色（nil = 默认蓝灰）
    @Published private(set) var customRGB: (red: CGFloat, green: CGFloat, blue: CGFloat)?

    var isCustom: Bool { customRGB != nil }

    /// 默认强调色（浅色档），取色器初始值与色块展示用
    static let defaultRGB: (red: CGFloat, green: CGFloat, blue: CGFloat) =
        (0.25, 0.36, 0.52)

    private init() {
        style = Style(rawValue: UserDefaults.standard.string(forKey: Self.styleKey) ?? "") ?? .standard
        if let hex = UserDefaults.standard.string(forKey: Self.hexKey),
           let rgb = Self.rgb(fromHex: hex) {
            customRGB = rgb
        }
        if UserDefaults.standard.object(forKey: Self.highRefreshKey) != nil {
            highRefreshEnabled = UserDefaults.standard.bool(forKey: Self.highRefreshKey)
        }
        applyFrameRate()
    }

    func set(_ color: Color) {
        if style != .standard { setStyle(.standard) }
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a) else { return }
        customRGB = (r, g, b)
        UserDefaults.standard.set(Self.hex(red: r, green: g, blue: b),
                                  forKey: Self.hexKey)
    }

    func resetToDefault() {
        customRGB = nil
        UserDefaults.standard.removeObject(forKey: Self.hexKey)
    }

    /// 当前强调色（动态色：深色模式自动提亮保证可读）
    var accentColor: Color {
        if isChristmas {
            // 圣诞夜空蓝金：金色强调，深浅模式都保证可读。
            return Color(uiColor: UIColor { traits in
                traits.userInterfaceStyle == .dark
                    ? UIColor(red: 0.85, green: 0.70, blue: 0.42, alpha: 1)
                    : UIColor(red: 0.62, green: 0.47, blue: 0.20, alpha: 1)
            })
        }
        guard let rgb = customRGB else {
            return Color(uiColor: UIColor { traits in
                traits.userInterfaceStyle == .dark
                    ? UIColor(red: 0.62, green: 0.72, blue: 0.86, alpha: 1)
                    : UIColor(red: Self.defaultRGB.red,
                              green: Self.defaultRGB.green,
                              blue: Self.defaultRGB.blue, alpha: 1)
            })
        }
        return Color(uiColor: UIColor { traits in
            let base = UIColor(red: rgb.red, green: rgb.green,
                               blue: rgb.blue, alpha: 1)
            var h: CGFloat = 0, s: CGFloat = 0, v: CGFloat = 0, a: CGFloat = 0
            guard base.getHue(&h, saturation: &s, brightness: &v, alpha: &a)
            else { return base }
            if traits.userInterfaceStyle == .dark {
                // 深色模式：过暗提亮到下限；过亮压饱和，白字按钮仍可读。
                return UIColor(hue: h,
                               saturation: min(s, 0.85),
                               brightness: min(max(v, 0.78), 0.92),
                               alpha: 1)
            }
            // 浅色模式：过浅压暗到上限，避免白底上选到不可读。
            return UIColor(hue: h,
                           saturation: max(s, 0.35),
                           brightness: min(v, 0.72),
                           alpha: 1)
        })
    }

    /// 取色器绑定值（当前生效的基准色）
    var pickerColor: Color {
        let rgb = customRGB ?? Self.defaultRGB
        return Color(red: rgb.red, green: rgb.green, blue: rgb.blue)
    }

    private static func hex(red: CGFloat, green: CGFloat, blue: CGFloat) -> String {
        String(format: "%02X%02X%02X",
               Int((min(max(red, 0), 1) * 255).rounded()),
               Int((min(max(green, 0), 1) * 255).rounded()),
               Int((min(max(blue, 0), 1) * 255).rounded()))
    }

    private static func rgb(fromHex hex: String)
        -> (red: CGFloat, green: CGFloat, blue: CGFloat)? {
        var value: UInt64 = 0
        guard hex.count == 6, hex.allSatisfy(\.isHexDigit),
              Scanner(string: hex).scanHexInt64(&value) else { return nil }
        return (CGFloat((value >> 16) & 0xFF) / 255,
                CGFloat((value >> 8) & 0xFF) / 255,
                CGFloat(value & 0xFF) / 255)
    }
}

/// 软件主题页：强调色卡（模板样式：圆角色块 + 名称/副标题 +
/// 右侧彩虹环色盘按钮，点开系统取色器网格/光谱/滑块）。
struct ThemeView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var theme = ThemeStore.shared

    var body: some View {
        ZStack {
            AppBackground()
            ScrollView {
                VStack(spacing: 20) {
                    styleCard
                    if ThemeStore.supportsHighRefresh {
                        refreshCard
                    }
                    accentCard
                    previewCard
                    if theme.isCustom {
                        Button("恢复默认") {
                            withAnimation(reduceMotion ? nil : .pickupSpring) {
                                theme.resetToDefault()
                            }
                        }
                        .glassButton()
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
            }
            .scrollEdgeFade()
        }
        .navigationTitle("软件主题")
        .navigationBarTitleDisplayMode(.inline)
    }

    /// 主题风格选择：默认 / 圣诞夜空蓝金，手动切换即时生效。
    private var styleCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("主题风格")
                .font(.title3.weight(.bold))
            Picker("主题风格", selection: Binding(
                get: { theme.style },
                set: { theme.setStyle($0) })) {
                Text("默认").tag(ThemeStore.Style.standard)
                Text("圣诞夜空蓝金").tag(ThemeStore.Style.christmas)
            }
            .pickerStyle(.segmented)
            Text(theme.isChristmas
                 ? "深蓝夜空、金色星点与圣诞树，强调色切换为金色；小组件与灵动岛保持原样。"
                 : "切换到圣诞主题后，背景、卡片与强调色随之变化，可随时切回。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(20)
        .glassCard(cornerRadius: 28)
    }

    /// 120Hz 高刷新率开关：仅 ProMotion 设备显示，默认开
    private var refreshCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle("120Hz 高刷新率", isOn: Binding(
                get: { theme.highRefreshEnabled },
                set: { theme.setHighRefresh($0) }))
                .font(.title3.weight(.bold))
            Text("支持 ProMotion 的设备可开启 120Hz，滚动与动画更跟手；实际帧率由系统按内容与功耗调度，关掉恢复默认。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(20)
        .glassCard(cornerRadius: 28)
    }

    private var accentCard: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("强调色")
                .font(.title3.weight(.bold))

            HStack(spacing: 16) {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(AppPalette.accent)
                    .frame(width: 64, height: 64)

                VStack(alignment: .leading, spacing: 4) {
                    Text(theme.isCustom ? "自定义" : "默认")
                        .font(.body.weight(.semibold))
                    Text("点击右侧色盘修改")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                // 系统取色器（iOS 16 可用）：色井显示当前色，
                // 外圈叠彩虹环，与模板一致；点色井弹取色面板
                ZStack {
                    ColorPicker("",
                                selection: Binding(
                                    get: { theme.pickerColor },
                                    set: { theme.set($0) }),
                                supportsOpacity: false)
                        .labelsHidden()
                    Circle()
                        .strokeBorder(
                            AngularGradient(
                                colors: [.red, .orange, .yellow, .green,
                                         .cyan, .blue, .purple, .red],
                                center: .center),
                            lineWidth: 4)
                        .frame(width: 46, height: 46)
                        .allowsHitTesting(false)
                }
                .frame(width: 48, height: 48)
                .accessibilityLabel("选择强调色")
            }
        }
        .padding(20)
        .glassCard(cornerRadius: 28)
        .animation(reduceMotion ? nil : .pickupSpring, value: theme.isCustom)
    }

    /// 效果预览：按钮 / 选中 chip / 图标随强调色即时变化
    private var previewCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("预览")
                .font(.headline)
            HStack(spacing: 12) {
                Label("标记已取", systemImage: "checkmark.circle.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 9)
                    .background(AppPalette.accent, in: Capsule())
                Text("待取")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(AppPalette.accent, in: Capsule())
                Image(systemName: "shippingbox.fill")
                    .font(.system(size: 22))
                    .foregroundStyle(AppPalette.accent)
                Spacer()
            }
            Text("按钮、选中标签、图标与链接都会跟随强调色；过浅或过暗的颜色会自动调整到可读范围。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(20)
        .glassCard(cornerRadius: 28)
    }
}
