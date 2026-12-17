import SwiftUI
import UIKit

struct PickupCodeListView: View {
    @EnvironmentObject private var store: PickupStore
    private var codes: [PickupCode] { store.codes }

    @State private var showingAdd = false
    @State private var clipboardCandidates: [ParsedPickup] = []
    @State private var clipboardRawText = ""
    @State private var feedbackTrigger = 0
    /// 多选模式：勾选集合以取件码 uuid 为键，列表增删不串位
    @State private var isSelecting = false
    @State private var selectedIDs: Set<UUID> = []
    @State private var showingBatchDeleteConfirm = false
    /// 待确认删除的目标集合（多选删除与「删除全部」共用确认弹窗）
    @State private var deleteTargetIDs: Set<UUID> = []
    @State private var selectionFeedback = 0
    /// 搜索与筛选
    @State private var searchText = ""
    @FocusState private var searchFocused: Bool
    @State private var statusFilter: StatusFilter = .all
    @State private var platformFilter: PickupPlatform?
    /// 已取归档区默认折叠
    @State private var doneExpanded = false

    enum StatusFilter: String, CaseIterable {
        case all = "全部"
        case pending = "待取"
        case done = "已取"
    }

    /// 首页操作整合菜单：右上角只有一个圆形「…」玻璃按钮，
    /// 点击后菜单以液态玻璃形变展开（iOS 26 系统 Menu morph）。
    /// 添加取件码也收进菜单，不再外露蓝色圆形加号；
    /// 选择 / 全选 / 标记已取 / 删除同样在这里，
    /// 菜单项按当前上下文启停。列表为空时菜单仍可打开添加。
    private var actionsMenu: some View {
        Menu {
            Button {
                showingAdd = true
            } label: {
                Label("添加取件码", systemImage: "plus")
            }
            Divider()
            if isSelecting {
                Button {
                    toggleSelecting()
                } label: {
                    Label("完成选择", systemImage: "checkmark.circle")
                }
                Button {
                    toggleSelectAll()
                } label: {
                    Label(allSelected ? "取消全选" : "全选",
                          systemImage: allSelected
                              ? "circle.dashed" : "checkmark.circle.fill")
                }
                Divider()
                Button {
                    batchMarkPickedUp()
                } label: {
                    Label("标记已取（\(selectedItems.filter { !$0.isPickedUp }.count)）",
                          systemImage: "checkmark.circle")
                }
                .disabled(!selectedItems.contains { !$0.isPickedUp })
                Button(role: .destructive) {
                    requestDelete(selectedIDs)
                } label: {
                    Label("删除（\(selectedIDs.count)）", systemImage: "trash")
                }
                .disabled(selectedIDs.isEmpty)
            } else {
                Button {
                    toggleSelecting()
                } label: {
                    Label("选择", systemImage: "checkmark.circle")
                }
                .disabled(codes.isEmpty)
                Button {
                    selectAll()
                } label: {
                    Label("全选", systemImage: "checkmark.circle.fill")
                }
                .disabled(codes.isEmpty)
                Divider()
                Button {
                    markAllPickedUp()
                } label: {
                    Label("全部标记已取", systemImage: "checkmark.circle")
                }
                .disabled(pending.isEmpty)
                Button(role: .destructive) {
                    requestDelete(Set(codes.map(\.uuid)))
                } label: {
                    Label("删除全部", systemImage: "trash")
                }
                .disabled(codes.isEmpty)
            }
        } label: {
            Image(systemName: "ellipsis")
        }
        .menuIndicator(.hidden)
        // 不自加玻璃：iOS 26 工具栏自动给 Menu 套玻璃圆并
        // morph 展开菜单；自加 glassCircle 会与系统形变叠加鬼畜。
        .accessibilityLabel("更多操作")
    }

    private var pending: [PickupCode] { codes.filter { !$0.isPickedUp } }
    private var done: [PickupCode] { codes.filter { $0.isPickedUp } }

