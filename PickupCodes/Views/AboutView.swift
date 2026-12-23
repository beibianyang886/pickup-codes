import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// 独立「关于」页，样式参考 Facet 关于页：
/// 大标题「关于」、白色大圆角分组卡、卡内图标 + 名称 + 副标题、
/// 分隔线行、蓝色链接行、底部居中灰色 Version / Developed / ©。
/// 仓库跳转与更新检测从平台取件页底部迁到这里。
/// 仓库为 Private，未登录请求 GitHub API 会 404，
/// 此时如实提示并引导打开 Releases 页登录查看。
struct AboutView: View {
    @Environment(\.openURL) private var openURL
    @EnvironmentObject private var store: PickupStore
    private var codes: [PickupCode] { store.codes }
    @AppStorage(ReminderService.enabledKey)
    private var reminderEnabled = true
    @AppStorage("privacy.exportSMS") private var exportSMS = true
    @State private var ruleSummary = ""
    @State private var importPreview: BackupService.BackupFile?
    @State private var confirmLegacy = false
    @State private var exportDocument: BackupDocument?
    @State private var exportCount = 0
    @State private var backupBusy = false
    @State private var showingExporter = false
    @State private var showingImporter = false
    @State private var backupMessage = ""
    @State private var qqCopied = false
    @State private var emailCopied = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared = false
    @State private var checking = false
    @State private var statusMessage = ""
    @State private var hasUpdate = false
    /// 手动检查到的新版（弹窗展示更新内容，不受「只弹一次」限制）
    @State private var pendingUpdate: UpdateInfo?
    @State private var showingOnboarding = false
    /// 圣诞彩蛋预览：连点底部版本号 5 次触发
    @State private var versionTapCount = 0
    @State private var showingChristmasEgg = false
    @ObservedObject private var theme = ThemeStore.shared

    private var version: String { UpdateChecker.currentVersion }
    private var build: String { UpdateChecker.currentBuildString }

    var body: some View {
        NavigationStack {
            ZStack {
                AppBackground()
                ScrollView {
                    VStack(spacing: 20) {
                        headerCard
                            .entrance(appeared, index: 0, reduceMotion: reduceMotion)
                        settingsCard
                            .entrance(appeared, index: 1, reduceMotion: reduceMotion)
                        systemCard
                            .entrance(appeared, index: 2, reduceMotion: reduceMotion)
                        noteCard
                            .entrance(appeared, index: 3, reduceMotion: reduceMotion)
                        feedbackCard
                            .entrance(appeared, index: 4, reduceMotion: reduceMotion)
                        footer
                            .entrance(appeared, index: 5, reduceMotion: reduceMotion)
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 16)
                    .animation(reduceMotion ? nil : .pickupSpring, value: statusMessage)
                    .animation(reduceMotion ? nil : .pickupSpring, value: hasUpdate)
                }
                .scrollEdgeFade()
            }
            .navigationTitle("关于")
            .onAppear {
                if reduceMotion {
                    appeared = true
                } else {
                    withAnimation(.spring(response: 0.55, dampingFraction: 0.82)) {
                        appeared = true
                    }
                }
            }
            .onDisappear { appeared = false }
            .sheet(item: $pendingUpdate) { info in
                UpdatePromptView(info: info)
            }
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
            .fullScreenCover(isPresented: $showingOnboarding) {
                OnboardingView { showingOnboarding = false }
            }
            .confirmationDialog("导入 \(importPreview?.items.count ?? 0) 条备份记录",
                                isPresented: Binding(get: { importPreview != nil }, set: { if !$0 { importPreview = nil } }),
                                titleVisibility: .visible, presenting: importPreview) { backup in
                Button("合并去重") { mergeBackup(backup, keepConflicts: false) }
                Button("保留同码同站的不同记录") { mergeBackup(backup, keepConflicts: true) }
            } message: { _ in
                Text("两种方式都不会覆盖已有记录或最近删除的同一 UUID。合并去重还会跳过与已有记录同码、同站、同秒的条目。")
            }
            .confirmationDialog("重新检查旧版数据库？", isPresented: $confirmLegacy, titleVisibility: .visible) {
                Button("合并旧记录") {
                    let count = store.mergeLegacy()
                    backupMessage = count > 0 ? "已合并 \(count) 条旧记录" : "未发现可新增的旧记录。"
                }
            }
            .fileExporter(isPresented: $showingExporter,
                          document: exportDocument,
                          contentType: .json,
                          defaultFilename: BackupService.exportFilename) { result in
                exportDocument = nil
                switch result {
                case .success:
                    backupMessage = "已导出 \(exportCount) 条取件码。"
                case .failure:
                    backupMessage = "导出失败或已取消。"
                }
            }
            .fileImporter(isPresented: $showingImporter,
                          allowedContentTypes: [.json]) { result in
                importBackup(result)
            }
        }
    }

