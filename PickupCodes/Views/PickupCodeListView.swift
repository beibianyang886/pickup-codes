import SwiftUI
import UIKit

struct PickupCodeListView: View {
    @EnvironmentObject private var store: PickupStore
    private var codes: [PickupCode] { store.codes }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var stationSession: PickupResults.StationGroup?
    /// 点按卡片进详情（长按直达多选，不再用 NavigationLink+长按菜单）
    @State private var detailItem: PickupCode?
    @State private var shareBatch: PickupShare?
    @State private var editing: PickupCode?
    @AppStorage("beta.pickupOrder") private var order: PickupOrder = .smart
    @State private var showingTrash = false
    @State private var showingAdd = false
    @State private var review: ImportBatch?
    @State private var clipboardCandidates: [ParsedPickup] = []
    @State private var checkingClipboard: Int?
    @State private var clipboardRawText = ""
    @State private var feedbackTrigger = 0
    /// 多选模式：勾选集合以取件码 uuid 为键，列表增删不串位
    @State private var isSelecting = false
    @State private var selectedIDs: Set<UUID> = []
    @State private var showingBatchDeleteConfirm = false
    @State private var showingMarkAllConfirm = false
    @State private var markAllIDs: Set<UUID> = []
    /// 待确认删除的目标集合（多选删除与「删除全部」共用确认弹窗）
    @State private var deleteTargetIDs: Set<UUID> = []
    @State private var selectionFeedback = 0
    /// 搜索与筛选
    @State private var searchText = ""
    @FocusState private var searchFocused: Bool
    @State private var statusFilter: StatusFilter = .all
    @State private var platformFilter: PickupPlatform?
    private struct SearchKey: Equatable {
        let revision: Int
        let aliases: StationAliases
        let order: PickupOrder
        let term: String
        let status: StatusFilter
        let platform: PickupPlatform?

        nonisolated func search(_ snapshot: [PickupCode]) async -> PickupResults {
            PickupResults(snapshot, query: term, status: status, platform: platform, aliases: aliases, order: order)
        }
    }
    @State private var cachedSearch: (key: SearchKey, results: PickupResults)?
    private var searchKey: SearchKey {
        SearchKey(revision: store.revision, aliases: store.aliases, order: order, term: searchText.trimmingCharacters(in: .whitespacesAndNewlines),
                  status: statusFilter, platform: platformFilter)
    }
    /// 已取归档区默认折叠
    @State private var doneExpanded = false