    /// 搜索（码/驿站/快递/平台/备注）+ 平台筛选后的集合
    private var filtered: [PickupCode] {
        // query 只算一次（旧版在 filter 闭包里逐条 trimming，
        // 搜索输入每敲一字就对全表重复做无用功）
        let query = searchText.trimmingCharacters(in: .whitespaces)
        return codes.filter { item in
            if let platformFilter, item.platform != platformFilter {
                return false
            }
            guard !query.isEmpty else { return true }
            return [item.code, item.station, item.carrier,
                    item.platform.rawValue, item.note]
                .contains { $0.localizedCaseInsensitiveContains(query) }
        }
    }
    /// 列表动画触发键：哈希代替 codes.map(\.uuid) 数组分配，
    /// 每次渲染不再为动画值新建数组。
    private var codesHash: Int {
        var hasher = Hasher()
        for item in codes {
            hasher.combine(item.uuid)
            hasher.combine(item.isPickedUp)
        }
        return hasher.finalize()
    }
    /// 待取分组：有驿站名按驿站分；驿站为空时用平台名
    /// （京东/抖音/拼多多/淘宝/菜鸟）；既无驿站（含快递柜）
    /// 又无平台的统称「短信」并放最后。永不出现「未标注」。
    /// 组内保持时间倒序，组按最新一条排序。
    struct StationGroup: Identifiable {
        var id: String { station }
        let station: String
        let items: [PickupCode]
    }
    private func pendingGroups(from pendingItems: [PickupCode]) -> [StationGroup] {
        let grouped = Dictionary(grouping: pendingItems) { item -> String in
            let station = item.station
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !station.isEmpty { return station }
            switch item.platform {
            case .sms, .other:
                return "短信"
            default:
                return item.platform.rawValue
            }
        }
        return grouped.map { StationGroup(station: $0.key, items: $0.value) }
            .sorted {
                if $0.station == "短信" { return false }
                if $1.station == "短信" { return true }
                return ($0.items.first?.createdAt ?? .distantPast)
                    > ($1.items.first?.createdAt ?? .distantPast)
            }
    }
    private var isFiltering: Bool {
        !searchText.isEmpty || statusFilter != .all || platformFilter != nil
    }

    private var selectedItems: [PickupCode] {
        codes.filter { selectedIDs.contains($0.uuid) }
    }
    private var allSelected: Bool {
        !codes.isEmpty && selectedIDs.count == codes.count
    }