    // MARK: - 顶部卡：图标 + 名称 + 副标题 / GitHub / 检查更新

    private var headerCard: some View {
        VStack(spacing: 0) {
            HStack(spacing: 16) {
                // 玻璃圆徽：与开屏、空状态同一视觉语言
                ZStack {
                    Image(systemName: "shippingbox.fill")
                        .font(.system(size: 34, weight: .medium))
                        .foregroundStyle(AppPalette.accent.opacity(0.78))
                    Image(systemName: "qrcode")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(AppPalette.accent)
                        .padding(4)
                        .glassCard(cornerRadius: 8)
                        .offset(x: 28, y: 22)
                }
                .frame(width: 64, height: 64)
                .background(AppPalette.badge,
                            in: RoundedRectangle(cornerRadius: 16, style: .continuous))

                VStack(alignment: .leading, spacing: 4) {
                    Text("取件通")
                        .font(.title3.weight(.bold))
                    Text("各平台取件码，一处集合")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(.bottom, 16)

            Divider()

            // 源码：灰色圆角方块 </> 图标 + 名称/副标题，跳 GitHub 仓库
            Button {
                openURL(UpdateChecker.repoURL)
            } label: {
                HStack(spacing: 14) {
                    Image(systemName: "chevron.left.forwardslash.chevron.right")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(.primary)
                        .frame(width: 48, height: 48)
                        .background(Color.gray.opacity(0.14),
                                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    VStack(alignment: .leading, spacing: 3) {
                        Text("源码")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(.primary)
                        Text("GitHub 开源项目")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: "arrow.up.forward")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
                .padding(.vertical, 14)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressableScaleButtonStyle())
            .accessibilityLabel("源码，GitHub 开源项目")

            Divider()

            // 检查更新行
            Button {
                Task { await checkUpdate() }
            } label: {
                HStack(spacing: 14) {
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(AppPalette.accent)
                        .frame(width: 28)
                    Text("检查更新")
                        .font(.body.weight(.medium))
                        .foregroundStyle(AppPalette.accent)
                    Spacer()
                    if checking {
                        ProgressView()
                    } else {
                        Text("build-\(build)")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 14)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressableScaleButtonStyle())
            .disabled(checking)

            if !statusMessage.isEmpty {
                Text(statusMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.bottom, hasUpdate ? 10 : 14)
                    .transition(.opacity)
            }

            if hasUpdate {
                Button {
                    openURL(UpdateChecker.releasesURL)
                } label: {
                    Label("去下载新版", systemImage: "arrow.down.circle")
                        .frame(maxWidth: .infinity)
                }
                .glassButton(prominent: true)
                .padding(.bottom, 14)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 20)
        .glassCard(cornerRadius: 28)
    }


    // MARK: - 设置卡：超时提醒 / 灵动岛 / 备份

    private var settingsCard: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                Image(systemName: "bell.badge")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(AppPalette.accent)
                    .frame(width: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text("超时提醒与灵动岛")
                        .font(.body.weight(.medium))
                    Text("待取满 24 / 48 小时推送；灵动岛需 iOS 16.1+")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Toggle("", isOn: $reminderEnabled)
                    .labelsHidden()
                    .accessibilityLabel("超时提醒与灵动岛")
                    .tint(AppPalette.accent)
                    .onChangeCompat(of: reminderEnabled) { _ in
                        if store.readyToSync { ReminderService.sync(codes: codes) }
                    }
            }
            .padding(.vertical, 14)

            Divider()

            NavigationLink { StationAliasView() } label: {
                settingsRow(icon: "building.2", title: "驿站别名", value: "合并同一网点")
            }
            .buttonStyle(PressableScaleButtonStyle())
            Divider()
            NavigationLink { ReminderSettingsView() } label: {
                settingsRow(icon: "clock", title: "提醒与隐私", value: "时段、合并与原文")
            }
            .buttonStyle(PressableScaleButtonStyle())
            Divider()

            NavigationLink { AISettingsView() } label: {
                settingsRow(icon: "sparkles", title: "AI 增强解析",
                            value: AIParser.onDeviceAvailable ? "本机可用" : (AIParser.cloudEnabled ? "云端已开" : (AIParser.freeProxyConfigured && AIParser.freeProxyEnabled ? "免费体验已开" : "未开启")))
            }
            .buttonStyle(PressableScaleButtonStyle())
            Divider()

            NavigationLink { CustomRulesView() } label: {
                settingsRow(icon: "text.magnifyingglass", title: "自定义识别规则",
                            value: ruleSummary)
                    .onAppear {
                        let rules = CustomRules.rules.count
                        let blocked = CustomRules.blocklist.count
                        ruleSummary = rules + blocked == 0 ? "未设置" : "\(rules) 条规则 · \(blocked) 个屏蔽词"
                    }
            }
            .buttonStyle(PressableScaleButtonStyle())
            Divider()

            HStack(spacing: 14) {
                Image(systemName: "rectangle.on.rectangle")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(AppPalette.accent)
                    .frame(width: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text("桌面小组件数据")
                        .font(.body.weight(.medium))
                    Text(widgetDiagnostic)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(.vertical, 14)

            Divider()

            NavigationLink {
                ThemeView()
            } label: {
                settingsRow(icon: "paintpalette",
                            title: "软件主题",
                            value: theme.isCustom ? "自定义" : "默认")
            }
            .buttonStyle(PressableScaleButtonStyle())

            Divider()

            Button {
                showingOnboarding = true
            } label: {
                settingsRow(icon: "photo.on.rectangle.angled",
                            title: "配置教程",
                            value: "短信自动导入")
            }
            .buttonStyle(PressableScaleButtonStyle())

            Divider()

            Button {
                prepareExport()
            } label: {
                settingsRow(icon: "square.and.arrow.up",
                            title: "导出备份（JSON）",
                            value: "\(codes.count) 条")
            }
            .buttonStyle(PressableScaleButtonStyle())
            .disabled(codes.isEmpty || backupBusy)

            Divider()

            Button {
                showingImporter = true
            } label: {
                settingsRow(icon: "square.and.arrow.down",
                            title: "导入备份",
                            value: "合并去重")
            }
            .buttonStyle(PressableScaleButtonStyle())

            .disabled(backupBusy)

            Divider()
            NavigationLink { RecentlyDeletedView() } label: {
                settingsRow(icon: "trash", title: "最近删除", value: "\(store.deleted.count) 条")
            }
            .buttonStyle(PressableScaleButtonStyle())
            Divider()
            Button { confirmLegacy = true } label: {
                settingsRow(icon: "arrow.clockwise", title: "重试旧版迁移", value: "只读合并")
            }
            .buttonStyle(PressableScaleButtonStyle())
            if backupBusy { ProgressView() }
            if !backupMessage.isEmpty {
                Text(backupMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.bottom, 14)
                    .transition(.opacity)
            }
        }
        .padding(.horizontal, 20)
        .glassCard(cornerRadius: 28)
        .animation(reduceMotion ? nil : .pickupSpring, value: backupMessage)
    }

    /// 小组件快照诊断：回读 App Group 快照与实际待取数对比，
    /// 不一致多半是签名时 App Group entitlement 被剥离/未注册。
    private var widgetDiagnostic: String {
        // 先查真实权限：无 App Group 时 suite 回读也会成功（私有容器），
        // 只比数量会误报「已同步」而小组件仍读不到。
        guard WidgetShared.isAppGroupAvailable else {
            return "未获得 App Group 权限（\(WidgetShared.appGroupID)），签名时请保留 entitlements"
        }
        let snapshot = WidgetSnapshot.load()
        let pending = codes.filter { !$0.isPickedUp }.count
        if snapshot.pendingCount == pending {
            return "已同步待取 \(pending) 个"
        }
        return "快照待取 \(snapshot.pendingCount) 个 / 实际 \(pending) 个，"
            + "签名时请保留 App Group（\(WidgetShared.appGroupID)）"
    }

    private func settingsRow(icon: String, title: String,
                             value: String) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(AppPalette.accent)
                .frame(width: 28)
            Text(title)
                .font(.body.weight(.medium))
                .foregroundStyle(AppPalette.accent)
            Spacer()
            Text(value)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .padding(.vertical, 14)
        .contentShape(Rectangle())
    }

    private func prepareExport() {
        let snapshot = codes
        let includeRaw = exportSMS
        backupBusy = true
        backupMessage = ""
        Task { @MainActor in
            defer { backupBusy = false }
            let data = await Task.detached(priority: .userInitiated) {
                BackupService.exportData(codes: snapshot, includeRawText: includeRaw)
            }.value
            guard let data else {
                backupMessage = "生成备份失败，请稍后重试。"
                return
            }
            exportDocument = BackupDocument(data: data)
            exportCount = snapshot.count
            showingExporter = true
        }
    }

    private func importBackup(_ result: Result<URL, Error>) {
        guard case .success(let url) = result else {
            backupMessage = "导入已取消。"
            return
        }
        backupBusy = true
        backupMessage = ""
        Task { @MainActor in
            defer { backupBusy = false }
            let backup = await Task.detached(priority: .userInitiated) { () -> BackupService.BackupFile? in
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                guard let data = try? Data(contentsOf: url) else { return nil }
                return BackupService.decode(data)
            }.value
            guard let backup else {
                backupMessage = "文件无法读取或备份格式不受支持。"
                return
            }
            importPreview = backup
        }
    }

    private func mergeBackup(_ backup: BackupService.BackupFile, keepConflicts: Bool) {
        let items = BackupService.newRecords(from: backup, existing: store.allRecords, keepConflicts: keepConflicts)
        guard !items.isEmpty else { backupMessage = "没有可新增的记录。"; return }
        backupBusy = true
        store.insert(contentsOf: items, onSaved: {
            backupBusy = false
            backupMessage = "新增 \(items.count) 条，跳过重复或无效记录 \(backup.items.count - items.count) 条。"
        }, onFailed: {
            backupBusy = false
            backupMessage = "尚未保存到本机，请在存储提醒中重试保存。"
        })
    }

    // MARK: - 系统卡

    private var systemCard: some View {
        VStack(spacing: 0) {
            infoRow(title: "支持的系统", value: "iOS 16.0+")
            Divider()
            infoRow(title: "iOS", value: UIDevice.current.systemVersion)
        }
        .padding(.horizontal, 20)
        .glassCard(cornerRadius: 28)
    }

    private func infoRow(title: String, value: String) -> some View {
        HStack {
            Text(title)
                .font(.body)
            Spacer()
            Text(value)
                .font(.body)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 16)
    }

    // MARK: - 说明卡

    private var noteCard: some View {
        Text("取件记录保存在本机。主动启用云端 AI 后，未能在本机识别的取件短信可能发送到你设置的接口；开启免费体验 AI 解析后，脱敏后的短信片段会经开发者服务器转发到第三方 AI 服务，服务器不保存短信内容。两者默认关闭、可随时关。截图仅在本机识别。平台取件通过各平台 App 的公开 scheme 跳转，京东、抖音暂无取件码直达页，跳到订单 /「我的」页后手动查找。桌面小组件与灵动岛需 App Group（\(WidgetShared.appGroupID)）权限，签名时请保留 entitlements。装在 LiveContainer 容器里时，系统识别不到本 App 的快捷指令动作与小组件，这是容器限制；容器内可用复制短信打开软件自动识别或截图导入，想要锁屏自动导入请正常签名安装。")
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .lineSpacing(4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)
            .glassCard(cornerRadius: 28)
    }

    // MARK: - 意见反馈卡

    private var feedbackCard: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                Image(systemName: "envelope")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(AppPalette.accent)
                    .frame(width: 28)
                Text("意见反馈")
                    .font(.body.weight(.semibold))
                Spacer()
            }
            .padding(.vertical, 14)

            Divider()

            Button {
                let subject = "取件通反馈"
                    .addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed)
                    ?? ""
                if let url = URL(string: "mailto:beibianyang886@gmail.com?subject=\(subject)") {
                    openURL(url) { accepted in
                        if !accepted {
                            UIPasteboard.general.string = "beibianyang886@gmail.com"
                            emailCopied = true
                            Task {
                                try? await Task.sleep(for: .seconds(2))
                                emailCopied = false
                            }
                        }
                    }
                }
            } label: {
                HStack(spacing: 14) {
                    Image(systemName: "envelope.fill")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(AppPalette.accent)
                        .frame(width: 28)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(emailCopied ? "已复制邮箱地址" : "Bug 反馈邮箱")
                            .font(.body.weight(.medium))
                            .foregroundStyle(AppPalette.accent)
                        Text("beibianyang886@gmail.com")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: "arrow.up.forward")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
                .padding(.vertical, 14)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressableScaleButtonStyle())

            Divider()

            Button {
                // 跳转 QQ 聊天（需对方开启临时会话）；打不开则复制号码兜底
                if let url = URL(string: "mqq://im/chat?chat_type=wpa&uin=3620633604&version=1&src_type=web") {
                    openURL(url) { accepted in
                        if !accepted {
                            UIPasteboard.general.string = "3620633604"
                            qqCopied = true
                            Task {
                                try? await Task.sleep(for: .seconds(2))
                                qqCopied = false
                            }
                        }
                    }
                }
            } label: {
                HStack(spacing: 14) {
                    Image(systemName: "bubble.left.and.bubble.right")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(AppPalette.accent)
                        .frame(width: 28)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("QQ")
                            .font(.body.weight(.medium))
                            .foregroundStyle(AppPalette.accent)
                        Text("3620633604")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(qqCopied ? "已复制" : "点击跳转")
                        .font(.subheadline)
                        .foregroundStyle(qqCopied ? AppPalette.accent : .secondary)
                }
                .padding(.vertical, 14)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressableScaleButtonStyle())

            Divider()

            Button {
                if let url = URL(string: "http://www.coolapk.com/u/23088234") {
                    openURL(url)
                }
            } label: {
                HStack(spacing: 14) {
                    Image(systemName: "person.crop.circle")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(AppPalette.accent)
                        .frame(width: 28)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("酷安")
                            .font(.body.weight(.medium))
                            .foregroundStyle(AppPalette.accent)
                        Text("coolapk.com/u/23088234")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text("点击跳转")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 14)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressableScaleButtonStyle())

            Divider()

            Text("感谢每一位支持取件通的用户 ❤️")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.vertical, 14)
        }
        .padding(.horizontal, 20)
        .glassCard(cornerRadius: 28)
        .animation(reduceMotion ? nil : .pickupSpring, value: qqCopied)
    }

