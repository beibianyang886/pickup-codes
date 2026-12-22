import Combine
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

struct ContentView: View {
    @EnvironmentObject private var store: PickupStore
    /// 观察主题强调色：改色后根视图重渲染，全 App 即时跟随
    @ObservedObject private var theme = ThemeStore.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(ReminderService.activityWindowKey) private var windowEnabled = false
    @AppStorage(ReminderService.activityWindowStartKey) private var windowStart = 17 * 60 + 30
    @AppStorage(ReminderService.activityWindowEndKey) private var windowEnd = 22 * 60
    private var activeWindow: ActivityWindow? {
        guard scenePhase == .active, windowEnabled else { return nil }
        return ActivityWindow(start: windowStart, end: windowEnd)
    }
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
    @State private var lastShownUpdateBuild: Int?
    /// 首次启动配置引导（未看过才弹，开屏结束后呈现）
    @State private var showingOnboarding = false
    /// 键盘弹出时隐藏 Tab 栏积雪，避免雪带浮在键盘上方表单中间
    @State private var keyboardVisible = false
    /// 圣诞彩蛋祝福卡（12月24–26日每天弹一次）
    @State private var showingChristmasEgg = false
    /// 满意弹窗（去 GitHub 点 Star，最多问 2 次）
    @State private var showingStarPrompt = false
    @Environment(\.openURL) private var openURL

    var body: some View {
        Group {
            if store.needsRecovery {
                RecoveryView()
            } else {
                mainTabs
            }
        }
        // 圣诞夜空蓝金主题固定夜空深色，不跟随系统浅色模式。
        .preferredColorScheme(theme.isChristmas ? .dark : nil)
    }

    /// 积雪水平内缩：iOS 26 液态玻璃悬浮栏左右各内缩约 21pt，
    /// 栏顶圆角还会再收窄，积雪内缩 36pt 才不超出栏体范围；
    /// 低版本常规栏全宽贴边，内缩 10pt 避开屏幕边缘。
    private var tabSnowInset: CGFloat {
        if #available(iOS 26, *) { return 36 }
        return 10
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
        // 圣诞主题：Tab 栏顶积雪+小雪人，只落在栏体上。
        // overlay 底边在安全区下沿，栏顶距安全区下沿约 49pt
        // （悬浮玻璃栏与常规栏一致），上抬 43pt 让雪堆底边
        // 压住栏顶；水平内缩对齐液态玻璃栏的左右边（实测
        // 约 21pt），常规全宽栏不内缩。
        .overlay(alignment: .bottom) {
            if theme.isChristmas && !keyboardVisible {
                ChristmasTabSnow()
                    .padding(.horizontal, tabSnowInset)
                    // 雪带底端落在液态玻璃上边沿，不进到栏内
                    .padding(.bottom, 46)
                    .transition(.opacity)
            }
        }
        #if canImport(UIKit)
        .onReceive(NotificationCenter.default.publisher(
            for: UIResponder.keyboardWillShowNotification)) { _ in
            keyboardVisible = true
        }
        .onReceive(NotificationCenter.default.publisher(
            for: UIResponder.keyboardDidHideNotification)) { _ in
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) { keyboardVisible = false }
        }
        #endif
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
                showToast("已保存 \(count) 件包裹")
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
                    .allowsHitTesting(false)
                    .padding(.top, 8)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(reduceMotion ? nil : .pickupSpring, value: importToast)
        .overlay {
            if showingSplash && !reduceMotion {
                SplashView { dismissSplash() }
                    // 只淡出不缩放：带缩放的长淡出会让开屏图标/标题
                    // 半透明残影叠在首页空状态上形成鬼影。
                    .transition(.opacity)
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
        .sheet(item: $pendingUpdate, onDismiss: {
            // 「稍后更新」/划掉/已跳转下载都暂缓该版本 24 小时
            if let build = lastShownUpdateBuild {
                UpdateChecker.snooze(build: build)
            }
        }) { info in
            UpdatePromptView(info: info)
                .onAppear { lastShownUpdateBuild = info.build }
        }
        .fullScreenCover(isPresented: $showingOnboarding) {
            OnboardingView { showingOnboarding = false }
        }
        // 圣诞彩蛋：祝福卡 overlay，不与开屏/导入/更新/引导叠加
        .overlay {
            if showingChristmasEgg {
                ChristmasEggCard(
                    pendingCount: codes.filter { !$0.isPickedUp }.count
                ) {
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) {
                        showingChristmasEgg = false
                    }
                }
                .transition(.opacity)
                .zIndex(2)
            }
        }
        .task {
            await maybeShowChristmasEgg()
        }
        .task {
            // 首次启动：开屏结束且无其他 sheet 时再弹配置引导，
            // 不在用户已开始操作/导入确认时突然覆盖。
            guard !Onboarding.hasSeen else { return }
            for _ in 0..<40 where showingSplash || importReview != nil {
                try? await Task.sleep(for: .milliseconds(150))
            }
            if !Onboarding.hasSeen && importReview == nil {
                showingOnboarding = true
            }
        }
        // 数据变化统一同步：超时提醒重排 + 小组件快照 + 灵动岛。
        .onChangeCompat(of: store.persistedRevision) { _ in
            if store.readyToSync { ReminderService.sync(codes: codes) }
            StarPrompt.record(total: codes.count,
                              picked: codes.filter(\.isPickedUp).count)
            Task { await maybeShowStarPrompt() }
        }
        .alert("用得顺手吗？", isPresented: $showingStarPrompt) {
            Button("去点星标") {
                StarPrompt.finish()
                openURL(StarPrompt.repoURL)
            }
            Button("稍后再说") { StarPrompt.snooze() }
            Button("不再提示", role: .cancel) { StarPrompt.finish() }
        } message: {
            Text("取件通是开源免费的。如果它帮你省了翻短信的时间，可以去 GitHub 点个 Star 支持一下。")
        }
        .task {
            applyWidgetPickedQueue()
            if store.readyToSync { ReminderService.sync(codes: codes) }
            StarPrompt.record(total: codes.count,
                              picked: codes.filter(\.isPickedUp).count)
        }
        // 保持前台时也要跨过时段边界。只等下一个边界，退到后台或改设置时取消。
        .task(id: activeWindow) {
            guard let window = activeWindow else { return }
            while !Task.isCancelled, let boundary = window.nextBoundary(after: Date()) {
                let delay = max(0.1, boundary.timeIntervalSinceNow)
                do { try await Task.sleep(for: .seconds(delay)) } catch { return }
                guard !Task.isCancelled, activeWindow == window else { return }
                if store.readyToSync { ReminderService.sync(codes: store.codes) }
            }
        }
        // 回前台重新核对灵动岛和提醒，即使没有增删取件码。
        .onChangeCompat(of: scenePhase) { phase in
            if phase == .active {
                applyWidgetPickedQueue()
                store.expireTrash()
                if store.readyToSync { ReminderService.sync(codes: codes) }
                // 回前台也自动检测更新（每次都查，不叠弹）
                Task { await checkForUpdateOnLaunch() }
                // 圣诞期间回前台也补弹当天祝福卡（每天只弹一次）
                Task { await maybeShowChristmasEgg() }
            }
        }
    }

