import SwiftUI
import UIKit

/// 自动识别页：剪贴板一键识别 + 快捷指令自动化引导。
///
/// 为什么不用分享扩展：分享扩展需要第二个 target + App Group 共享容器，
/// 免费 Apple ID / AltStore 重签时扩展与 App Group 很容易失效或占名额。
/// 快捷指令自动化用 App Intent「导入取件码」后台入库：不打开 App，
/// 锁屏时也能自动导入；旧 URL scheme（pickupcodes://import）保留备用，
/// 但它要把 App 拉到前台，锁屏时会被系统拒绝。
/// iOS 16/17 快捷指令界面与 18+ 不同，教程步骤按版本分支（同 OnboardingView）。
/// iOS 16 核对：变量「快捷指令输入」、开关「运行前询问 / 运行时通知」与 17 版
/// 一致，未查到 16 独有文案差异，16/17 共用；个别 17 界面显示「立即运行」，一并注明。
private var usesLegacyShortcutsGuide: Bool {
    ProcessInfo.processInfo.operatingSystemVersion.majorVersion < 18
}

struct AutoImportGuideView: View {
    @EnvironmentObject private var store: PickupStore
    @State private var review: ImportBatch?
    @State private var recognizing = false

    @State private var clipboardMessage = ""
    @State private var feedbackTrigger = 0
    @State private var showingOnboarding = false