    // MARK: - 底部居中灰字

    private var footer: some View {
        VStack(spacing: 6) {
            Text("Version: \(version) (build-\(build))")
            Text("Developed by Chris")
            Text("© 2026 Chris. All rights reserved.")
        }
        .font(.footnote)
        .foregroundStyle(.tertiary)
        .multilineTextAlignment(.center)
        .padding(.top, 8)
        .padding(.bottom, 24)
        .contentShape(Rectangle())
        .onTapGesture {
            // 彩蛋预览入口：连点版本号 5 次弹圣诞祝福卡，
            // 不用等 12月24日；预览不消耗当天正式弹卡次数。
            versionTapCount += 1
            if versionTapCount >= 5 {
                versionTapCount = 0
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.3)) {
                    showingChristmasEgg = true
                }
            }
        }
    }

    // MARK: - 更新检测

    private func checkUpdate() async {
        checking = true
        hasUpdate = false
        defer { checking = false }

        switch await UpdateChecker.check() {
        case .updateAvailable(let info):
            hasUpdate = true
            statusMessage = "有新版 \(info.tag)（当前 build-\(UpdateChecker.currentBuild)），下载后重新签名安装。"
            // 手动检查直接弹窗展示版本与更新内容，不受「只弹一次」限制
            pendingUpdate = info
        case .upToDate(let tag):
            statusMessage = "已是最新版（\(tag)）。"
        case .privateOrNotFound:
            statusMessage = "没有找到公开的发布版本，可点「源码」查看 Releases。"
        case .rateLimited:
            statusMessage = "GitHub 暂时限制了访问，请稍后再试。"
        case .failed:
            statusMessage = "无法获取有效版本信息，请稍后重试或点「源码」查看 Releases。"
        }
    }
}

/// 关于页卡片错峰入场：缩放 + 上浮 + 淡入，尊重减弱动态效果。
private extension View {
    func entrance(_ appeared: Bool, index: Int, reduceMotion: Bool) -> some View {
        self
            .opacity(appeared ? 1 : 0)
            .scaleEffect(appeared || reduceMotion ? 1 : 0.96)
            .offset(y: appeared || reduceMotion ? 0 : 18)
            .animation(reduceMotion ? nil
                       : .spring(response: 0.55, dampingFraction: 0.82)
                           .delay(Double(index) * 0.07),
                       value: appeared)
    }
}

/// fileExporter 用的 JSON 文档包装。
struct BackupDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    var data: Data

    init(data: Data) { self.data = data }

    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
