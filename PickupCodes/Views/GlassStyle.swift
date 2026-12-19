import SwiftUI
import UIKit

/// iOS 26 液态玻璃（Liquid Glass）适配层
///
/// - iOS 26+：使用系统 `.glassEffect()` / `.buttonStyle(.glass)` 真玻璃材质，
///   标准 Tab 栏、工具栏、Sheet 由系统自动采用液态玻璃。
/// - iOS 17–25：回退到 `.ultraThinMaterial` 毛玻璃卡片与 bordered 按钮，
///   视觉接近但不是真液态玻璃；触感走系统 sensoryFeedback，
///   图标切换走 symbolEffect replace。
/// - iOS 16：性能优先（iPhone 14 Pro Max / iOS 16 用户反馈滑动掉帧）：
///   卡片/背景/圆钮全部实色填充，不用毛玻璃材质、不叠阴影/渐变/模糊光晕，
///   动画改短 easeOut、开屏与入场简化；触感回退 UIKit feedback
///   generator，图标切换回退淡入淡出。17+ 与 26 效果不变。
/// 所有 iOS 26 API 都只出现在 `#available(iOS 26, *)` 分支内，
/// 部署目标 iOS 16.0，编译需 iOS 26 SDK（Xcode 26+）。
/// 全 App 统一的中性配色：浅灰蓝 / 深灰为主，低饱和蓝灰只做小面积强调。
/// 平台品牌色不再铺满卡片，避免与背景互相抢色。
enum AppPalette {
    /// 主操作与选中态：默认低饱和蓝灰，用户可在「软件主题」页
    /// 自定义（ThemeStore 持久化，深色模式自动提亮保证对比度）。
    /// 计算属性实时读取，根视图观察 ThemeStore 触发全 App 刷新。
    static var accent: Color { ThemeStore.shared.accentColor }

    /// App 背景顶部同色：固定栏实底用，与背景无缝融合
    static var backgroundTop: Color {
        if ThemeStore.shared.isChristmas {
            return Color(red: 0.051, green: 0.086, blue: 0.173)
        }
        return Color(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(red: 0.055, green: 0.060, blue: 0.075, alpha: 1)
                : UIColor(red: 0.975, green: 0.980, blue: 0.990, alpha: 1)
        })
    }

    /// iOS 16 卡片实色底（替代 thinMaterial 毛玻璃，避免列表每行
    /// 实时模糊采样导致滑动掉帧）；与背景拉开一档保证层次。
    static var cardSolid: Color {
        if ThemeStore.shared.isChristmas {
            return Color(uiColor: UIColor { traits in
                traits.userInterfaceStyle == .dark
                    ? UIColor(red: 0.094, green: 0.141, blue: 0.259, alpha: 1)
                    : UIColor(white: 1, alpha: 1)
            })
        }
        return Color(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(red: 0.13, green: 0.14, blue: 0.17, alpha: 1)
                : UIColor(white: 1, alpha: 1)
        })
    }

    /// 中性图标徽底色
    static let badge = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(white: 1, alpha: 0.10)
            : UIColor(red: 0.36, green: 0.43, blue: 0.55, alpha: 0.10)
    })
}

/// 是否 iOS 16（性能降级档）：实色替代毛玻璃、去阴影/渐变/模糊。
var isLegacyIOS16: Bool {
    if #available(iOS 17, *) { return false }
    return true
}

extension View {

    /// 玻璃卡片背景。tint 为平台色等强调色（内部降透明度保证文字可读），
    /// interactive 仅用于可点击卡片（带按压高光反馈）。
    @ViewBuilder
    func glassCard(cornerRadius: CGFloat = 20,
                   tint: Color? = nil,
                   interactive: Bool = false) -> some View {
        if #available(iOS 26, *) {
            if let tint {
                if interactive {
                    self.glassEffect(.regular.tint(tint.opacity(0.10)).interactive(),
                                     in: .rect(cornerRadius: cornerRadius))
                } else {
                    self.glassEffect(.regular.tint(tint.opacity(0.10)),
                                     in: .rect(cornerRadius: cornerRadius))
                }
            } else if interactive {
                self.glassEffect(.regular.interactive(),
                                 in: .rect(cornerRadius: cornerRadius))
            } else {
                self.glassEffect(.regular, in: .rect(cornerRadius: cornerRadius))
            }
        } else if #available(iOS 17, *) {
            self
                .background {
                    RoundedRectangle(cornerRadius: cornerRadius)
                        .fill(.ultraThinMaterial)
                        .overlay {
                            if let tint {
                                RoundedRectangle(cornerRadius: cornerRadius)
                                    .fill(tint.opacity(0.06))
                            }
                        }
                }
                .overlay {
                    RoundedRectangle(cornerRadius: cornerRadius)
                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
                }
        } else {
            // iOS 16 性能档：实色卡片 + 描边，无毛玻璃实时模糊、
            // 无阴影（列表每行曾叠两层 thinMaterial + 两层阴影，
            // 是滑动掉帧主因）；tint 只做一层廉价实色叠加。
            self
                .background {
                    RoundedRectangle(cornerRadius: cornerRadius)
                        .fill(AppPalette.cardSolid)
                        .overlay {
                            if let tint {
                                RoundedRectangle(cornerRadius: cornerRadius)
                                    .fill(tint.opacity(0.08))
                            }
                        }
                }
                .overlay {
                    RoundedRectangle(cornerRadius: cornerRadius)
                        .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.8)
                }
        }
    }

    /// 玻璃按钮样式。prominent 用于主操作（标记已取、保存等）。
    @ViewBuilder
    func glassButton(prominent: Bool = false, tint: Color = AppPalette.accent) -> some View {
        if #available(iOS 26, *) {
            if prominent {
                self.buttonStyle(.glassProminent).tint(tint)
            } else {
                self.buttonStyle(.glass).tint(tint)
            }
        } else if prominent {
            self.buttonStyle(.borderedProminent).tint(tint)
        } else {
            self.buttonStyle(.bordered).tint(tint)
        }
    }
}

