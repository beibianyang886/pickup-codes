import SwiftUI
import UIKit

/// iOS 26 液态玻璃（Liquid Glass）适配层
///
/// - iOS 26+：使用系统 `.glassEffect()` / `.buttonStyle(.glass)` 真玻璃材质，
///   标准 Tab 栏、工具栏、Sheet 由系统自动采用液态玻璃。
/// - iOS 17–25：回退到 `.ultraThinMaterial` 毛玻璃卡片与 bordered 按钮，
///   视觉接近但不是真液态玻璃。
/// 所有 iOS 26 API 都只出现在 `#available(iOS 26, *)` 分支内，
/// 部署目标保持 iOS 17.0，编译需 iOS 26 SDK（Xcode 26+）。
/// 全 App 统一的中性配色：浅灰蓝 / 深灰为主，低饱和蓝灰只做小面积强调。
/// 平台品牌色不再铺满卡片，避免与背景互相抢色。
enum AppPalette {
    /// 主操作与选中态：低饱和蓝灰（深色模式自动提亮以保证对比度）
    static let accent = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.62, green: 0.72, blue: 0.86, alpha: 1)
            : UIColor(red: 0.25, green: 0.36, blue: 0.52, alpha: 1)
    })

    /// 中性图标徽底色
    static let badge = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(white: 1, alpha: 0.10)
            : UIColor(red: 0.36, green: 0.43, blue: 0.55, alpha: 0.10)
    })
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
        } else {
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

/// 统一中性背景：浅色为近白到浅灰蓝，深色为深灰到近黑。
/// 只保留一层极淡的蓝灰光晕给玻璃一点层次，不再用蓝 / 粉 / 橙多色渐变。
struct AppBackground: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            LinearGradient(
                colors: colorScheme == .dark
                    ? [Color(red: 0.055, green: 0.060, blue: 0.075),
                       Color(red: 0.095, green: 0.105, blue: 0.130)]
                    : [Color(red: 0.975, green: 0.980, blue: 0.990),
                       Color(red: 0.925, green: 0.945, blue: 0.970)],
                startPoint: .top,
                endPoint: .bottom
            )
            Circle()
                .fill(AppPalette.accent.opacity(colorScheme == .dark ? 0.10 : 0.055))
                .frame(width: 340, height: 340)
                .blur(radius: 110)
                .offset(x: -150, y: -300)
        }
        .ignoresSafeArea()
    }
}

/// 圆形「…」菜单按钮样式：iOS 26 上把交互式液态玻璃加在
/// Menu 的 label 上，系统菜单会从这个圆按钮 morph 展开、
/// 关闭时再收回成圆（类似「文件」App 右上角菜单）。
/// 注意不要把 Menu 放进 GlassEffectContainer——iOS 26.1 上
/// 那样会破坏菜单 morph；glassEffectID 只适用于同一容器内
/// 条件出现/消失的自定义玻璃元素，不适用于系统 Menu。
/// 低版本回退为毛玻璃圆按钮，菜单为系统普通样式。
struct MorphingGlassMenuButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Group {
            if #available(iOS 26, *) {
                configuration.label
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
                    .glassEffect(.regular.interactive(), in: .circle)
            } else {
                configuration.label
                    .frame(width: 44, height: 44)
                    .background(.ultraThinMaterial, in: Circle())
                    .overlay {
                        Circle()
                            .strokeBorder(Color.primary.opacity(0.08),
                                          lineWidth: 0.5)
                    }
                    .contentShape(Circle())
            }
        }
        .scaleEffect(configuration.isPressed ? 0.94 : 1)
        .animation(.spring(response: 0.28, dampingFraction: 0.62),
                   value: configuration.isPressed)
    }
}

/// 按压形变按钮样式：按下轻微缩小 + 弹性回弹，
/// 与 iOS 26 glassEffect(.interactive()) 的高光跟随叠加使用。
struct PressableScaleButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1.0)
            .brightness(configuration.isPressed ? 0.04 : 0)
            .animation(.spring(response: 0.28, dampingFraction: 0.62),
                       value: configuration.isPressed)
    }
}

extension Animation {
    /// 全 App 统一的精致弹性动画
    static var pickupSpring: Animation {
        .spring(response: 0.42, dampingFraction: 0.78)
    }
}

/// 滚动顶部渐变：取消顶部分割线，内容滚到导航栏下时渐变透明。
/// - iOS 26：系统 scrollEdgeEffectStyle(.soft) 玻璃渐变边缘。
/// - iOS 17–25：隐藏导航栏背景/分割线 + 自定义顶部渐变遮罩
///   （深/浅色自适应，从半透明到全透明，不拦截触摸）。
struct ScrollEdgeFadeModifier: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 26, *) {
            content
                .scrollEdgeEffectStyle(.soft, for: .top)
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
