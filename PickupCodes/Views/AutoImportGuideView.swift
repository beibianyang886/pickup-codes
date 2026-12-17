import SwiftUI
import UIKit

/// 自动识别页：剪贴板一键识别 + 快捷指令自动化引导。
///
/// 为什么不用分享扩展：分享扩展需要第二个 target + App Group 共享容器，
/// 免费 Apple ID / AltStore 重签时扩展与 App Group 很容易失效或占名额；
/// URL scheme（pickupcodes://import）+ 快捷指令更稳，效果接近：
/// 短信一来自动化就把文本送进 App 自动解析入库。
struct AutoImportGuideView: View {
    @EnvironmentObject private var store: PickupStore
    @State private var recognizing = false

    @State private var clipboardMessage = ""
    @State private var feedbackTrigger = 0
    @State private var copiedTemplate = false
    @State private var showingOnboarding = false

    private let urlTemplate = "pickupcodes://import?text="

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
             body: "iOS 不允许 App 直接读短信收件箱，但快捷指令自动化可以：取件短信一到，自动把短信送进本 App 解析入库。设置一次即可：") {
            VStack(alignment: .leading, spacing: 8) {
                step(1, "打开「快捷指令」App → 自动化 → 右上角 + → 信息")
                step(2, "信息包含填「取件码」，选「立即运行」，关掉「运行时通知」")
                step(3, "添加操作「URL 编码」，输入选「快捷指令输入」")
                step(4, "添加操作「文本」，内容填下面的链接模板，后面接上一步的编码结果")
                step(5, "添加操作「打开 URL」，选上一步的文本。完成")
            }
            HStack(spacing: 10) {
                Text(urlTemplate + "［编码后的短信］")
                    .font(.system(.caption, design: .monospaced))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                Button {
                    UIPasteboard.general.string = urlTemplate
                    copiedTemplate = true
                    feedbackTrigger += 1
                } label: {
                    Label(copiedTemplate ? "已复制" : "复制模板",
                          systemImage: copiedTemplate ? "checkmark" : "doc.on.doc")
                        .font(.caption.weight(.medium))
                }
                .glassButton(tint: AppPalette.accent)
            }
            Text("注意：自动化运行时会切到本 App 显示导入结果，这是 iOS 的限制；不想被打扰时可只用上面的复制识别。")
                .font(.caption)
                .foregroundStyle(.secondary)
            Button {
                showingOnboarding = true
            } label: {
                Label("配置教程（图文一步一页）", systemImage: "photo.on.rectangle.angled")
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
             body: "也可以建一个普通快捷指令：接收「文本」输入 → URL 编码 → 打开同样的链接模板。在短信里长按分享，选这个快捷指令即可导入。") {
            EmptyView()
        }
    }

    private var whyCard: some View {
        card(icon: "lock.shield",
             title: "为什么不能直接读短信",
             body: "iOS 沙盒禁止第三方 App 读取短信收件箱，任何 App 都做不到。复制识别 + 快捷指令自动化是目前最接近全自动的方案，短信内容只在本机解析，不上传。") {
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
            let (parsed, fingerprint) = await Task.detached(priority: .userInitiated) {
                (PickupCodeParser.parseAll(text), AutoImport.fingerprint(of: text))
            }.value
            guard !parsed.isEmpty else {
                clipboardMessage = "剪贴板内容里没识别到取件码"
                return
            }
            let inserted = AutoImport.insert(parsed, rawText: text, into: store)
            AutoImport.markImported(fingerprint: fingerprint)
            if inserted > 0 { feedbackTrigger += 1 }
            clipboardMessage = inserted > 0
                ? "已导入 \(inserted) 个取件码"
                : "识别到的取件码都已在列表中"
        }
    }
}