    /// 首页操作整合菜单：右上角只有一个圆形「…」玻璃按钮，
    /// 点击后菜单以液态玻璃形变展开（iOS 26 系统 Menu morph）。
    /// 添加取件码也收进菜单，不再外露蓝色圆形加号；
    /// 选择 / 全选 / 标记已取 / 删除同样在这里，
    /// 菜单项按当前上下文启停。列表为空时菜单仍可打开添加。
    private func actionsMenu(_ results: PickupResults) -> some View {
        let visibleSelection = selectedIDs.intersection(results.ids)
        let allSelected = results.count > 0 && visibleSelection.count == results.count
        let selectedPending = isSelecting ? results.groups.reduce(0) { total, group in
            total + group.items.lazy.filter { selectedIDs.contains($0.uuid) }.count
        } : 0
        let selectedDone = isSelecting
            ? results.done.lazy.filter { selectedIDs.contains($0.uuid) }.count : 0
        return Menu {
            Button {
                showingAdd = true
            } label: {
                Label("添加取件码", systemImage: "plus")
            }
            Menu {
                Picker("待取排序", selection: $order) {
                    ForEach(PickupOrder.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
            } label: { Label("排序 · \(order.rawValue)", systemImage: "arrow.up.arrow.down") }
            Button {
                let pending = results.groups.flatMap(\.items)
                shareBatch = PickupShare(isSelecting ? pending.filter { selectedIDs.contains($0.uuid) } : pending)
            } label: {
                Label(isSelecting ? "分享选中的待取码" : "分享当前待取码", systemImage: "square.and.arrow.up")
            }
            .disabled(isSelecting ? selectedPending == 0 : results.pendingCount == 0)
            Button { showingTrash = true } label: {
                Label("最近删除", systemImage: "trash.circle")
            }
            Divider()
            if isSelecting {
                Button {
                    toggleSelecting()
                } label: {
                    Label("完成选择", systemImage: "checkmark.circle")
                }
                Button {
                    setSelection(allSelected ? [] : results.ids)
                } label: {
                    Label(allSelected ? "取消全选" : "全选",
                          systemImage: allSelected
                              ? "circle.dashed" : "checkmark.circle.fill")
                }
                // 长按直达多选后，原长按菜单的单条功能（复制/编辑/置顶/分享）
                // 在选中恰好一条时从这里进入，不丢功能。
                if visibleSelection.count == 1,
                   let single = codes.first(where: { visibleSelection.contains($0.uuid) }) {
                    Divider()
                    Button { UIPasteboard.general.string = single.code; feedbackTrigger += 1 } label: {
                        Label("复制取件码", systemImage: "doc.on.doc")
                    }
                    Button { editing = store.item(id: single.uuid) } label: {
                        Label("编辑与截止时间", systemImage: "pencil")
                    }
                    if !single.isPickedUp {
                        Button {
                            store.perform(single.pinned ? "已取消置顶" : "已置顶", ids: [single.uuid]) {
                                store.update(id: single.uuid) { $0.pinned.toggle() }
                            }
                        } label: {
                            Label(single.pinned ? "取消置顶" : "置顶",
                                  systemImage: single.pinned ? "pin.slash" : "pin")
                        }
                        Button { shareBatch = PickupShare([single]) } label: {
                            Label("分享", systemImage: "square.and.arrow.up")
                        }
                    }
                }
                Divider()
                Button {
                    markPickedUp(ids: visibleSelection)
                    exitSelecting()
                } label: {
                    Label("标记已取（\(selectedPending)）",
                          systemImage: "checkmark.circle")
                }
                .disabled(selectedPending == 0)
                Button {
                    let ids = visibleSelection
                    store.perform("已恢复待取", ids: ids) {
                        store.markPickedUp(ids: ids, pickedUp: false)
                    }
                    exitSelecting()
                    feedbackTrigger += 1
                } label: {
                    Label("恢复待取（\(selectedDone)）",
                          systemImage: "arrow.uturn.backward")
                }
                .disabled(selectedDone == 0)
                Button(role: .destructive) {
                    requestDelete(visibleSelection)
                } label: {
                    Label("删除（\(visibleSelection.count)）", systemImage: "trash")
                }
                .disabled(visibleSelection.isEmpty)
            } else {
                Button {
                    toggleSelecting()
                } label: {
                    Label("选择", systemImage: "checkmark.circle")
                }
                .disabled(results.count == 0)
                Button {
                    setSelection(results.ids)
                } label: {
                    Label(isFiltering ? "全选筛选结果" : "全选", systemImage: "checkmark.circle.fill")
                }
                .disabled(results.count == 0)
                Divider()
                Button {
                    markAllIDs = results.ids
                    showingMarkAllConfirm = true
                } label: {
                    Label(isFiltering ? "筛选结果标记已取" : "全部标记已取", systemImage: "checkmark.circle")
                }
                .disabled(results.pendingCount == 0)
                Button(role: .destructive) {
                    requestDelete(results.ids)
                } label: {
                    Label(isFiltering ? "删除筛选结果" : "删除全部", systemImage: "trash")
                }
                .disabled(results.count == 0)
            }
        } label: {
            Image(systemName: "ellipsis")
        }
        .menuIndicator(.hidden)
        // 不自加玻璃：iOS 26 工具栏自动给 Menu 套玻璃圆并
        // morph 展开菜单；自加 glassCircle 会与系统形变叠加鬼畜。
        .accessibilityLabel("更多操作")
    }

    private var isFiltering: Bool {
        !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || statusFilter != .all || platformFilter != nil
    }

    var body: some View {
        let key = searchKey
        let background = codes.count >= 300 && !key.term.isEmpty
        let cached = background ? cachedSearch?.results : nil
        let loading = background && cachedSearch?.key != key
        // 搜索中保留上一帧结果不整页闪菊花；菜单批量项在 loading 期禁用防误伤。
        let results = cached ?? PickupResults(loading ? [] : codes, query: key.term, status: key.status, platform: key.platform, aliases: key.aliases, order: key.order)
        return NavigationStack {
            ZStack {
                AppBackground()
                VStack(spacing: 0) {
                    listHeader(results)
                    if loading && cached == nil {
                        ProgressView("搜索中…")
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        pickupList(results)
                            .disabled(loading)
                            .opacity(loading ? 0.55 : 1)
                    }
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
                ToolbarItem(placement: .primaryAction) {
                    actionsMenu(results).disabled(loading)
                }
            }
            .safeAreaInset(edge: .bottom) { undoBar }
            .sheet(item: $shareBatch) { PickupShareView(batch: $0) }
            .sheet(item: $editing) { AddPickupCodeView(editing: $0) }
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
                let doneCount = codes.filter {
                    deleteTargetIDs.contains($0.uuid) && $0.isPickedUp
                }.count
                Text(doneCount > 0
                     ? "含已取件 \(doneCount) 条。移入最近删除，30 天内可恢复。"
                     : "移入最近删除，30 天内可恢复。")
            }
            .confirmationDialog("标记 \(markAllIDs.count) 条为已取？",
                                isPresented: $showingMarkAllConfirm,
                                titleVisibility: .visible) {
                Button("标记已取") {
                    markPickedUp(ids: markAllIDs)
                    markAllIDs = []
                }
                Button("取消", role: .cancel) { markAllIDs = [] }
            } message: {
                Text("标记后可在已取件组里批量恢复待取。")
            }
            .fullScreenCover(item: $stationSession) { group in
                StationPickupView(group: group)
            }
            // navigationDestination(item:) 是 iOS 17 API，最低 iOS 16 用 isPresented 版
            .navigationDestination(isPresented: Binding(
                get: { detailItem != nil },
                set: { if !$0 { detailItem = nil } }
            )) {
                if let detailItem {
                    PickupCodeDetailView(initialItem: detailItem)
                }
            }
            .sheet(isPresented: $showingTrash) {
                NavigationStack {
                    RecentlyDeletedView()
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("完成") { showingTrash = false }
                            }
                        }
                }
            }
            .sheet(item: $review) { batch in
                ImportReviewView(batch: batch) { _ in feedbackTrigger += 1 }
            }
            .sheet(isPresented: $showingAdd) {
                AddPickupCodeView()
                    .presentationDragIndicator(.visible)
            }
            .sensoryFeedbackCompat(.success, trigger: feedbackTrigger)
            .sensoryFeedbackCompat(.selection, trigger: selectionFeedback)
            .task(id: key) {
                guard background else { cachedSearch = nil; return }
                guard loading else { return }
                do { try await Task.sleep(nanoseconds: 150_000_000) } catch { return }
                let matches = await key.search(codes)
                guard !Task.isCancelled, searchKey == key else { return }
                cachedSearch = (key, matches)
            }
            .onChangeCompat(of: store.revision) { _ in
                // 后台导入等数据变化只剔除已不存在的勾选，不清空用户已选。
                if isSelecting {
                    selectedIDs.formIntersection(Set(codes.map(\.uuid)))
                }
                if codes.isEmpty {
                    exitSelecting()
                    searchText = ""
                    platformFilter = nil
                    statusFilter = .all
                }
                if !clipboardCandidates.isEmpty && !isSelecting {
                    clipboardCandidates = AutoImport.reviewCandidates(clipboardCandidates, existing: codes, includeUpdates: true)
                }
            }
            .onChangeCompat(of: searchText) { _ in selectedIDs.removeAll() }
            .onChangeCompat(of: statusFilter) { _ in selectedIDs.removeAll() }
            .onChangeCompat(of: platformFilter) { _ in selectedIDs.removeAll() }
            .onAppear(perform: checkClipboard)
            .onReceive(NotificationCenter.default.publisher(
                for: UIApplication.didBecomeActiveNotification)) { _ in
                checkClipboard()
            }
        }
    }


