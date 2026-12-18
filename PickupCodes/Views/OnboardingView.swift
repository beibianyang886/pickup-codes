import SwiftUI
import UIKit

/// 首次启动配置引导：5 步一步一页 + 最后一页详细图片教程，可跳过。
/// 跳过/完成后写 UserDefaults 标记，之后可在自动识别页/关于页「配置教程」重开。
enum Onboarding {
    static let seenKey = "onboardingSeenV1"
    static var hasSeen: Bool { UserDefaults.standard.bool(forKey: seenKey) }
    static func markSeen() { UserDefaults.standard.set(true, forKey: seenKey) }
}

private struct OnboardStep: Identifiable {
    let id: Int
    let title: String
    let detail: String
    var image: String { "onboard-step\(id)" }
}

private let onboardSteps: [OnboardStep] = [
    OnboardStep(id: 1, title: "第 1 步 · 新建自动化",
                detail: "打开「快捷指令」App →「自动化」→ 右上角 +，搜索并选择「信息」。"),
    OnboardStep(id: 2, title: "第 2 步 · 设置触发条件",
                detail: "点「信息」包含，填入关键词，如「取件码」「驿站」「快递柜」，任一命中即触发；运行方式选「立即运行」，并关掉「运行时通知」，避免每次弹通知。"),
    OnboardStep(id: 3, title: "第 3 步 · 确认信息变量",
                detail: "确认条件为「信息 包含 信息关键词」，变量选「信息」（整条短信内容），不要选发件人。"),
    OnboardStep(id: 4, title: "第 4 步 · 添加「导入取件码」动作",
                detail: "点「添加操作」，搜索「导入取件码」，选择取件通的「导入取件码」动作。这个动作在后台解析入库，不打开 App，锁屏时也能自动导入。"),
    OnboardStep(id: 5, title: "第 5 步 · 传入短信并保存",
                detail: "点动作里的「短信文本」，选「快捷指令输入」（即收到的整条短信），保存完成。不用 URL 编码、不用打开链接；之后取件短信一到就会自动导入取件通，锁屏也不受影响。已经配过旧版的，把「URL 编码、文本、打开 URL」三步删掉换成这两步即可。"),
]

struct OnboardingView: View {
    /// 完成/跳过时回调（由呈现方关闭并标记已看）
    var onFinish: () -> Void
    @State private var page = 0
    private let totalPages = onboardSteps.count + 1 // 5 步 + 图片教程页

    var body: some View {
        ZStack {
            AppBackground()
            VStack(spacing: 0) {
                header
                TabView(selection: $page) {
                    ForEach(onboardSteps) { step in
                        stepPage(step).tag(step.id - 1)
                    }
                    tutorialPage.tag(onboardSteps.count)
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .animation(.pickupSpring, value: page)
                footer
            }
        }
    }

    private var header: some View {
        HStack {
            Text("短信自动导入配置")
                .font(.headline)
            Spacer()
            if page < totalPages - 1 {
                Button("跳过") { finish() }
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 16)
        .padding(.bottom, 8)
    }

    private var footer: some View {
        VStack(spacing: 14) {
            HStack(spacing: 7) {
                ForEach(0..<totalPages, id: \.self) { i in
                    Capsule()
                        .fill(i == page ? AppPalette.accent
                              : AppPalette.accent.opacity(0.25))
                        .frame(width: i == page ? 22 : 7, height: 7)
                }
            }
            .animation(.pickupSpring, value: page)

            Button {
                if page < totalPages - 1 {
                    withAnimation(.pickupSpring) { page += 1 }
                } else {
                    finish()
                }
            } label: {
                Text(page == onboardSteps.count - 1 ? "查看图片教程"
                     : page == totalPages - 1 ? "开始使用" : "下一步")
                    .font(.body.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .glassButton(prominent: true, tint: AppPalette.accent)

            if page == totalPages - 1 {
                Text("没配好也没关系，之后可在「自动识别」或「关于」页点「配置教程」重新查看。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 10)
        .padding(.bottom, 20)
    }

    private func stepPage(_ step: OnboardStep) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(step.title)
                    .font(.title2.weight(.bold))
                Text(step.detail)
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .lineSpacing(4)
                stepImage(step)
                if step.id == 1 {
                    Text("配置一次即可：以后取件短信一到，取件码会自动出现在取件通里。不想现在配，点右上角「跳过」，之后自行配置。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineSpacing(4)
                }
            }
            .padding(20)
        }
    }

    /// 最后一页：详细图片教程，5 张图纵向滚动 + 每步说明
    private var tutorialPage: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text("图片教程")
                    .font(.title2.weight(.bold))
                Text("照着下面 5 张图一步步配，约 1 分钟。记得选「立即运行」并关掉「运行时通知」。")
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .lineSpacing(4)
                ForEach(onboardSteps) { step in
                    VStack(alignment: .leading, spacing: 10) {
                        Text(step.title)
                            .font(.headline)
                        Text(step.detail)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineSpacing(4)
                        stepImage(step)
                    }
                }
            }
            .padding(20)
        }
    }

    @ViewBuilder
    private func stepImage(_ step: OnboardStep) -> some View {
        if step.id >= 4 {
            // 第 4、5 步已改为「导入取件码」后台动作，旧截图（URL 编码/打开 URL）
            // 不再适用，用动作示意卡代替，避免照着旧图配错。
            VStack(spacing: 10) {
                Image(systemName: "qrcode")
                    .font(.system(size: 40))
                    .foregroundStyle(AppPalette.accent)
                Text("导入取件码")
                    .font(.headline)
                Text(step.id == 4
                     ? "在「添加操作」里搜索并选择取件通的这个动作"
                     : "短信文本选「快捷指令输入」，保存即可")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 28)
            .padding(.horizontal, 16)
            .glassCard(cornerRadius: 18)
            .accessibilityLabel(step.title)
        } else {
            Image(step.image)
                .resizable()
                .scaledToFit()
                .frame(maxWidth: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                )
                .accessibilityLabel(step.title)
        }
    }

    private func finish() {
        Onboarding.markSeen()
        onFinish()
    }
}