    var body: some View {
        // 派生集合每帧只算一次：旧版 body 里 filteredPending/
        // filteredDone/pendingGroups/pending 被反复求值，
        // 每次渲染把过滤+分组跑五六遍。
        let filteredItems = filtered
        let groups = statusFilter == .done ? []
            : pendingGroups(from: filteredItems.filter { !$0.isPickedUp })
        let doneItems = statusFilter == .pending ? []
            : filteredItems.filter { $0.isPickedUp }
        let hasPendingFiltered = !groups.isEmpty
        return NavigationStack {
            ZStack {
                AppBackground()
                VStack(spacing: 0) {
                    // 大标题 + 搜索 + 分类 chips 固定在顶部，不随列表滚动；
                    // 实底与 App 背景顶部同色无缝融合，无阴影无分割线，
                    // 列表在其下方滚动被自然盖住，不用渐变遮罩吃字。
                    // 标题不用系统 navigationTitle 大标题：固定栏不在
                    // List 滚动容器内，系统大标题收起动画与固定栏错位，
                    // 滚动时大标题会缩进固定栏压住搜索框、与导航栏
                    // 小标题叠出双标题鬼影。改页面内固定大标题一种形态，
                    // 导航栏只留右上角「…」菜单，滚动全程不重叠。
                    VStack(spacing: 10) {
                        Text(isSelecting ? "已选 \(selectedIDs.count) 项" : "取件码")
                            .font(.largeTitle.bold())
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 20)
                            .animation(.pickupSpring, value: isSelecting)
                            .animation(.pickupSpring, value: selectedIDs.count)
                        if !codes.isEmpty {
                            searchBar
                            filterChips
                        }
                    }
                    .padding(.top, 6)
                    .padding(.bottom, 10)
                    .background(AppPalette.backgroundTop)
                List {
                    if !clipboardCandidates.isEmpty {
                        Section {
                            clipboardCard
                                .listRowBackground(Color.clear)
                                .listRowSeparator(.hidden)
                                .listRowInsets(EdgeInsets(top: 5, leading: 16,
                                                          bottom: 5, trailing: 16))
                        }
                        .transition(.move(edge: .top).combined(with: .opacity))
                    }

                    if codes.isEmpty {
                        Section {
                            emptyState
                                .listRowBackground(Color.clear)
                                .listRowSeparator(.hidden)
                        }
                    } else if !hasPendingFiltered && doneItems.isEmpty {
                        Section {
                            VStack(spacing: 8) {
                                Image(systemName: "magnifyingglass")
                                    .font(.title2)
                                    .foregroundStyle(.secondary)
                                Text("没有符合条件的取件码")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 36)
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                        }
                    }

                    // 待取按驿站分组，去一趟同站一次取完
                    ForEach(groups) { group in
                        Section {
                            ForEach(group.items) { item in
                                codeRow(item, leadingTitle: "已取",
                                        leadingIcon: "checkmark.circle",
                                        leadingTint: Color(red: 0.35, green: 0.55, blue: 0.43)) {
                                    markPickedUp(item)
                                }
                            }
                        } header: {
                            HStack(spacing: 6) {
                                Image(systemName: group.station == "短信"
                                      ? "message" : "building.2")
                                Text("\(group.station)（\(group.items.count)）")
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        }
                    }

                    // 已取归档：默认折叠，筛选/搜索时自动展开
                    if !doneItems.isEmpty {
                        Section {
                            if doneExpanded || isFiltering {
                                ForEach(doneItems) { item in
                                    codeRow(item, leadingTitle: "恢复",
                                            leadingIcon: "arrow.uturn.backward",
                                            leadingTint: AppPalette.accent) {
                                        withAnimation(.pickupSpring) {
                                            store.setPickedUp(id: item.uuid,
                                                              pickedUp: false)
                                        }
                                        feedbackTrigger += 1
                                    }
                                }
                            }
                        } header: {
                            Button {
                                withAnimation(.pickupSpring) {
                                    doneExpanded.toggle()
                                }
                                selectionFeedback += 1
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: "archivebox")
                                    Text("已取件（\(doneItems.count)）")
                                    Image(systemName: (doneExpanded || isFiltering)
                                          ? "chevron.down" : "chevron.right")
                                        .font(.caption2.weight(.bold))
                                }
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .scrollContentBackground(.hidden)
                .animation(.pickupSpring, value: codesHash)
                .animation(.pickupSpring, value: clipboardCandidates.count)
                }
            }
            // 标题已移到页面内固定大标题（见上方固定栏），
            // 导航栏标题留空 + inline，杜绝大/小标题滚动重叠；
            // 导航栏不显示背景与底部分割线，只留「…」菜单。
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar {
                // 右上角只有一个「…」菜单按钮，玻璃圆与 morph
                // 展开全部交给 iOS 26 系统工具栏。
                ToolbarItem(placement: .topBarTrailing) {
                    actionsMenu
                }
            }
            .confirmationDialog("删除 \(deleteTargetIDs.count) 条取件码？",
                                isPresented: $showingBatchDeleteConfirm,
                                titleVisibility: .visible) {
                Button("删除 \(deleteTargetIDs.count) 条", role: .destructive) {
                    batchDelete()
                }
                Button("取消", role: .cancel) {
                    deleteTargetIDs = []
                }
            } message: {
                Text("删除后无法恢复。")
            }
            .sheet(isPresented: $showingAdd) {
                AddPickupCodeView()
                    .presentationDragIndicator(.visible)
            }
            .sensoryFeedbackCompat(.success, trigger: feedbackTrigger)
            .sensoryFeedbackCompat(.selection, trigger: selectionFeedback)
            .onChangeCompat(of: codesHash) { _ in
                // 列表变化后剔除已不存在的勾选，避免计数虚高
                selectedIDs.formIntersection(Set(codes.map(\.uuid)))
            }
            .onAppear(perform: checkClipboard)
            .onReceive(NotificationCenter.default.publisher(
                for: UIApplication.didBecomeActiveNotification)) { _ in
                checkClipboard()
            }
        }
    }

    /// 固定搜索框：与分类 chips 同属顶部固定栏，
    /// 不用系统 searchable（滚动时会被导航栏收起/叠加分割线）。
    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
            TextField("搜索码 / 驿站 / 快递 / 平台", text: $searchText)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .focused($searchFocused)
            if !searchText.isEmpty {
                Button {
                    searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清除搜索")
            }
            if searchFocused {
                Button("取消") {
                    searchText = ""
                    searchFocused = false
                }
                .font(.subheadline)
                .foregroundStyle(AppPalette.accent)
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .glassCard(cornerRadius: 18)
        .padding(.horizontal, 16)
        .animation(.pickupSpring, value: searchFocused)
        .animation(.pickupSpring, value: searchText.isEmpty)
    }

    /// 筛选 chips：状态（全部/待取/已取）+ 平台
    private var filterChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(StatusFilter.allCases, id: \.self) { filter in
                    chip(title: filter.rawValue,
                         selected: statusFilter == filter) {
                        statusFilter = filter
                    }
                }
                Divider().frame(height: 18)
                chip(title: "全部平台", selected: platformFilter == nil) {
                    platformFilter = nil
                }
                ForEach(PickupPlatform.allCases) { platform in
                    chip(title: platform.rawValue,
                         selected: platformFilter == platform) {
                        platformFilter = platformFilter == platform
                            ? nil : platform
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 2)
        }
        .animation(.pickupSpring, value: statusFilter)
        .animation(.pickupSpring, value: platformFilter)
    }

    private func chip(title: String, selected: Bool,
                      action: @escaping () -> Void) -> some View {
        Button {
            withAnimation(.pickupSpring) { action() }
            selectionFeedback += 1
        } label: {
            Text(title)
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .foregroundStyle(selected ? Color.white : Color.primary)
                .background(selected ? AppPalette.accent
                                     : AppPalette.badge,
                            in: Capsule())
        }
        .buttonStyle(.plain)
    }

    /// 精致空状态：玻璃圆徽 + 插画式排版
    private var emptyState: some View {
        VStack(spacing: 18) {
            ZStack {
                Image(systemName: "shippingbox.fill")
                    .font(.system(size: 54, weight: .medium))
                    .foregroundStyle(AppPalette.accent.opacity(0.72))
                Image(systemName: "qrcode")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(AppPalette.accent)
                    .padding(7)
                    .glassCard(cornerRadius: 12)
                    .offset(x: 44, y: 34)
            }
            .frame(width: 132, height: 132)
            .glassCard(cornerRadius: 66)

            VStack(spacing: 6) {
                Text("还没有取件码")
                    .font(.title3.bold())
                Text("粘贴取件短信自动解析，或手动添加\n到驿站大字出示，不用翻短信")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            Button {
                showingAdd = true
            } label: {
                Label("添加取件码", systemImage: "plus.circle.fill")
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
            }
            .glassButton(prominent: true, tint: AppPalette.accent)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 56)
    }

    @ViewBuilder
    private func codeRow(_ item: PickupCode,
                         leadingTitle: String,
                         leadingIcon: String,
                         leadingTint: Color,
                         leadingAction: @escaping () -> Void) -> some View {
        Group {
            if isSelecting {
                // 多选模式：点行勾选/取消，不进详情、不触发滑动操作
                Button {
                    toggleSelection(item)
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: selectedIDs.contains(item.uuid)
                              ? "checkmark.circle.fill" : "circle")
                            .font(.title2)
                            .foregroundStyle(selectedIDs.contains(item.uuid)
                                             ? AppPalette.accent : Color.secondary.opacity(0.5))
                            .symbolReplaceTransition()
                        PickupCodeRow(item: item)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(selectedIDs.contains(item.uuid)
                                    ? "取消选择 \(item.code)" : "选择 \(item.code)")
            } else {
                NavigationLink {
                    PickupCodeDetailView(initialItem: item)
                } label: {
                    PickupCodeRow(item: item)
                }
                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                    Button(role: .destructive) {
                        withAnimation(.pickupSpring) { store.delete(id: item.uuid) }
                        feedbackTrigger += 1
                    } label: {
                        Label("删除", systemImage: "trash")
                    }
                }
                .swipeActions(edge: .leading, allowsFullSwipe: true) {
                    Button {
                        leadingAction()
                    } label: {
                        Label(leadingTitle, systemImage: leadingIcon)
                    }
                    .tint(leadingTint)
                }
            }
        }
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
        .listRowInsets(EdgeInsets(top: 5, leading: 16, bottom: 5, trailing: 16))
        .transition(.asymmetric(
            insertion: .move(edge: .top).combined(with: .opacity),
            removal: .move(edge: .leading).combined(with: .opacity)))
    }

    // MARK: - 多选 / 全选

    private func toggleSelecting() {
        withAnimation(.pickupSpring) {
            isSelecting.toggle()
            if !isSelecting { selectedIDs = [] }
        }
        selectionFeedback += 1
    }

    private func toggleSelection(_ item: PickupCode) {
        withAnimation(.pickupSpring) {
            if selectedIDs.contains(item.uuid) {
                selectedIDs.remove(item.uuid)
            } else {
                selectedIDs.insert(item.uuid)
            }
        }
        selectionFeedback += 1
    }

    private func exitSelecting() {
        withAnimation(.pickupSpring) {
            isSelecting = false
            selectedIDs = []
        }
    }

    private func batchMarkPickedUp() {
        withAnimation(.pickupSpring) {
            store.markPickedUp(ids: selectedIDs)
        }
        feedbackTrigger += 1
        exitSelecting()
    }

    /// 菜单「全选」：直接进入多选并勾选全部
    private func selectAll() {
        withAnimation(.pickupSpring) {
            isSelecting = true
            selectedIDs = Set(codes.map(\.uuid))
        }
        selectionFeedback += 1
    }

    private func toggleSelectAll() {
        withAnimation(.pickupSpring) {
            selectedIDs = allSelected
                ? []
                : Set(codes.map(\.uuid))
        }
        selectionFeedback += 1
    }

    private func markAllPickedUp() {
        withAnimation(.pickupSpring) {
            store.markAllPickedUp()
        }
        feedbackTrigger += 1
    }

    private func requestDelete(_ ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        deleteTargetIDs = ids
        showingBatchDeleteConfirm = true
    }

    private func batchDelete() {
        withAnimation(.pickupSpring) {
            store.delete(ids: deleteTargetIDs)
        }
        deleteTargetIDs = []
        feedbackTrigger += 1
        exitSelecting()
    }

    private func markPickedUp(_ item: PickupCode) {
        withAnimation(.pickupSpring) {
            store.setPickedUp(id: item.uuid, pickedUp: true)
        }
        feedbackTrigger += 1
    }

    /// 自动识别剪贴板：内容没变不重复读（避免粘贴弹窗骚扰），
    /// 预检排除纯链接，已导入/已忽略的按指纹去重，
    /// 识别到取件码时弹富卡片一键导入。
    private func checkClipboard() {
        guard AutoImport.clipboardChangedSinceLastCheck else { return }
        AutoImport.clipboardMightContainPickupText { mightContain in
            AutoImport.markClipboardChecked()
            guard mightContain,
                  let text = UIPasteboard.general.string, !text.isEmpty
            else { return }
            let fingerprint = AutoImport.fingerprint(of: text)
            guard !AutoImport.isImported(fingerprint: fingerprint),
                  !AutoImport.isDismissed(fingerprint: fingerprint)
            else { return }
            // 解析（多轮正则）放后台队列，不阻塞回前台首帧；
            // 去重比对用解析前的快照即可。
            let existing = codes
            DispatchQueue.global(qos: .userInitiated).async {
                let parsed = PickupCodeParser.parseAll(text)
                    .filter { candidate in
                        !existing.contains {
                            $0.code == candidate.code
                                && $0.station == candidate.station
                                && !$0.isPickedUp
                        }
                    }
                DispatchQueue.main.async {
                    withAnimation(.pickupSpring) {
                        clipboardCandidates = parsed
                        clipboardRawText = parsed.isEmpty ? "" : text
                    }
                }
            }
        }
    }

    /// 剪贴板自动识别卡片：显示码/驿站/平台，一键导入或忽略
    private var clipboardCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("自动识别到取件码", systemImage: "wand.and.stars")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(AppPalette.accent)
            ForEach(clipboardCandidates) { candidate in
                HStack(spacing: 10) {
                    PlatformIconView(platform: candidate.platform,
                                     station: candidate.station,
                                     size: 36)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(candidate.code)
                            .font(.system(.title3, design: .monospaced).bold())
                        Text([candidate.station, candidate.carrier,
                              candidate.platform.rawValue]
                            .filter { !$0.isEmpty }
                            .joined(separator: " · "))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer()
                }
            }
            HStack(spacing: 10) {
                Button {
                    importClipboardCandidates()
                } label: {
                    Label("导入", systemImage: "tray.and.arrow.down.fill")
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 4)
                }
                .glassButton(prominent: true, tint: AppPalette.accent)
                Button("忽略") {
                    dismissClipboardCandidates()
                }
                .glassButton(tint: .secondary)
            }
        }
        .padding(14)
        .glassCard(cornerRadius: 20)
    }

    private func importClipboardCandidates() {
        AutoImport.insert(clipboardCandidates, rawText: clipboardRawText,
                          into: store)
        AutoImport.markImported(
            fingerprint: AutoImport.fingerprint(of: clipboardRawText))
        withAnimation(.pickupSpring) {
            clipboardCandidates = []
            clipboardRawText = ""
        }
        feedbackTrigger += 1
    }

    private func dismissClipboardCandidates() {
        AutoImport.markDismissed(
            fingerprint: AutoImport.fingerprint(of: clipboardRawText))
        withAnimation(.pickupSpring) {
            clipboardCandidates = []
            clipboardRawText = ""
        }
    }
}

