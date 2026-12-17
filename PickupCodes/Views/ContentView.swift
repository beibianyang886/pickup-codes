import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var store: PickupStore
    /// 观察主题强调色：改色后根视图重渲染，全 App 即时跟随
    @ObservedObject private var theme = ThemeStore.shared
    @Environment(\.scenePhase) private var scenePhase
    private var codes: [PickupCode] { store.codes }

    @State private var selection = 0
    @State private var importToast = ""
    @State private var importFeedback = 0
    /// 开屏只在冷启动播一次：状态挂在根视图上，
    /// 切后台再回来根视图不重建，不会重播。
    @State private var showingSplash = true
    /// 冷启动自动检查到的新版（弹窗展示，同一版本只弹一次）
    @State private var pendingUpdate: UpdateInfo?
    /// 首次启动配置引导（未看过才弹，开屏结束后呈现）
    @State private var showingOnboarding = false

    var body: some View {
        // iOS 26 上系统 Tab 栏自动采用液态玻璃悬浮样式；
        // 低版本为常规 Tab 栏。切换带弹性动画与轻触感。
        TabView(selection: $selection) {
            PickupCodeListView()
                .tabItem {
                    Label("取件码", systemImage: "qrcode")
                }
                .tag(0)
            PlatformJumpView(isActive: selection == 1)
                .tabItem {
                    Label("平台取件", systemImage: "arrow.up.forward.app")
                }
                .tag(1)
            AutoImportGuideView()
                .tabItem {
                    Label("自动识别", systemImage: "wand.and.stars")
                }
                .tag(2)
            AboutView()
                .tabItem {
                    Label("关于", systemImage: "info.circle")
                }
                .tag(3)
        }
        .tint(AppPalette.accent)
        .sensoryFeedbackCompat(.selection, trigger: selection)
        .sensoryFeedbackCompat(.success, trigger: importFeedback)
        // 快捷指令自动化经 pickupcodes://import?text=... 送入短信，自动解析入库
        .onOpenURL { url in
            handleImportURL(url)
        }
        .overlay(alignment: .top) {
            if !importToast.isEmpty {
                Label {
                    Text(importToast)
                } icon: {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(Color(red: 0.35, green: 0.55, blue: 0.43))
                }
                .font(.subheadline.weight(.medium))
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .glassCard(cornerRadius: 999)
                    .padding(.top, 8)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.pickupSpring, value: importToast)
        .overlay {
            if showingSplash {
                SplashView { dismissSplash() }
                    .transition(.opacity.combined(with: .scale(scale: 1.04)))
                    .zIndex(1)
            }
        }
        .task {
            // 开屏约 1.2 秒后平滑过渡到首页（点按可提前跳过）
            try? await Task.sleep(for: .seconds(1.2))
            dismissSplash()
        }
        .task {
            // 冷启动自动检查更新：等开屏结束再弹，不抢开屏；
            // 私有仓库 API 404 / 网络失败时静默，不打扰。
            try? await Task.sleep(for: .seconds(1.8))
            await checkForUpdateOnLaunch()
        }
        .sheet(item: $pendingUpdate) { info in
            UpdatePromptView(info: info)
        }
        .fullScreenCover(isPresented: $showingOnboarding) {
            OnboardingView { showingOnboarding = false }
        }
        .task {
            // 首次启动：等开屏结束再弹配置引导，可跳过
            guard !Onboarding.hasSeen else { return }
            try? await Task.sleep(for: .seconds(1.6))
            if !Onboarding.hasSeen { showingOnboarding = true }
        }
        // 数据变化统一同步：超时提醒重排 + 小组件快照 + 灵动岛。
        // 签名覆盖增删、标记已取/恢复、驿站变更，覆盖所有入口。
        .onChangeCompat(of: codesSignature) { _ in
            ReminderService.sync(codes: codes)
        }
        .task {
            ReminderService.requestAuthorizationIfNeeded()
            ReminderService.sync(codes: codes)
        }
        // 每次回到前台都重写小组件快照并刷新：
        // 签名安装后首次打开、小组件先添加后开 App 等场景都兜底
        .onChangeCompat(of: scenePhase) { phase in
            if phase == .active {
                ReminderService.sync(codes: codes)
            }
        }
    }

    /// 数据签名用哈希：旧版每次渲染拼整表字符串，
    /// 切 Tab/改主题都白拼一遍。
    private var codesSignature: Int {
        var hasher = Hasher()
        for item in codes {
            hasher.combine(item.uuid)
            hasher.combine(item.code)
            hasher.combine(item.station)
            hasher.combine(item.isPickedUp)
            hasher.combine(item.createdAt)
        }
        return hasher.finalize()
    }

    private func checkForUpdateOnLaunch() async {
        // 首次启动先看配置引导，更新弹窗下次冷启动再说，不叠弹
        guard Onboarding.hasSeen else { return }
        guard case .updateAvailable(let info) = await UpdateChecker.check() else { return }
        // 同一版本只弹一次；关于页手动检查不受此限
        guard info.build > UpdateChecker.lastPromptedBuild else { return }
        UpdateChecker.markPrompted(build: info.build)
        pendingUpdate = info
    }

    private func dismissSplash() {
        guard showingSplash else { return }
        withAnimation(.easeInOut(duration: 0.45)) {
            showingSplash = false
        }
    }

    private func handleImportURL(_ url: URL) {
        guard let result = AutoImport.parseImportURL(url) else { return }
        selection = 0
        guard !result.parsed.isEmpty else {
            showToast("没识别到取件码")
            return
        }
        let inserted = AutoImport.insert(result.parsed, rawText: result.rawText,
                                         into: store)
        if !result.rawText.isEmpty {
            AutoImport.markImported(
                fingerprint: AutoImport.fingerprint(of: result.rawText))
        }
        importFeedback += 1
        showToast(inserted > 0
            ? "已导入取件码 \(result.parsed.map(\.code).joined(separator: "、"))"
            : "取件码已在列表中")
    }

    private func showToast(_ message: String) {
        importToast = message
        Task {
            try? await Task.sleep(for: .seconds(2.5))
            if importToast == message {
                importToast = ""
            }
        }
    }
}