    /// 标题与搜索保持固定，避免系统大标题在滚动时与搜索框重叠。
    private func listHeader(_ results: PickupResults) -> some View {
        VStack(spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(isSelecting ? "已选 \(selectedIDs.intersection(results.ids).count) 项" : "取件码")
                    .font(.largeTitle.bold())
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Spacer(minLength: 8)
                if isSelecting {
                    Button("完成") { exitSelecting() }
                        .font(.headline)
                } else if !codes.isEmpty {
                    Label(isFiltering ? "\(results.count) 条结果" : "待取 \(results.pendingCount)",
                          systemImage: isFiltering ? "line.3.horizontal.decrease" : "shippingbox.fill")
                        .font(.subheadline.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(AppPalette.accent)
                        .lineLimit(1)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(AppPalette.badge, in: Capsule())
                }
            }
            .padding(.horizontal, 20)
            if !codes.isEmpty {
                searchBar
                filterChips
            }
        }
        .padding(.top, 6)
        .padding(.bottom, 10)
        .background(AppPalette.backgroundTop)
    }

    private func pickupList(_ results: PickupResults) -> some View {
        let groups = results.groups
        let doneItems = results.done
        return List {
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
            } else if results.count == 0 {
                Section {
                    VStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .font(.title2)
                            .foregroundStyle(.secondary)
                        Text("没有符合条件的取件码")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Button("清除筛选") {
                            searchText = ""
                            platformFilter = nil
                            statusFilter = .all
                            searchFocused = false
                        }
                        .glassButton(tint: AppPalette.accent)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 36)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                }
            }

