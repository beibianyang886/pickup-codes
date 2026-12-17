import SwiftUI

/// iOS 26 液态玻璃（Liquid Glass）适配层
///
/// - iOS 26+：使用系统 `.glassEffect()` / `.buttonStyle(.glass)` 真玻璃材质，
///   标准 Tab 栏、工具栏、Sheet 由系统自动采用液态玻璃。
/// - iOS 17–25：回退到 `.ultraThinMaterial` 毛玻璃卡片与 bordered 按钮，
///   视觉接近但不是真液态玻璃。
/// 所有 iOS 26 API 都只出现在 `#available(iOS 26, *)` 分支内，
/// 部署目标保持 iOS 17.0，编译需 iOS 26 SDK（Xcode 26+）。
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
                    self.glassEffect(.regular.tint(tint.opacity(0.28)).interactive(),
                                     in: .rect(cornerRadius: cornerRadius))
                } else {
                    self.glassEffect(.regular.tint(tint.opacity(0.28)),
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
                                    .fill(tint.opacity(0.14))
                            }
                        }
                }
                .overlay {
                    RoundedRectangle(cornerRadius: cornerRadius)
                        .strokeBorder(Color.white.opacity(0.35), lineWidth: 0.5)
                }
        }
    }

    /// 玻璃按钮样式。prominent 用于主操作（标记已取、保存等）。
    @ViewBuilder
    func glassButton(prominent: Bool = false, tint: Color = .accentColor) -> some View {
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

/// 衬托玻璃折射的柔和渐变背景（不花哨，保证取件码大字可读）
struct AppBackground: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            LinearGradient(
                colors: colorScheme == .dark
                    ? [Color(red: 0.05, green: 0.08, blue: 0.16),
                       Color(red: 0.10, green: 0.06, blue: 0.18)]
                    : [Color(red: 0.90, green: 0.95, blue: 1.00),
                       Color(red: 0.96, green: 0.92, blue: 1.00)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            Circle()
                .fill(Color.blue.opacity(colorScheme == .dark ? 0.35 : 0.28))
                .frame(width: 320, height: 320)
                .blur(radius: 90)
                .offset(x: -130, y: -280)
            Circle()
                .fill(Color.orange.opacity(colorScheme == .dark ? 0.28 : 0.22))
                .frame(width: 300, height: 300)
                .blur(radius: 100)
                .offset(x: 150, y: 300)
            Circle()
                .fill(Color.teal.opacity(colorScheme == .dark ? 0.25 : 0.20))
                .frame(width: 240, height: 240)
                .blur(radius: 90)
                .offset(x: 160, y: -120)
        }
        .ignoresSafeArea()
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