    /// 应用小组件「已取」队列（iOS 17+ 交互小组件核销）。
    private func applyWidgetPickedQueue() {
        #if canImport(AppIntents)
        let queued = WidgetShared.peekPickedQueue()
        let ids = Set(queued.compactMap(UUID.init(uuidString:)))
        guard !queued.isEmpty else { return }
        // 先落盘确认再清队列：保存失败时队列保留，下次回前台重试，
        // 不让小组件核销在写盘前被清掉而丢失。
        store.markPickedUp(ids: ids, onSaved: {
            WidgetShared.clearPickedQueue(ids: Set(queued))
        })
        #endif
    }

    private func checkForUpdateOnLaunch() async {
        // 首次启动先看配置引导，更新弹窗下次冷启动再说，不叠弹
        #if PICKUP_BETA
        return
        #else
        guard Onboarding.hasSeen, pendingUpdate == nil, importReview == nil, !showingSplash else { return }
        // 自动检查节流：30 分钟内只查一次，避免频繁打开打爆 GitHub 限额；
        // 关于页手动检查不受节流限制。
        guard UpdateChecker.claimAutoCheck() else { return }
        guard case .updateAvailable(let info) = await UpdateChecker.check() else { return }
        // 「稍后更新」暂缓 24 小时；更新的版本立即弹。关于页手动检查不受此限
        guard UpdateChecker.shouldPrompt(build: info.build) else { return }
        pendingUpdate = info
        #endif
    }

    /// 圣诞彩蛋：12月24–26日每天弹一次祝福卡。
    /// 等开屏/导入确认/更新弹窗/配置引导都结束再弹，
    /// 等不到就放弃本次，下次进前台再试，绝不叠加。
    @MainActor
    private func maybeShowChristmasEgg() async {
        guard ChristmasEgg.shouldShowToday(), !showingChristmasEgg else { return }
        for _ in 0..<60 {
            if !showingSplash && importReview == nil
                && pendingUpdate == nil && !showingOnboarding {
                guard ChristmasEgg.shouldShowToday() else { return }
                ChristmasEgg.markShown()
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.3)) {
                    showingChristmasEgg = true
                }
                return
            }
            try? await Task.sleep(for: .milliseconds(500))
        }
    }

    /// 满意弹窗：成功导入/取件后才考虑，等开屏、导入核对、更新弹窗、
    /// 圣诞彩蛋、配置引导都结束再弹，不叠弹；等不到就放弃本次。
    @MainActor
    private func maybeShowStarPrompt() async {
        guard StarPrompt.shouldShow(), !showingStarPrompt else { return }
        for _ in 0..<40 {
            if !showingSplash && importReview == nil && pendingUpdate == nil
                && !showingOnboarding && !showingChristmasEgg
                && store.storageWarning == nil {
                guard StarPrompt.shouldShow() else { return }
                StarPrompt.markShown()
                showingStarPrompt = true
                return
            }
            try? await Task.sleep(for: .milliseconds(500))
        }
    }

    private func dismissSplash() {
        guard showingSplash else { return }
        withAnimation(.easeOut(duration: 0.28)) {
            showingSplash = false
        }
    }

    @MainActor
    private func handleImportURL(_ url: URL) async {
        let parsedURL = await AutoImport.parseImportURLWithFallback(url)
        guard let result = parsedURL else { return }
        showingSplash = false
        selection = 0
        guard !result.parsed.isEmpty else {
            showToast("没识别到取件码")
            return
        }
        // URL 链接可被任意 App/网页触发，一律先核对再入库，不静默灌码。
        let candidates = AutoImport.reviewCandidates(result.parsed, existing: codes, includeUpdates: true)
        guard !candidates.isEmpty else {
            showToast("取件码已在列表中")
            return
        }
        importReview = ImportBatch(items: candidates, source: result.rawText)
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
