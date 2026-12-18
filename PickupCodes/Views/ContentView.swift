import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var store: PickupStore
    /// 观察主题强调色：改色后根视图重渲染，全 App 即时跟随
    @ObservedObject private var theme = ThemeStore.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    private var codes: [PickupCode] { store.codes }

    @State private var selection = 0
    @State private var importToast = ""
    @State private var importReview: ImportBatch?
    @State private var importFeedback = 0
    /// 开屏只在冷启动播一次：状态挂在根视图上，
    /// 切后台再回来根视图不重建，不会重播。
    @State private var showingSplash = true
    /// 冷启动自动检查到的新版（弹窗展示，同一版本只弹一次）
    @State private var pendingUpdate: UpdateInfo?
    /// 首次启动配置引导（未看过才弹，开屏结束后呈现）
    @State private var showingOnboarding = false

    var body: some View {
        if store.needsRecovery {
            RecoveryView()
        } else {
            mainTabs
        }
    }

    private var mainTabs: some View {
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
        .alert("本机存储提醒", isPresented: Binding(
            get: { store.storageWarning != nil },
            set: { if !$0 { store.storageWarning = nil } }
        )) {
            if store.revision > 0 {
                Button("重试保存") { store.retrySave() }
            }
            Button("知道了", role: .cancel) {}
        } message: {
            Text(store.storageWarning ?? "")
        }
        .sensoryFeedbackCompat(.selection, trigger: selection)
        .sensoryFeedbackCompat(.success, trigger: importFeedback)
        // 快捷指令自动化经 pickupcodes://import?text=... 送入短信，自动解析入库
        .sheet(item: $importReview) { batch in
            ImportReviewView(batch: batch) { count in
                importFeedback += 1
                showToast("已导入 \(count) 个取件码")
            }
        }
        .onOpenURL { url in
            Task { await handleImportURL(url) }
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
        .animation(reduceMotion ? nil : .pickupSpring, value: importToast)
        .overlay {
            if showingSplash && !reduceMotion {
                SplashView { dismissSplash() }
                    .transition(.opacity.combined(with: .scale(scale: 1.04)))
                    .zIndex(1)
            }
        }
        .task {
            guard !reduceMotion else { showingSplash = false; return }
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
        .onChangeCompat(of: store.persistedRevision) { _ in
            if store.readyToSync { ReminderService.sync(codes: codes) }
        }
        .task {
            if store.readyToSync { ReminderService.sync(codes: codes) }
        }
        // 回前台重新核对灵动岛和提醒，即使没有增删取件码。
        .onChangeCompat(of: scenePhase) { phase in
            if phase == .active {
                store.expireTrash()
                if store.readyToSync { ReminderService.sync(codes: codes) }
            }
        }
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

    @MainActor
    private func handleImportURL(_ url: URL) async {
        let parsedURL = await Task.detached(priority: .userInitiated) {
            AutoImport.parseImportURL(url)
        }.value
        guard let result = parsedURL else { return }
        showingSplash = false
        selection = 0
        guard !result.parsed.isEmpty else {
            showToast("没识别到取件码")
            return
        }
        let candidates = AutoImport.reviewCandidates(result.parsed, existing: codes)
        if AutoImport.newCandidates(candidates, existing: codes).count < candidates.count {
            importReview = ImportBatch(items: candidates, source: result.rawText)
            return
        }
        let inserted = AutoImport.insert(candidates, rawText: result.rawText, into: store) { count in
            importFeedback += 1
            showToast("已导入 \(count) 个取件码")
        }
        if inserted == 0 { showToast("取件码已在列表中") }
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