    var body: some View {
        NavigationStack {
            ZStack {
                AppBackground()
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        clipboardCard
                        shortcutCard
                        shareCard
                        whyCard
                    }
                    .padding(16)
                }
                .scrollEdgeFade()
            }
            .navigationTitle("自动识别")
            .sensoryFeedbackCompat(.success, trigger: feedbackTrigger)
            .sheet(item: $review) { batch in
                ImportReviewView(batch: batch) { count in
                    clipboardMessage = "已保存 \(count) 件包裹"
                    feedbackTrigger += 1
                }
            }
            .fullScreenCover(isPresented: $showingOnboarding) {
                OnboardingView { showingOnboarding = false }
            }
        }
    }

    // MARK: - 剪贴板识别

    private var clipboardCard: some View {
        card(icon: "doc.on.clipboard",
             title: "复制短信，自动识别",
             body: "在短信里长按复制取件短信，打开本 App 就会自动弹出识别卡片，点「导入」即入库；同一条短信不会重复弹。也可以现在手动识别一次剪贴板：") {
            Button {
                recognizeClipboardNow()
            } label: {
                Label(recognizing ? "正在识别…" : "立即识别剪贴板", systemImage: "wand.and.stars")
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
            }
            .glassButton(prominent: true, tint: AppPalette.accent)
            .disabled(recognizing)
            if !clipboardMessage.isEmpty {
                Text(clipboardMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .transition(.opacity)
            }
        }
    }

    // MARK: - 快捷指令自动化

    private var shortcutCard: some View {
        card(icon: "bolt.fill",
             title: "短信自动导入（快捷指令）",
             body: "iOS 不允许 App 直接读短信收件箱，但快捷指令自动化可以：取件短信一到，自动把短信交给本 App 的「导入取件码」动作在后台解析入库，不打开 App，锁屏时也能导入。设置一次即可：") {
            VStack(alignment: .leading, spacing: 8) {
                if usesLegacyShortcutsGuide {
                    // iOS 16/17：个人自动化流程，变量叫「快捷指令输入」。
                    step(1, "打开「快捷指令」App → 自动化 → 右上角 + →「创建个人自动化」→ 信息")
                    step(2, "发件人留空，「信息包含」填「取件」→ 下一步；再按同样步骤建一条把触发词换成「取货」（极兔等「凭码取货」短信没有「取件」二字，不建第二条会漏）")
                    step(3, "添加操作，搜索「导入」，选取件通的「导入取件码」动作（注意别选菜鸟的）")
                    step(4, "点动作参数 →「选择变量」→ 选「快捷指令输入」→ 下一步")
                    step(5, "关掉「运行前询问」（若显示「立即运行」就选它），关掉「运行时通知」→ 完成")
                    Text("自测：让人发一条含取件码的短信，锁屏等一会儿，再打开取件通看是否已自动入库。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    step(1, "打开「快捷指令」App → 自动化 → 右上角 + → 信息")
                    step(2, "信息包含填「取件」，再加一个包含条件「取货」（极兔等「凭码取货」短信没有「取件」二字），选「立即运行」，关掉「运行时通知」")
                    step(3, "添加操作，搜索「导入取件码」，选取件通的「导入取件码」动作")
                    step(4, "点动作参数，选「输入快捷指令的信息」。完成，不用 URL 编码")
                }
            }
            Text(usesLegacyShortcutsGuide ? "已经配过旧版（URL 编码 → 文本 → 打开 URL）的：把那三步删掉，换成上面第 3、4 步，再按第 5 步关掉询问与通知即可。旧链接方式仍保留备用，但锁屏时系统不允许打开 App，会报「iPhone 已锁定」，建议换成新动作。" : "已经配过旧版（URL 编码 → 文本 → 打开 URL）的：把那三步删掉，换成上面第 3、4 步即可。旧链接方式仍保留备用，但锁屏时系统不允许打开 App，会报「iPhone 已锁定」，建议换成新动作。")
                .font(.caption)
                .foregroundStyle(.secondary)
            Button {
                showingOnboarding = true
            } label: {
                Label(usesLegacyShortcutsGuide ? "配置教程（一步一页）" : "配置教程（图文一步一页）", systemImage: "photo.on.rectangle.angled")
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
            }
            .glassButton(tint: AppPalette.accent)
        }
    }

    // MARK: - 分享导入

    private var shareCard: some View {
        card(icon: "square.and.arrow.up",
             title: "分享导入",
             body: usesLegacyShortcutsGuide
                ? "也可以建一个普通快捷指令：接收「文本」输入 → 添加「导入取件码」动作，参数选「快捷指令输入」；再点快捷指令的 ⓘ 详情，打开「在共享表单中显示」并勾选接收「文本」。之后在短信里长按分享，选这个快捷指令即可后台导入。"
                : "也可以建一个普通快捷指令：接收「文本」输入 → 添加「导入取件码」动作，参数选「输入快捷指令的信息」；再点快捷指令的 ⓘ 详情，打开「在共享表单中显示」并勾选接收「文本」。之后在短信里长按分享，选这个快捷指令即可后台导入。") {
            EmptyView()
        }
    }

    private var whyCard: some View {
        card(icon: "lock.shield",
             title: "为什么不能直接读短信",
             body: "iOS 沙盒禁止第三方 App 读取短信收件箱，任何 App 都做不到。复制识别和快捷指令默认在本机解析。若主动开启云端 AI，规则和本机解析失败时可能将短信发给所选服务。截图识别仅在本机进行。") {
            EmptyView()
        }
    }

    // MARK: - 组件

    private func card<Content: View>(icon: String,
                                     title: String, body: String,
                                     @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.title3)
                    .foregroundStyle(AppPalette.accent.opacity(0.85))
                    .frame(width: 40, height: 40)
                    .background(AppPalette.badge,
                                in: RoundedRectangle(cornerRadius: 13,
                                                     style: .continuous))
                Text(title)
                    .font(.headline)
            }
            Text(body)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .glassCard(cornerRadius: 22)
    }

    private func step(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text("\(number)")
                .font(.caption.bold())
                .foregroundStyle(.white)
                .frame(width: 20, height: 20)
                .background(Circle().fill(AppPalette.accent.opacity(0.88)))
            Text(text)
                .font(.subheadline)
            Spacer()
        }
    }

    private func recognizeClipboardNow() {
        guard let text = UIPasteboard.general.string, !text.isEmpty else {
            clipboardMessage = "剪贴板是空的，先去短信里复制一条取件短信"
            return
        }
        AutoImport.markClipboardChecked()
        recognizing = true
        Task { @MainActor in
            defer { recognizing = false }
            let parsed = await Task.detached(priority: .userInitiated) {
                await AIParser.parseWithFallback(text, channel: "引导页剪贴板")
            }.value
            guard !parsed.isEmpty else {
                clipboardMessage = "剪贴板内容里没识别到取件码"
                return
            }
            review = ImportBatch(items: parsed, source: text)
        }
    }
}
