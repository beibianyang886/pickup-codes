import SwiftUI

/// 冷启动开屏动画：玻璃圆徽 + 包裹 / 二维码元素 + 「取件码」字样，
/// 弹性缩放淡入，约 1.2 秒后由 ContentView 平滑过渡到首页。
/// 只在冷启动出现一次（状态挂在根视图上，切后台回来不会重播），
/// 点按可提前跳过，不拖慢启动。
struct SplashView: View {
    var onFinish: () -> Void

    @State private var appeared = false
    @State private var badgePulse = false

    var body: some View {
        ZStack {
            AppBackground()

            VStack(spacing: 26) {
                // 玻璃圆徽：包裹 + 二维码小徽标，与空状态同一视觉语言
                ZStack {
                    Image(systemName: "shippingbox.fill")
                        .font(.system(size: 72, weight: .medium))
                        .foregroundStyle(AppPalette.accent.opacity(0.78))
                    Image(systemName: "qrcode")
                        .font(.system(size: 26, weight: .bold))
                        .foregroundStyle(AppPalette.accent)
                        .padding(9)
                        .glassCard(cornerRadius: 16)
                        .offset(x: 58, y: 46)
                        .scaleEffect(badgePulse ? 1.06 : 0.94)
                }
                .frame(width: 176, height: 176)
                .glassCard(cornerRadius: 88)
                // iOS 16 入场简化：只轻微缩放淡入
                .scaleEffect(appeared ? 1 : (isLegacyIOS16 ? 0.94 : 0.72))
                .opacity(appeared ? 1 : 0)

                VStack(spacing: 8) {
                    Text("取件通")
                        .font(.system(size: 40, weight: .bold, design: .rounded))
                    Text("各平台取件码，一处集合")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .opacity(appeared ? 1 : 0)
                .offset(y: appeared ? 0 : 14)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { onFinish() }
        .onAppear {
            if isLegacyIOS16 {
                // iOS 16：短淡入，不做弹性缩放与无限脉冲动画
                withAnimation(.easeOut(duration: 0.3)) {
                    appeared = true
                }
            } else {
                withAnimation(.spring(response: 0.62, dampingFraction: 0.72)) {
                    appeared = true
                }
                withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) {
                    badgePulse = true
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("取件通，正在启动")
    }
}
