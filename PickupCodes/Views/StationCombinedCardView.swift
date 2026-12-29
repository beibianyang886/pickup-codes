import SwiftUI

/// 同驿站多件合卡划掉：把同一驿站的待取件合成一张卡逐行列出，
/// 到站时逐件核销划掉，不用像 StationPickupView 那样逐页翻。
///
/// 纯内容视图（不带 NavigationStack）：由协调者以 sheet 呈现或
/// push 到到站取件入口，并提供标题栏 / 关闭按钮；不要嵌进 ScrollView
/// （内部是 List，自带滚动与左滑核销）。
///
/// 入参：打开时的同站待取件快照 + Store。取件状态始终从 Store
/// 实时读取，划掉即 `store.setPickedUp`，可逐行撤销或撤销上次。
/// 柜号取 PickupCode.locker（String，空串表示无柜号），非空时以胶囊标签显示。
struct StationCombinedCardView: View {
    /// 打开时同驿站待取件快照（顺序即展示顺序，核销后行保留划掉）。
    let items: [PickupCode]
    @ObservedObject var store: PickupStore
    /// 驿站名（卡片标题）；为空时取首件的站名 / 平台名。
    var stationName: String = ""

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var lastPicked: UUID?
    @State private var feedback = 0

    init(items: [PickupCode], store: PickupStore, stationName: String = "") {
        self.items = items
        self._store = ObservedObject(wrappedValue: store)
        self.stationName = stationName
    }

    /// 便捷入参：直接传列表分组（与 StationPickupView 同一分组类型）。
    init(group: PickupResults.StationGroup, store: PickupStore) {
        self.init(items: group.items, store: store, stationName: group.station)
    }

    private var title: String {
        if !stationName.isEmpty { return stationName }
        guard let first = items.first else { return "取件清单" }
        return first.station.isEmpty
            ? (first.platform == .other ? "短信" : first.platformRaw)
            : first.station
    }

    /// 实时取件状态：以 Store 为准（快照只定范围与顺序）。
    private func isPickedUp(_ item: PickupCode) -> Bool {
        store.item(id: item.uuid)?.isPickedUp ?? item.isPickedUp
    }

    private var pickedCount: Int { items.filter(isPickedUp).count }
    private var allPicked: Bool { !items.isEmpty && pickedCount == items.count }

    var body: some View {
        VStack(spacing: 0) {
            header
            if items.isEmpty {
                Spacer()
                Image(systemName: "tray")
                    .font(.system(size: 44))
                    .foregroundStyle(.secondary)
                Text("这个驿站没有待取件")
                    .foregroundStyle(.secondary)
                    .padding(.top, 8)
                Spacer()
            } else {
                if allPicked {
                    completionBanner
                }
                List {
                    Section {
                        ForEach(items) { item in
                            row(item)
                                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                    if isPickedUp(item) {
                                        Button {
                                            restore(item.uuid)
                                        } label: {
                                            Label("撤销", systemImage: "arrow.uturn.backward")
                                        }
                                        .tint(.orange)
                                    } else {
                                        Button {
                                            pickUp(item.uuid)
                                        } label: {
                                            Label("核销", systemImage: "checkmark.circle")
                                        }
                                        .tint(.green)
                                    }
                                }
                        }
                    } header: {
                        Text("\(title) · 共 \(items.count) 件")
                    } footer: {
                        Text("点按或左滑逐件核销，划掉的行可撤销。")
                    }
                }
                .listStyle(.insetGrouped)
                .scrollContentBackground(.hidden)
            }
            undoBar
        }
        .background(AppBackground())
        .sensoryFeedbackCompat(.success, trigger: feedback)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(title)
                    .font(.title3.bold())
                    .lineLimit(1)
                Spacer()
                Text("已取 \(pickedCount) / \(items.count) 件")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            ProgressView(value: Double(pickedCount),
                         total: Double(max(items.count, 1)))
        }
        .padding(.horizontal, 20)
        .padding(.top, 16)
        .padding(.bottom, 4)
    }

    /// 全部划完的完成态：对勾 + 共 N 件（行保留，可撤销误划）。
    private var completionBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 28))
                .foregroundStyle(.green)
            VStack(alignment: .leading, spacing: 2) {
                Text("全部取完").font(.headline)
                Text("共 \(items.count) 件").foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(16)
        .glassCard(cornerRadius: 20)
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .transition(.opacity)
        .animation(reduceMotion ? nil : .pickupSpring, value: allPicked)
    }

    private func row(_ item: PickupCode) -> some View {
        let picked = isPickedUp(item)
        return Button {
            if picked {
                restore(item.uuid)
            } else {
                pickUp(item.uuid)
            }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: picked ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 24))
                    .foregroundStyle(picked ? Color.green : Color.secondary)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(item.code)
                            .font(.system(.title3, design: .monospaced).weight(.bold))
                            .strikethrough(picked)
                            .privacySensitive()
                        let locker = item.locker.trimmingCharacters(in: .whitespaces)
                        if !locker.isEmpty {
                            Text(locker)
                                .font(.caption.weight(.medium))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(AppPalette.badge, in: Capsule())
                                .foregroundStyle(AppPalette.accent)
                        }
                    }
                    let subtitle = [item.carrier,
                                    item.platform == .other ? "" : item.platformRaw,
                                    item.note]
                        .filter { !$0.isEmpty }.joined(separator: " · ")
                    if !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .strikethrough(picked)
                    }
                }
                Spacer()
                if picked {
                    Text("撤销")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(AppPalette.accent)
                }
            }
            .contentShape(Rectangle())
            .opacity(picked ? 0.55 : 1)
        }
        .buttonStyle(.plain)
        .accessibilityLabel([item.locker, item.carrier,
                             "取件码 \(item.code)",
                             picked ? "已取，点按撤销" : "待取，点按核销"]
            .filter { !$0.isEmpty }.joined(separator: "，"))
    }

    private var undoBar: some View {
        Button {
            if let lastPicked { restore(lastPicked) }
        } label: {
            Label("撤销上次核销", systemImage: "arrow.uturn.backward")
                .frame(maxWidth: .infinity, minHeight: 44)
        }
        .glassButton()
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .disabled(lastPicked == nil)
        .opacity(lastPicked == nil ? 0 : 1)
        .accessibilityHidden(lastPicked == nil)
    }

    private func pickUp(_ id: UUID) {
        guard store.item(id: id)?.isPickedUp == false else { return }
        store.setPickedUp(id: id, pickedUp: true)
        lastPicked = id
        feedback += 1
    }

    private func restore(_ id: UUID) {
        store.setPickedUp(id: id, pickedUp: false)
        if lastPicked == id { lastPicked = nil }
        feedback += 1
    }
}

