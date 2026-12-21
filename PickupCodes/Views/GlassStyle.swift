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
        TimelineView(.animation(minimumInterval: isLegacyIOS16 ? 1.0 / 15.0 : 1.0 / 30.0, paused: reduceMotion)) { timeline in
            Canvas { context, size in
                let time = reduceMotion ? 0 : timeline.date.timeIntervalSinceReferenceDate
                // iOS 16 性能档减片，避免全屏 Canvas 与列表滚动抢帧。
                for flake in Self.flakes.prefix(isLegacyIOS16 ? 36 : 90) {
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
        .accessibilityHidden(true)
    }
}

/// 圣诞主题 Tab 栏积雪：栏顶一层起伏雪堆，右侧坐一个
/// 戴圣诞帽、围红围巾的小雪人。纯装饰不拦截触摸，
/// 定位由 ContentView 的 overlay 负责（雪堆底边压住栏顶）。
struct ChristmasTabSnow: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// 积雪生长起点：静态保存，同一次启动只长一次；
    /// 键盘隐藏/切 Tab 导致视图重建时不重置，回前台保持厚度。
    private static var growthStart: Date?
    @State private var growthFinished = false

    /// 生长进度 0~1：约 25 秒 easeOut 渐厚；
    /// Reduce Motion 时直接长满。
    private func growth(at date: Date) -> Double {
        if reduceMotion || growthFinished { return 1 }
        guard let start = Self.growthStart else { return 0 }
        let t = min(max(date.timeIntervalSince(start) / 25, 0), 1)
        return 1 - pow(1 - t, 3)
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 12.0,
                                paused: reduceMotion || growthFinished)) { timeline in
            snowCanvas(progress: growth(at: timeline.date))
        }
        .frame(height: 76)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear {
            if Self.growthStart == nil { Self.growthStart = Date() }
            if reduceMotion { growthFinished = true }
        }
        .task {
            // 长满后停掉 TimelineView，不再周期重绘
            guard !reduceMotion, !growthFinished,
                  let start = Self.growthStart else { return }
            let remaining = 25 - Date().timeIntervalSince(start)
            if remaining > 0 {
                try? await Task.sleep(nanoseconds: UInt64(remaining * 1_000_000_000))
            }
            growthFinished = true
        }
    }

    private func snowCanvas(progress: Double) -> some View {
        Canvas { context, size in
            let base = size.height
            let snow = Color(red: 0.96, green: 0.97, blue: 1.0)
            let shade = Color(red: 0.78, green: 0.84, blue: 0.96)

            // 雪堆：大小不一的椭圆沿栏顶叠出起伏，底部填平
            // 薄薄一层积雪：整条雪带是一条连续曲线，两端用
            // 平滑包络自然收尖成弧，顺着栏顶圆角落下，
            // 不再是直切的钝边；中段带轻微起伏。
            func snowPath(yOffset: Double) -> Path {
                func smoothstep(_ edge: Double, _ x: Double) -> Double {
                    let t = min(max(x / edge, 0), 1)
                    return t * t * (3 - 2 * t)
                }
                var path = Path()
                path.move(to: CGPoint(x: 0, y: base + yOffset))
                let step = 4.0
                var x = 0.0
                while x <= size.width {
                    let envelope = smoothstep(42, x) * smoothstep(42, size.width - x)
                    // 波浪起伏随积雪变厚才显出来，薄时近乎平线；
                    // 不同位置生长速度略有差异，雪堆不是整齐抬升
                    let local = min(max(progress * (1 + 0.18 * sin(x / 61 + 0.9)), 0), 1)
                    let wobble = 1 + progress * (0.26 * sin(x / 47) + 0.15 * sin(x / 23 + 1.7))
                    let height = (0.8 + 8.7 * local) * envelope * wobble
                    path.addLine(to: CGPoint(x: x, y: base - height + yOffset))
                    x += step
                }
                path.addLine(to: CGPoint(x: size.width, y: base + yOffset))
                path.closeSubpath()
                return path
            }
            // 下缘一抹淡蓝影，和深色栏体分开
            context.fill(snowPath(yOffset: 1.6), with: .color(shade.opacity(0.5)))
            context.fill(snowPath(yOffset: 0), with: .color(snow))

            // 小雪人：坐在右侧雪堆上，整体缩到约六成大小；
            // 积雪未长起时雪人略沉、略淡，随雪厚浮现坐稳
            context.opacity = 0.35 + 0.65 * progress
            let cx = size.width - 48
            let sink = (1 - progress) * 5
            let bodyY = base - 15 + sink
            let headY = base - 41 + sink
            context.translateBy(x: cx, y: base)
            context.scaleBy(x: 0.62, y: 0.62)
            context.translateBy(x: -cx, y: -base)
            // 树枝手臂
            var arms = Path()
            arms.move(to: CGPoint(x: cx - 13, y: bodyY - 4))
            arms.addLine(to: CGPoint(x: cx - 27, y: bodyY - 14))
            arms.move(to: CGPoint(x: cx - 21, y: bodyY - 10))
            arms.addLine(to: CGPoint(x: cx - 24, y: bodyY - 17))
            arms.move(to: CGPoint(x: cx + 13, y: bodyY - 4))
            arms.addLine(to: CGPoint(x: cx + 26, y: bodyY - 16))
            arms.move(to: CGPoint(x: cx + 20, y: bodyY - 11))
            arms.addLine(to: CGPoint(x: cx + 27, y: bodyY - 12))
            context.stroke(arms, with: .color(Color(red: 0.45, green: 0.30, blue: 0.18)),
                           style: StrokeStyle(lineWidth: 2.4, lineCap: .round))
            // 身体与头
            context.fill(Path(ellipseIn: CGRect(x: cx - 17, y: bodyY - 17, width: 34, height: 34)),
                         with: .color(snow))
            context.fill(Path(ellipseIn: CGRect(x: cx - 12, y: headY - 12, width: 24, height: 24)),
                         with: .color(snow))
            // 圣诞帽：红色帽身向右垂，白色帽檐与绒球
            var hat = Path()
            hat.move(to: CGPoint(x: cx - 12, y: headY - 8))
            hat.addQuadCurve(to: CGPoint(x: cx + 17, y: headY - 16),
                             control: CGPoint(x: cx + 2, y: headY - 30))
            hat.addQuadCurve(to: CGPoint(x: cx + 11, y: headY - 6),
                             control: CGPoint(x: cx + 15, y: headY - 10))
            hat.closeSubpath()
            context.fill(hat, with: .color(Color(red: 0.78, green: 0.16, blue: 0.18)))
            context.fill(Path(ellipseIn: CGRect(x: cx + 12, y: headY - 21, width: 10, height: 10)),
                         with: .color(snow))
            context.fill(Path(roundedRect: CGRect(x: cx - 13, y: headY - 12, width: 26, height: 7),
                                      cornerRadius: 3.5),
                         with: .color(snow))
            // 眼睛、胡萝卜鼻、腮红
            let ink = Color(red: 0.12, green: 0.13, blue: 0.20)
            for dx in [-4.5, 4.5] {
                context.fill(Path(ellipseIn: CGRect(x: cx + dx - 1.4, y: headY - 3.4,
                                                    width: 2.8, height: 2.8)),
                             with: .color(ink))
            }
            var nose = Path()
            nose.move(to: CGPoint(x: cx - 1, y: headY + 0.5))
            nose.addLine(to: CGPoint(x: cx + 9, y: headY + 2.5))
            nose.addLine(to: CGPoint(x: cx - 1, y: headY + 4))
            nose.closeSubpath()
            context.fill(nose, with: .color(Color(red: 0.92, green: 0.48, blue: 0.14)))
            for dx in [-8.0, 8.0] {
                context.fill(Path(ellipseIn: CGRect(x: cx + dx - 2.6, y: headY + 2,
                                                    width: 5.2, height: 3.6)),
                             with: .color(Color(red: 0.94, green: 0.55, blue: 0.55).opacity(0.65)))
            }
            // 红围巾：颈圈加垂下的尾巴
            let scarf = Color(red: 0.78, green: 0.16, blue: 0.18)
            context.fill(Path(roundedRect: CGRect(x: cx - 11, y: headY + 9, width: 22, height: 6),
                                      cornerRadius: 3),
                         with: .color(scarf))
            context.fill(Path(roundedRect: CGRect(x: cx + 4, y: headY + 13, width: 6.5, height: 13),
                                      cornerRadius: 3),
                         with: .color(scarf))
            // 纽扣
            for dy in [2.0, 9.0] {
                context.fill(Path(ellipseIn: CGRect(x: cx - 1.6, y: bodyY + dy - 1.6,
                                                    width: 3.2, height: 3.2)),
                             with: .color(ink))
            }
        }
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

// MARK: - 圣诞彩蛋

/// 圣诞彩蛋触发规则：12月24–26日（本地日期）打开 App
/// 每天弹一次祝福卡；关于页连点版本号 5 次可随时预览。
enum ChristmasEgg {
    static let shownDayKey = "christmasEgg.shownDay"

    static func isChristmasPeriod(_ date: Date = Date(),
                                  calendar: Calendar = .current) -> Bool {
        let parts = calendar.dateComponents([.month, .day], from: date)
        return parts.month == 12 && (24...26).contains(parts.day ?? 0)
    }

    private static func dayStamp(_ date: Date, calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return "\(parts.year ?? 0)-\(parts.month ?? 0)-\(parts.day ?? 0)"
    }

    static func shouldShowToday(_ date: Date = Date(),
                                calendar: Calendar = .current,
                                defaults: UserDefaults = .standard) -> Bool {
        isChristmasPeriod(date, calendar: calendar)
            && defaults.string(forKey: shownDayKey) != dayStamp(date, calendar: calendar)
    }

    static func markShown(_ date: Date = Date(),
                          calendar: Calendar = .current,
                          defaults: UserDefaults = .standard) {
        defaults.set(dayStamp(date, calendar: calendar), forKey: shownDayKey)
    }
}

/// 圣诞祝福卡：夜空蓝金底 + 飘雪 + 雪人 + 祝福语。
/// pendingCount 为当天待取件数；onClose 点「收下祝福」关闭。
struct ChristmasEggCard: View {
    let pendingCount: Int
    let onClose: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared = false

    var body: some View {
        ZStack {
            Color.black.opacity(0.45)
                .ignoresSafeArea()
                .onTapGesture { onClose() }
            // 飘雪加强：全屏一层（Reduce Motion 时 ChristmasStars 静止）
            ChristmasStars()
                .ignoresSafeArea()
            VStack(spacing: 14) {
                ZStack {
                    Image(systemName: "snowflake")
                        .font(.system(size: 30, weight: .light))
                        .foregroundStyle(Color(red: 0.95, green: 0.90, blue: 0.76).opacity(0.8))
                        .offset(x: -64, y: -34)
                    Image(systemName: "snowflake")
                        .font(.system(size: 20, weight: .light))
                        .foregroundStyle(Color(red: 0.95, green: 0.90, blue: 0.76).opacity(0.6))
                        .offset(x: 66, y: -22)
                    Text("⛄️")
                        .font(.system(size: 76))
                }
                Text("圣诞快乐 🎄")
                    .font(.title2.weight(.bold))
                    .foregroundStyle(.white)
                Text(pendingCount > 0
                     ? "还有 \(pendingCount) 件包裹等你，\n别让它们在驿站过圣诞。"
                     : "包裹都取完啦，\n安心过圣诞吧。")
                    .font(.body)
                    .foregroundStyle(Color(red: 0.85, green: 0.89, blue: 0.97))
                    .multilineTextAlignment(.center)
                    .lineSpacing(4)
                Button("收下祝福") { onClose() }
                    .font(.body.weight(.semibold))
                    .foregroundStyle(Color(red: 0.08, green: 0.11, blue: 0.22))
                    .padding(.horizontal, 34)
                    .padding(.vertical, 12)
                    .background(Color(red: 0.85, green: 0.65, blue: 0.25),
                                in: Capsule())
                    .buttonStyle(PressableScaleButtonStyle())
                    .padding(.top, 4)
            }
            .padding(.horizontal, 34)
            .padding(.vertical, 30)
            .background(
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .fill(Color(red: 0.051, green: 0.086, blue: 0.173))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .strokeBorder(Color(red: 0.85, green: 0.65, blue: 0.25).opacity(0.55),
                                  lineWidth: 1)
            )
            .padding(.horizontal, 36)
            .scaleEffect(appeared || reduceMotion ? 1 : 0.92)
            .opacity(appeared ? 1 : 0)
        }
        .onAppear {
            if reduceMotion {
                appeared = true
            } else {
                withAnimation(.spring(response: 0.5, dampingFraction: 0.8)) {
                    appeared = true
                }
            }
        }
        .accessibilityElement(children: .contain)
    }
}