            if results.pendingCount == 0 && !doneItems.isEmpty && !isFiltering {
                Section {
                    Label("全部取完，没有待取件", systemImage: "checkmark.circle.fill")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(Color(red: 0.35, green: 0.55, blue: 0.43))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 18)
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
                        Button { openStation(group) } label: {
                            HStack(spacing: 6) {
                                Image(systemName: group.station == "短信"
                                  ? "message" : "building.2")
                                Text("\(group.station)（\(group.items.count)）")
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(isSelecting)
                        Spacer()
                        if isSelecting {
                            // 选择模式下组头右侧换成组内全选，
                            // 「到站取件」让位，避免拥挤误触。
                            groupSelectButton(name: group.station,
                                              items: group.items)
                        } else {
                            Button { shareBatch = PickupShare(group.items) } label: {
                                Image(systemName: "square.and.arrow.up").frame(width: 44, height: 44)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("分享本组待取码")
                            Button { openStation(group) } label: {
                                Label("到站取件", systemImage: "rectangle.stack")
                                    .foregroundStyle(AppPalette.accent)
                                    .frame(minHeight: 44)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .font(.subheadline.weight(.semibold))
                }
            }

            // 已取归档：默认折叠，筛选/搜索时自动展开
            if !doneItems.isEmpty {
                Section {
                    if doneExpanded || isFiltering || isSelecting {
                        ForEach(doneItems) { item in
                            codeRow(item, leadingTitle: "恢复",
                                    leadingIcon: "arrow.uturn.backward",
                                    leadingTint: AppPalette.accent) {
                                withAnimation(reduceMotion ? nil : .pickupSpring) {
                                    store.perform("已恢复待取", ids: [item.uuid]) {
                                        store.setPickedUp(id: item.uuid, pickedUp: false)
                                    }
                                }
                                feedbackTrigger += 1
                            }
                        }
                    }
                } header: {
                    HStack(spacing: 6) {
                        Button {
                            withAnimation(reduceMotion ? nil : .pickupSpring) {
                                doneExpanded.toggle()
                            }
                            selectionFeedback += 1
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "archivebox")
                                Text("已取件（\(doneItems.count)）")
                                if !isFiltering && !isSelecting {
                                    Image(systemName: doneExpanded ? "chevron.down" : "chevron.right")
                                        .font(.caption2.weight(.bold))
                                }
                            }
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(isFiltering || isSelecting)
                        Spacer()
                        if isSelecting {
                            groupSelectButton(name: "已取件", items: doneItems)
                        }
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                }
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .scrollContentBackground(.hidden)
        .animation(reduceMotion ? nil : .pickupSpring, value: store.revision)
        .animation(reduceMotion ? nil : .pickupSpring, value: clipboardCandidates.count)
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
                .onSubmit { searchFocused = false }
            if !searchText.isEmpty {
                Button {
                    searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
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
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .glassCard(cornerRadius: 18)
        .padding(.horizontal, 16)
        .animation(reduceMotion ? nil : .pickupSpring, value: searchFocused)
        .animation(reduceMotion ? nil : .pickupSpring, value: searchText.isEmpty)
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
        .animation(reduceMotion ? nil : .pickupSpring, value: statusFilter)
        .animation(reduceMotion ? nil : .pickupSpring, value: platformFilter)
    }

    private func chip(title: String, selected: Bool,
                      action: @escaping () -> Void) -> some View {
        Button {
            withAnimation(reduceMotion ? nil : .pickupSpring) { action() }
            selectionFeedback += 1
        } label: {
            Text(title)
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 12)
                .padding(.vertical, 13)
                .foregroundStyle(Color.primary)
                .background(selected ? AppPalette.accent.opacity(0.18) : AppPalette.badge,
                            in: Capsule())
                .overlay {
                    if selected { Capsule().strokeBorder(AppPalette.accent, lineWidth: 1.5) }
                }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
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
            if !store.deleted.isEmpty {
                Button {
                    showingTrash = true
                } label: {
                    Label("最近删除有 \(store.deleted.count) 条可恢复",
                          systemImage: "trash.circle")
                }
                .glassButton(tint: AppPalette.accent)
            }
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
                // 点按进详情，长按直达多选并选中该条（替代旧长按快捷菜单；
                // 菜单里的复制/编辑/置顶/分享在多选模式选中单条时从右上角
                // 「…」菜单进入，见 actionsMenu 单选区）。
                PickupCodeRow(item: item)
                .contentShape(Rectangle())
                .gesture(
                    LongPressGesture(minimumDuration: 0.45)
                        .onEnded { _ in
                            withAnimation(reduceMotion ? nil : .pickupSpring) {
                                isSelecting = true
                                selectedIDs = [item.uuid]
                            }
                            selectionFeedback += 1
                        }
                        .exclusively(before: TapGesture().onEnded {
                            detailItem = item
                        })
                )
                .accessibilityAddTraits(.isButton)
                .accessibilityHint("点按查看详情，长按进入多选")
                .accessibilityAction(named: "进入多选") {
                    isSelecting = true
                    selectedIDs = [item.uuid]
                }
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    Button {
                        requestDelete([item.uuid])
                    } label: {
                        Label("删除", systemImage: "trash")
                    }
                    .tint(.red)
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
        .transition(reduceMotion ? .opacity : .asymmetric(
            insertion: .move(edge: .top).combined(with: .opacity),
            removal: .move(edge: .leading).combined(with: .opacity)))
    }

    @ViewBuilder
    private var undoBar: some View {
        if let entry = store.recentAction {
            HStack {
                Label(entry.label, systemImage: "checkmark.circle")
                Spacer()
                Button("撤销") { store.undoRecent() }.fontWeight(.semibold)
            }
            .font(.subheadline)
            .padding(.horizontal, 18).frame(minHeight: 48)
            .background(.regularMaterial, in: Capsule())
            .padding(.horizontal, 18).padding(.bottom, 8)
        }
    }

    // MARK: - 多选 / 全选

    private func toggleSelecting() {
        withAnimation(reduceMotion ? nil : .pickupSpring) {
            isSelecting.toggle()
            if !isSelecting { selectedIDs = [] }
        }
        selectionFeedback += 1
    }

    private func toggleSelection(_ item: PickupCode) {
        withAnimation(reduceMotion ? nil : .pickupSpring) {
            if selectedIDs.contains(item.uuid) {
                selectedIDs.remove(item.uuid)
            } else {
                selectedIDs.insert(item.uuid)
            }
        }
        selectionFeedback += 1
    }

    private func exitSelecting() {
        withAnimation(reduceMotion ? nil : .pickupSpring) {
            isSelecting = false
            selectedIDs = []
        }
    }

    private func setSelection(_ ids: Set<UUID>) {
        withAnimation(reduceMotion ? nil : .pickupSpring) {
            isSelecting = true
            selectedIDs = ids
        }
        selectionFeedback += 1
    }

    /// 组头「全选本组」按键：只作用于当前筛选结果中该组
    /// 显示的记录。全选时再点取消本组，部分选中时点补全。
    private func groupSelectButton(name: String,
                                   items: [PickupCode]) -> some View {
        let ids = Set(items.map(\.uuid))
        let selectedCount = ids.intersection(selectedIDs).count
        let allSelected = !ids.isEmpty && selectedCount == ids.count
        let partial = selectedCount > 0 && !allSelected
        return Button {
            withAnimation(reduceMotion ? nil : .pickupSpring) {
                if allSelected {
                    selectedIDs.subtract(ids)
                } else {
                    selectedIDs.formUnion(ids)
                }
            }
            selectionFeedback += 1
        } label: {
            Label(allSelected ? "取消本组" : "全选本组",
                  systemImage: allSelected
                      ? "checkmark.circle.fill"
                      : (partial ? "minus.circle.fill" : "circle"))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(AppPalette.accent)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(AppPalette.badge, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(allSelected
                            ? "取消选择\(name)全部取件码"
                            : "全选\(name)全部取件码")
    }

    /// 到站取件始终出示该站全部待取件，不受当前搜索/筛选子集影响，
    /// 避免取完子集误以为本站已完成。
    private func openStation(_ group: PickupResults.StationGroup) {
        let full = group.expanded(in: codes, aliases: store.aliases, order: order)
        if !full.items.isEmpty { stationSession = full }
    }

    private func markPickedUp(ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        withAnimation(reduceMotion ? nil : .pickupSpring) {
            store.perform("已标记取件", ids: ids) { store.markPickedUp(ids: ids) }
        }
        feedbackTrigger += 1
    }

    private func requestDelete(_ ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        deleteTargetIDs = ids
        showingBatchDeleteConfirm = true
    }

    private func batchDelete() {
        withAnimation(reduceMotion ? nil : .pickupSpring) {
            store.perform("已移入最近删除", ids: deleteTargetIDs) { store.delete(ids: deleteTargetIDs) }
        }
        deleteTargetIDs = []
        feedbackTrigger += 1
        exitSelecting()
    }

    private func markPickedUp(_ item: PickupCode) {
        withAnimation(reduceMotion ? nil : .pickupSpring) {
            store.perform("已标记取件", ids: [item.uuid]) { store.setPickedUp(id: item.uuid, pickedUp: true) }
        }
        feedbackTrigger += 1
    }

    /// 自动识别剪贴板：内容没变不重复读（避免粘贴弹窗骚扰），
    /// 预检排除纯链接，已导入/已忽略的按指纹去重，
    /// 识别到取件码时弹富卡片一键导入。
    private func checkClipboard() {
        let count = UIPasteboard.general.changeCount
        guard AutoImport.clipboardChangedSinceLastCheck, checkingClipboard != count else { return }
        checkingClipboard = count
        clipboardCandidates = []
        clipboardRawText = ""
        AutoImport.clipboardMightContainPickupText { mightContain in
            guard checkingClipboard == count else { return }
            checkingClipboard = nil
            guard UIPasteboard.general.changeCount == count else { checkClipboard(); return }
            // 读到非空文本后才标记已查：拒绝粘贴/读空时下次进前台还能重试。
            guard mightContain, let text = UIPasteboard.general.string, !text.isEmpty else { return }
            AutoImport.markClipboardChecked()
            DispatchQueue.global(qos: .userInitiated).async {
                let fingerprint = AutoImport.fingerprint(of: text)
                guard !AutoImport.isDismissed(fingerprint: fingerprint) else { return }
                Task { @MainActor in
                let parsed = await AIParser.parseWithFallback(text, channel: "剪贴板")
                do {
                    guard UIPasteboard.general.changeCount == count,
                          !AutoImport.isDismissed(fingerprint: fingerprint) else { return }
                    let fresh = AutoImport.reviewCandidates(parsed, existing: codes, includeUpdates: true)
                    withAnimation(reduceMotion ? nil : .pickupSpring) {
                        clipboardCandidates = fresh
                        clipboardRawText = fresh.isEmpty ? "" : text
                    }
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
            ForEach(Array(clipboardCandidates.prefix(3))) { candidate in
                HStack(spacing: 10) {
                    PlatformIconView(platform: candidate.platform,
                                     station: candidate.station,
                                     size: 36)
                    VStack(alignment: .leading, spacing: 1) {
                        if candidate.aiParsed {
                            Label("AI 解析，请核对", systemImage: "sparkles")
                                .font(.caption).foregroundStyle(AppPalette.accent)
                        }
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
            if clipboardCandidates.count > 3 {
                Text("共 \(clipboardCandidates.count) 条，点下方核对全部")
                    .font(.caption).foregroundStyle(.secondary)
            }
            HStack(spacing: 10) {
                Button {
                    importClipboardCandidates()
                } label: {
                    Label(needsClipboardReview ? "核对并保存" : "导入", systemImage: "tray.and.arrow.down.fill")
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

    private var needsClipboardReview: Bool {
        clipboardCandidates.count > 1 || clipboardCandidates.first?.aiParsed == true ||
            AutoImport.newCandidates(clipboardCandidates, existing: codes).isEmpty
    }

    private func importClipboardCandidates() {
        if needsClipboardReview {
            review = ImportBatch(items: clipboardCandidates, source: clipboardRawText)
        } else {
            AutoImport.insert(clipboardCandidates, rawText: clipboardRawText, into: store, onSaved: { _ in
                feedbackTrigger += 1
            })
        }
    }

    private func dismissClipboardCandidates() {
        AutoImport.markDismissed(
            fingerprint: AutoImport.fingerprint(of: clipboardRawText))
        withAnimation(reduceMotion ? nil : .pickupSpring) {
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

    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        HStack(spacing: 12) {
            if !typeSize.isAccessibilitySize {
                PlatformIconView(platform: item.platform, station: item.station,
                                 size: 40, muted: item.isPickedUp)
            }
            VStack(alignment: .leading, spacing: 5) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        codeText.fixedSize()
                        lockerTag
                        Spacer(minLength: 0)
                        platformTag.fixedSize()
                    }
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 8) {
                            codeText
                            lockerTag
                        }
                        platformTag
                    }
                }
                if !item.isPickedUp, let deadline = item.freeUntil {
                    DeadlineLabel(date: deadline)
                }
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 13)
        .background {
            if reduceTransparency {
                RoundedRectangle(cornerRadius: 20, style: .continuous).fill(AppPalette.cardSolid)
            } else {
                Color.clear.glassCard(cornerRadius: 20, tint: item.isPickedUp ? nil : AppPalette.accent)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var codeText: some View {
        Text(item.code)
            .font(.system(.title3, design: .monospaced).bold())
            .foregroundStyle(item.isPickedUp ? Color.secondary : Color.primary)
            .strikethrough(item.isPickedUp)
            .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
            .minimumScaleFactor(0.65)
    }

    /// 自助取件柜柜号标签（如「1号柜」），有才显示，紧贴取件码。
    @ViewBuilder
    private var lockerTag: some View {
        if !item.locker.isEmpty {
            // 不用 Label：ViewThatFits 里 Label 标题会被压没只剩图标且
            // 胶囊底被拉成大圆（build-202 实机），改显式 HStack。
            HStack(spacing: 3) {
                Image(systemName: "archivebox.fill")
                    .font(.system(size: 10, weight: .semibold))
                Text(item.locker)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(AppPalette.accent)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(AppPalette.badge, in: Capsule())
            .fixedSize()
            .layoutPriority(1)
        }
    }

    private var platformTag: some View {
        HStack(spacing: 4) {
            Image(systemName: item.isPickedUp ? "checkmark.circle.fill" : (item.pinned ? "pin.fill" : "circle.fill"))
                .font(.system(size: item.isPickedUp || item.pinned ? 12 : 6))
                .foregroundStyle(item.isPickedUp ? Color.secondary : item.platform.tintColor)
            Text(item.platform.rawValue)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(AppPalette.badge, in: Capsule())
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
