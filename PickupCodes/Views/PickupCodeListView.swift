import SwiftUI
import SwiftData
import UIKit

struct PickupCodeListView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \PickupCode.createdAt, order: .reverse) private var codes: [PickupCode]

    @State private var showingAdd = false
    @State private var clipboardCandidates: [ParsedPickup] = []
    @State private var clipboardRawText = ""
    @State private var feedbackTrigger = 0
    /// 多选模式：勾选集合以 persistentModelID 为键，列表增删不串位
    @State private var isSelecting = false
    @State private var selectedIDs: Set<PersistentIdentifier> = []
    @State private var showingBatchDeleteConfirm = false
    /// 待确认删除的目标集合（多选删除与「删除全部」共用确认弹窗）
    @State private var deleteTargetIDs: Set<PersistentIdentifier> = []
    @State private var selectionFeedback = 0

    /// 蓝色圆形添加按钮，嵌在整合玻璃胶囊内
    private var addButton: some View {
        Button {
            showingAdd = true
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 18, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 38, height: 38)
                .background(Circle().fill(Color.blue))
                .contentShape(Circle())
        }
        .buttonStyle(PressableScaleButtonStyle())
        .accessibilityLabel("添加取件码")
    }

    /// 右上角整合按钮组：单个液态玻璃胶囊内含「…」菜单
    /// 与蓝色添加按钮，细分隔线隔开，整体一个按钮组外观。
    private var toolbarButtonGroup: some View {
        HStack(spacing: 2) {
            actionsMenu
            Divider()
                .frame(height: 24)
            addButton
        }
        .padding(.horizontal, 5)
        .padding(.vertical, 4)
        .glassCapsuleGroup()
    }

    /// 首页操作整合菜单：圆形「…」玻璃按钮，点击后菜单以
    /// 液态玻璃形变展开（iOS 26 系统 Menu morph），
    /// 选择 / 全选 / 标记已取 / 删除全部收进这里，
    /// 不再占用左上角与底部操作栏。菜单项按当前上下文启停。
    private var actionsMenu: some View {
        Menu {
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
                Button {
                    selectAll()
                } label: {
                    Label("全选", systemImage: "checkmark.circle.fill")
                }
                Divider()
                Button {
                    markAllPickedUp()
                } label: {
                    Label("全部标记已取", systemImage: "checkmark.circle")
                }
                .disabled(pending.isEmpty)
                Button(role: .destructive) {
                    requestDelete(Set(codes.map(\.persistentModelID)))
                } label: {
                    Label("删除全部", systemImage: "trash")
                }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(AppPalette.accent)
                .frame(width: 40, height: 38)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .disabled(codes.isEmpty)
        .opacity(codes.isEmpty ? 0.45 : 1)
        .accessibilityLabel("更多操作")
    }

    private var pending: [PickupCode] { codes.filter { !$0.isPickedUp } }
    private var done: [PickupCode] { codes.filter { $0.isPickedUp } }

    private var selectedItems: [PickupCode] {
        codes.filter { selectedIDs.contains($0.persistentModelID) }
    }
    private var allSelected: Bool {
        !codes.isEmpty && selectedIDs.count == codes.count
    }

    var body: some View {
        NavigationStack {
            ZStack {
                AppBackground()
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

                    if pending.isEmpty && done.isEmpty {
                        Section {
                            emptyState
                                .listRowBackground(Color.clear)
                                .listRowSeparator(.hidden)
                        }
                    }

                    if !pending.isEmpty {
                        Section("待取件（\(pending.count)）") {
                            ForEach(pending) { item in
                                codeRow(item, leadingTitle: "已取",
                                        leadingIcon: "checkmark.circle",
                                        leadingTint: Color(red: 0.35, green: 0.55, blue: 0.43)) {
                                    markPickedUp(item)
                                }
                            }
                        }
                    }

                    if !done.isEmpty {
                        Section("已取件（\(done.count)）") {
                            ForEach(done) { item in
                                codeRow(item, leadingTitle: "恢复",
                                        leadingIcon: "arrow.uturn.backward",
                                        leadingTint: AppPalette.accent) {
                                    withAnimation(.pickupSpring) {
                                        item.isPickedUp = false
                                        item.pickedUpAt = nil
                                    }
                                    feedbackTrigger += 1
                                }
                            }
                        }
                    }
                }
                .scrollContentBackground(.hidden)
                .scrollEdgeFade()
                .animation(.pickupSpring, value: codes.map(\.persistentModelID))
                .animation(.pickupSpring, value: pending.count)
                .animation(.pickupSpring, value: clipboardCandidates.map(\.code))
            }
            .navigationTitle(isSelecting ? "已选 \(selectedIDs.count) 项" : "取件码")
            .toolbar {
                // 单个整合玻璃胶囊按钮组；隐藏工具栏共享玻璃底，
                // 避免系统再套一层胶囊形成双层。
                if #available(iOS 26, *) {
                    ToolbarItem(placement: .topBarTrailing) {
                        toolbarButtonGroup
                    }
                    .sharedBackgroundVisibility(.hidden)
                } else {
                    ToolbarItem(placement: .topBarTrailing) {
                        toolbarButtonGroup
                    }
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
            .sensoryFeedback(.success, trigger: feedbackTrigger)
            .sensoryFeedback(.selection, trigger: selectionFeedback)
            .animation(.pickupSpring, value: isSelecting)
            .onChange(of: codes.map(\.persistentModelID)) { _, ids in
                // 列表变化后剔除已不存在的勾选，避免计数虚高
                selectedIDs.formIntersection(Set(ids))
            }
            .onAppear(perform: checkClipboard)
            .onReceive(NotificationCenter.default.publisher(
                for: UIApplication.didBecomeActiveNotification)) { _ in
                checkClipboard()
            }
        }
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
                        Image(systemName: selectedIDs.contains(item.persistentModelID)
                              ? "checkmark.circle.fill" : "circle")
                            .font(.title2)
                            .foregroundStyle(selectedIDs.contains(item.persistentModelID)
                                             ? AppPalette.accent : Color.secondary.opacity(0.5))
                            .contentTransition(.symbolEffect(.replace))
                        PickupCodeRow(item: item)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(selectedIDs.contains(item.persistentModelID)
                                    ? "取消选择 \(item.code)" : "选择 \(item.code)")
            } else {
                NavigationLink {
                    PickupCodeDetailView(item: item)
                } label: {
                    PickupCodeRow(item: item)
                }
                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                    Button(role: .destructive) {
                        withAnimation(.pickupSpring) { modelContext.delete(item) }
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
            if selectedIDs.contains(item.persistentModelID) {
                selectedIDs.remove(item.persistentModelID)
            } else {
                selectedIDs.insert(item.persistentModelID)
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
            for item in selectedItems where !item.isPickedUp {
                item.isPickedUp = true
                item.pickedUpAt = Date()
            }
        }
        feedbackTrigger += 1
        exitSelecting()
    }

    /// 菜单「全选」：直接进入多选并勾选全部
    private func selectAll() {
        withAnimation(.pickupSpring) {
            isSelecting = true
            selectedIDs = Set(codes.map(\.persistentModelID))
        }
        selectionFeedback += 1
    }

    private func toggleSelectAll() {
        withAnimation(.pickupSpring) {
            selectedIDs = allSelected
                ? []
                : Set(codes.map(\.persistentModelID))
        }
        selectionFeedback += 1
    }

    private func markAllPickedUp() {
        withAnimation(.pickupSpring) {
            for item in pending {
                item.isPickedUp = true
                item.pickedUpAt = Date()
            }
        }
        feedbackTrigger += 1
    }

    private func requestDelete(_ ids: Set<PersistentIdentifier>) {
        guard !ids.isEmpty else { return }
        deleteTargetIDs = ids
        showingBatchDeleteConfirm = true
    }

    private func batchDelete() {
        let targets = codes.filter { deleteTargetIDs.contains($0.persistentModelID) }
        withAnimation(.pickupSpring) {
            for item in targets {
                modelContext.delete(item)
            }
        }
        deleteTargetIDs = []
        feedbackTrigger += 1
        exitSelecting()
    }

    private func markPickedUp(_ item: PickupCode) {
        withAnimation(.pickupSpring) {
            item.isPickedUp = true
            item.pickedUpAt = Date()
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
            let parsed = PickupCodeParser.parseAll(text).filter { candidate in
                !codes.contains {
                    $0.code == candidate.code && $0.station == candidate.station
                        && !$0.isPickedUp
                }
            }
            withAnimation(.pickupSpring) {
                clipboardCandidates = parsed
                clipboardRawText = parsed.isEmpty ? "" : text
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
                          into: modelContext, existing: codes)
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
            .glassCard(cornerRadius: 999)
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
        parts.append(item.createdAt.formatted(date: .abbreviated, time: .shortened))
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
                    .saturation(muted ? 0 : 0.92)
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