/// 统一中性背景：全页与顶部固定栏共用同一实色
/// （backgroundTop，深/浅自适应）。
/// 旧版页面是渐变+光晕、固定栏是实底，空状态时固定栏
/// 变矮，实底与下方渐变在交界处形成明显色差断层；
/// 改全页同色实底后交界完全消失，深浅模式都无割裂，
/// 顺带去掉大面积渐变/光晕的滚动渲染负担。
struct AppBackground: View {
    @ObservedObject private var theme = ThemeStore.shared
    var body: some View {
        ZStack {
            AppPalette.backgroundTop
            if theme.isChristmas {
                ChristmasStars()
            }
        }
        .ignoresSafeArea()
    }
}

/// 圣诞主题动态飘雪：TimelineView 驱动雪花下落+横向摇摆，
/// 数量克制（90 片）保帧率；开启「减弱动态效果」时静止。
struct ChristmasStars: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct Flake {
        let xRatio: Double
        let speed: Double
        let radius: Double
        let phase: Double
        let alpha: Double
        let isCrystal: Bool
    }

    private static let flakes: [Flake] = {
        var seed: UInt64 = 0x9E3779B97F4A7C15
        func next() -> Double {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            // 取高 32 位除以 UInt32.max 得到 0~1；
            // 旧版 >>33 只有 31 位，结果被压到 0~0.5，
            // 雪花全挤在左半屏。
            return Double(seed >> 32) / Double(UInt32.max)
        }
        return (0..<90).map { index in
            Flake(xRatio: next(),
                  speed: 8 + next() * 16,
                  radius: 1.2 + next() * 2.6,
                  phase: next() * 6.283,
                  alpha: 0.35 + next() * 0.6,
                  isCrystal: index % 9 == 0)
        }
    }()

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: reduceMotion)) { timeline in
            Canvas { context, size in
                let time = reduceMotion ? 0 : timeline.date.timeIntervalSinceReferenceDate
                for flake in Self.flakes {
                    let travel = (time * flake.speed + flake.phase * 120)
                        .truncatingRemainder(dividingBy: size.height + 40)
                    let y = travel - 20
                    let x = flake.xRatio * size.width
                        + sin(time * 0.35 + flake.phase) * 10
                    let color = Color(red: 0.95, green: 0.90, blue: 0.76).opacity(flake.alpha)
                    if flake.isCrystal {
                        // 六角雪花：三条交叉细线
                        let r = flake.radius * 3.2
                        for angle in [0.0, 1.047, 2.094] {
                            var path = Path()
                            path.move(to: CGPoint(x: x - cos(angle) * r, y: y - sin(angle) * r))
                            path.addLine(to: CGPoint(x: x + cos(angle) * r, y: y + sin(angle) * r))
                            context.stroke(path, with: .color(color), lineWidth: 1.1)
                        }
                    } else {
                        context.fill(
                            Path(ellipseIn: CGRect(x: x - flake.radius, y: y - flake.radius,
                                                   width: flake.radius * 2, height: flake.radius * 2)),
                            with: .color(color))
                    }
                }
            }
        }
        .allowsHitTesting(false)
    }
}

/// 圆形玻璃按钮：右上角单个「…」菜单按钮。
/// 玻璃直接加在容器 View 上——把 glassEffect 放在 Menu 的
/// ButtonStyle 里时，工具栏里的 Menu 不走 ButtonStyle 渲染
/// label，玻璃会被系统吞掉，只剩裸图标。容器级 glassEffect
/// circle 不依赖按钮样式，必显示；不用 interactive，避免高光
/// 与点击互相干扰，菜单 morph 由系统 Menu 自行完成。
/// 低版本回退毛玻璃圆形。
struct GlassCircleModifier: ViewModifier {
    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 26, *) {
            content
                .glassEffect(.regular, in: .circle)
        } else if #available(iOS 17, *) {
            content
                .background(.ultraThinMaterial, in: Circle())
                .overlay {
                    Circle()
                        .strokeBorder(Color.primary.opacity(0.08),
                                      lineWidth: 0.5)
                }
                .shadow(color: .black.opacity(0.08), radius: 8, y: 2)
        } else {
            // iOS 16：实色圆钮，无毛玻璃、无阴影
            content
                .background(AppPalette.cardSolid, in: Circle())
                .overlay {
                    Circle()
                        .strokeBorder(Color.primary.opacity(0.10),
                                      lineWidth: 0.8)
                }
        }
    }
}