struct PickupCodeRow: View {
    let item: PickupCode

    /// 静态格式化器复用，避免每行渲染新建 DateFormatter
    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter
    }()

    var body: some View {
        HStack(spacing: 12) {
            PlatformIconView(platform: item.platform,
                             station: item.station,
                             size: 44,
                             muted: item.isPickedUp)

            VStack(alignment: .leading, spacing: 2) {
                Text(item.code)
                    .font(.system(.title3, design: .monospaced).bold())
                    .foregroundStyle(item.isPickedUp ? .gray : .primary)
                    .strikethrough(item.isPickedUp)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            HStack(spacing: 5) {
                Circle()
                    .fill(item.isPickedUp ? Color.secondary.opacity(0.45)
                                          : item.platform.tintColor.opacity(0.78))
                    .frame(width: 6, height: 6)
                Text(item.platform.rawValue)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            // 平台胶囊用实色徽底：旧版每行叠两层玻璃
            // （卡片+胶囊），滚动时双倍实时采样
            .background(AppPalette.badge, in: Capsule())
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .glassCard(cornerRadius: 20, interactive: true)
        .opacity(item.isPickedUp ? 0.72 : 1)
    }

    private var subtitle: String {
        var parts: [String] = []
        if !item.station.isEmpty { parts.append(item.station) }
        if !item.carrier.isEmpty { parts.append(item.carrier) }
        parts.append(Self.dateFormatter.string(from: item.createdAt))
        return parts.joined(separator: " · ")
    }
}

/// 平台小图标：有真实 App 图标时用小图（与平台页一致），
/// 短信 / 其他用中性底 + SF Symbol。已取件时去饱和。
struct PlatformIconView: View {
    let platform: PickupPlatform
    var station: String = ""
    var size: CGFloat = 44
    var muted: Bool = false

    /// 淘宝/菜鸟共用一个平台枚举：驿站名带「菜鸟」时用菜鸟图标。
    private var assetName: String? {
        if platform == .taobao, station.contains("菜鸟") {
            return "platform-cainiao"
        }
        return platform.iconAssetName
    }

    var body: some View {
        Group {
            if let assetName {
                Image(assetName)
                    .resizable()
                    .scaledToFill()
                    .frame(width: size, height: size)
                    .clipShape(RoundedRectangle(cornerRadius: size * 0.28,
                                                style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: size * 0.28,
                                         style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.07),
                                          lineWidth: 0.5)
                    }
                    .opacity(muted ? 0.55 : 1)
            } else {
                Image(systemName: platform.iconName)
                    .font(.system(size: size * 0.42, weight: .medium))
                    .foregroundStyle(muted ? Color.secondary
                                           : AppPalette.accent.opacity(0.82))
                    .frame(width: size, height: size)
                    .background(AppPalette.badge,
                                in: RoundedRectangle(cornerRadius: size * 0.28,
                                                     style: .continuous))
            }
        }
        .accessibilityHidden(true)
    }
}
