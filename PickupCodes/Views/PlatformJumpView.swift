import SwiftUI

/// 平台取件码页一键跳转（液态玻璃大按钮）
struct PlatformJumpView: View {
    @State private var lastJumpMessage = ""
    @State private var jumpFeedback = 0
    @State private var appeared = false

    private let columns = [
        GridItem(.flexible(), spacing: 16),
        GridItem(.flexible(), spacing: 16)
    ]

    var body: some View {
        NavigationStack {
            ZStack {
                AppBackground()
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        Text("点按钮直接跳到对应平台的取件码 / 身份码页，没装 App 时打开网页版。")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)

                        platformGrid

                        if !lastJumpMessage.isEmpty {
                            Text(lastJumpMessage)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .transition(.opacity.combined(with: .move(edge: .bottom)))
                        }

                        Text("说明：拼多多、菜鸟、淘宝为取件码/身份码直达；京东、抖音暂无公开的取件码直达 scheme，跳到订单/「我的」页后手动找取件码。平台改版可能导致跳转失效。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(.top, 8)
                    }
                    .padding()
                    .animation(.pickupSpring, value: lastJumpMessage)
                }
                .scrollEdgeFade()
            }
            .navigationTitle("平台取件")
            .sensoryFeedback(.impact(weight: .light), trigger: jumpFeedback)
            .onAppear {
                withAnimation(.pickupSpring) { appeared = true }
            }
        }
    }

    /// iOS 26 用 GlassEffectContainer 让相邻玻璃按钮融合渲染；
    /// 低版本直接网格 + 毛玻璃卡片回退。
    @ViewBuilder
    private var platformGrid: some View {
        if #available(iOS 26, *) {
            GlassEffectContainer(spacing: 16) {
                gridContent
            }
        } else {
            gridContent
        }
    }

    private var gridContent: some View {
        LazyVGrid(columns: columns, spacing: 16) {
            ForEach(Array(PlatformJump.targets.enumerated()), id: \.element.id) { index, target in
                Button {
                    jumpFeedback += 1
                    let openedApp = PlatformJump.open(target)
                    withAnimation(.pickupSpring) {
                        lastJumpMessage = openedApp
                            ? "已打开\(target.name)"
                            : "没检测到对应 App，已打开网页版"
                    }
                } label: {
                    VStack(spacing: 10) {
                        Image(systemName: target.iconName)
                            .font(.system(size: 34))
                            .foregroundStyle(tint(for: target))
                        Text(target.name)
                            .font(.headline)
                            .multilineTextAlignment(.center)
                        Text(target.subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                        if !target.verified {
                            Text("直达页未验证")
                                .font(.caption2)
                                .foregroundStyle(.orange)
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 150)
                    .padding()
                    .glassCard(cornerRadius: 24, tint: tint(for: target), interactive: true)
                }
                .buttonStyle(PressableScaleButtonStyle())
                .opacity(appeared ? 1 : 0)
                .offset(y: appeared ? 0 : 24)
                .animation(.spring(response: 0.5, dampingFraction: 0.8)
                    .delay(Double(index) * 0.06), value: appeared)
            }
        }
    }

    private func tint(for target: PlatformJump.Target) -> Color {
        switch target.id {
        case "pinduoduo": return .red
        case "cainiao": return .blue
        case "taobao": return .orange
        case "jd": return .red
        case "douyin": return .purple
        default: return .blue
        }
    }
}