extension View {
    func glassCircle() -> some View {
        modifier(GlassCircleModifier())
    }
}

/// 按压形变按钮样式：按下轻微缩小 + 弹性回弹，
/// 与 iOS 26 glassEffect(.interactive()) 的高光跟随叠加使用。
struct PressableScaleButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1.0)
            // 不用 brightness 离屏滤镜（按压瞬间掉帧）
            .animation(isLegacyIOS16
                           ? .easeOut(duration: 0.15)
                           : .spring(response: 0.28, dampingFraction: 0.62),
                       value: configuration.isPressed)
    }
}

extension Animation {
    /// 全 App 统一的精致弹性动画；iOS 16 改短 easeOut，
    /// 减少列表增删/筛选时的动画帧负担。
    static var pickupSpring: Animation {
        isLegacyIOS16 ? .easeOut(duration: 0.2)
                      : .spring(response: 0.42, dampingFraction: 0.78)
    }
}

/// 滚动顶部渐变：取消顶部分割线，内容滚到导航栏下时渐变透明。
/// - iOS 26：系统 scrollEdgeEffectStyle(.soft) 玻璃渐变边缘。
/// - iOS 17–25：隐藏导航栏背景/分割线 + 自定义顶部渐变遮罩
///   （深/浅色自适应，从半透明到全透明，不拦截触摸）。
/// - iOS 16：只隐藏导航栏背景/分割线，不叠渐变遮罩（性能）。
struct ScrollEdgeFadeModifier: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 26, *) {
            content
                .scrollEdgeEffectStyle(.soft, for: .top)
        } else if isLegacyIOS16 {
            content
                .toolbarBackground(.hidden, for: .navigationBar)
        } else {
            content
                .toolbarBackground(.hidden, for: .navigationBar)
                .overlay(alignment: .top) {
                    LinearGradient(
                        colors: [
                            (colorScheme == .dark ? Color.black : Color.white)
                                .opacity(0.55),
                            (colorScheme == .dark ? Color.black : Color.white)
                                .opacity(0)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: 96)
                    .allowsHitTesting(false)
                    .ignoresSafeArea(edges: .top)
                }
        }
    }
}

extension View {
    func scrollEdgeFade() -> some View {
        modifier(ScrollEdgeFadeModifier())
    }
}


// MARK: - iOS 16 / 17 版本适配（触感、图标切换、onChange）

/// 触感类型（与 iOS 17 sensoryFeedback 对应）。
enum PickupHaptic {
    case success
    case selection
    case impactLight
    case impactMedium
}

/// iOS 17+ 用系统 sensoryFeedback；iOS 16 回退 UIKit generator。
struct SensoryFeedbackCompatModifier: ViewModifier {
    let haptic: PickupHaptic
    let trigger: Int

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 17, *) {
            switch haptic {
            case .success:
                content.sensoryFeedback(.success, trigger: trigger)
            case .selection:
                content.sensoryFeedback(.selection, trigger: trigger)
            case .impactLight:
                content.sensoryFeedback(.impact(weight: .light),
                                        trigger: trigger)
            case .impactMedium:
                content.sensoryFeedback(.impact(weight: .medium),
                                        trigger: trigger)
            }
        } else {
            content.onChange(of: trigger) { _ in
                switch haptic {
                case .success:
                    UINotificationFeedbackGenerator()
                        .notificationOccurred(.success)
                case .selection:
                    UISelectionFeedbackGenerator().selectionChanged()
                case .impactLight:
                    UIImpactFeedbackGenerator(style: .light)
                        .impactOccurred()
                case .impactMedium:
                    UIImpactFeedbackGenerator(style: .medium)
                        .impactOccurred()
                }
            }
        }
    }
}

/// 图标切换过渡：iOS 17+ symbolEffect replace；iOS 16 淡入淡出。
struct SymbolReplaceTransitionModifier: ViewModifier {
    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 17, *) {
            content.contentTransition(.symbolEffect(.replace))
        } else {
            content.contentTransition(.opacity)
        }
    }
}

extension View {
    func sensoryFeedbackCompat(_ haptic: PickupHaptic,
                               trigger: Int) -> some View {
        modifier(SensoryFeedbackCompatModifier(haptic: haptic,
                                               trigger: trigger))
    }

    func symbolReplaceTransition() -> some View {
        modifier(SymbolReplaceTransitionModifier())
    }

    /// 双参 onChange 是 iOS 17+；iOS 16 用单参版（新值）。
    @ViewBuilder
    func onChangeCompat<Value: Equatable>(
        of value: Value,
        perform action: @escaping (Value) -> Void
    ) -> some View {
        if #available(iOS 17, *) {
            self.onChange(of: value) { _, newValue in action(newValue) }
        } else {
            self.onChange(of: value, perform: action)
        }
    }
}
