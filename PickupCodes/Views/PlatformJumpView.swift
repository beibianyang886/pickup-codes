import SwiftUI

/// 平台取件码页一键跳转
///
/// 五个平台用各自 App 图标平铺（类似 iOS 主屏幕图标排布），
/// 不用液态玻璃大卡片；页面其余部分（Tab 栏、顶部滚动渐变）
/// 仍保留液态玻璃效果。跳转逻辑见 PlatformJump。
struct PlatformJumpView: View {
    @State private var lastJumpMessage = ""
    @State private var jumpFeedback = 0
    @State private var appeared = false

    /// 图标网格：每格最小 80pt，iPhone 上自然排成 3–4 列
    private let columns = [
        GridItem(.adaptive(minimum: 80), spacing: 20)
    ]

    var body: some View {
        NavigationStack {
            ZStack {
                AppBackground()
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        Text("点图标直接跳到对应平台的取件码 / 身份码页，没装 App 时打开网页版。")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)

                        platformGrid

                        if !lastJumpMessage.isEmpty {
                            Text(lastJumpMessage)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .transition(.opacity.combined(with: .move(edge: .bottom)))
                        }

                        Text("说明：拼多多、菜鸟、淘宝为取件码/身份码直达；京东、抖音暂无公开直达 scheme，跳到订单/「我的」页后手动找取件码。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(.top, 4)
                    }
                    .padding()
                    .animation(.pickupSpring, value: lastJumpMessage)
                }
                .scrollEdgeFade()
            }
            .navigationTitle("平台取件")
            .sensoryFeedback(.impact(weight: .light), trigger: jumpFeedback)
            .onAppear {
                // 每次点开平台取件 Tab 都重播错峰入场：
                // 先无动画重置到隐藏态，下一帧再弹性入场，
                // 否则 appeared 已是 true 时动画不会重跑。
                appeared = false
                DispatchQueue.main.async {
                    withAnimation(.pickupSpring) { appeared = true }
                }
            }
            .onDisappear {
                appeared = false
            }
        }
    }

    /// 平台 App 图标平铺网格（无玻璃卡片背景）
    private var platformGrid: some View {
        LazyVGrid(columns: columns, spacing: 24) {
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
                    VStack(spacing: 8) {
                        Image("platform-\(target.id)")
                            .resizable()
                            .scaledToFill()
                            .frame(width: 68, height: 68)
                            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                            .shadow(color: .black.opacity(0.10), radius: 5, y: 2)
                        Text(target.name)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.primary)
                            .multilineTextAlignment(.center)
                            .lineLimit(2)
                            .frame(height: 32, alignment: .top)
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressableScaleButtonStyle())
                .opacity(appeared ? 1 : 0)
                .scaleEffect(appeared ? 1 : 0.82)
                .offset(y: appeared ? 0 : 16)
                .animation(.spring(response: 0.5, dampingFraction: 0.8)
                    .delay(Double(index) * 0.06), value: appeared)
            }
        }
        .padding(.vertical, 4)
    }
}
