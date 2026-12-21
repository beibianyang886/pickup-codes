import ActivityKit
import SwiftUI
import UIKit
import WidgetKit

/// 深浅自适应色：小组件/锁屏背景与文字必须成对适配，
/// 否则深色模式会出现白底白字（文字 primary 在深色下为白色）。
extension Color {
    init(light: (Double, Double, Double), dark: (Double, Double, Double)) {
        self.init(uiColor: UIColor { trait in
            let c = trait.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: c.0, green: c.1, blue: c.2, alpha: 1)
        })
    }

    /// 强调色：浅色深蓝灰、深色提亮
    static var widgetAccent: Color {
        Color(light: (0.25, 0.36, 0.52), dark: (0.62, 0.72, 0.86))
    }
    /// 小组件背景渐变：浅色浅蓝灰、深色深蓝灰
    static var widgetBackgroundTop: Color {
        Color(light: (0.96, 0.97, 0.99), dark: (0.10, 0.12, 0.16))
    }
    static var widgetBackgroundBottom: Color {
        Color(light: (0.90, 0.93, 0.97), dark: (0.16, 0.19, 0.25))
    }
}

/// 取件通桌面小组件 + 灵动岛 Live Activity。
/// 数据读 App Group 快照（主 App 数据变化时写入并 reload）。
@main
struct PickupCodesWidgetBundle: WidgetBundle {
    var body: some Widget {
        PickupCodesWidget()
        // Live Activity 需 iOS 16.1+；16.0 只提供桌面小组件
        if #available(iOS 16.1, *) {
            PickupLiveActivityWidget()
        }
    }
}

// MARK: - 桌面小组件

struct PickupEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot
}

struct PickupTimelineProvider: TimelineProvider {
    func placeholder(in context: Context) -> PickupEntry {
        PickupEntry(date: Date(), snapshot: .empty)
    }

    func getSnapshot(in context: Context,
                     completion: @escaping (PickupEntry) -> Void) {
        completion(PickupEntry(date: Date(), snapshot: .load()))
    }

    func getTimeline(in context: Context,
                     completion: @escaping (Timeline<PickupEntry>) -> Void) {
        let entry = PickupEntry(date: Date(), snapshot: .load())
        // 主 App 数据变化时主动 reload；每小时兜底刷新一次等待时长
        let next = Calendar.current.date(byAdding: .hour, value: 1, to: Date())
            ?? Date().addingTimeInterval(3600)
        completion(Timeline(entries: [entry], policy: .after(next)))
    }
}

struct PickupCodesWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "PickupCodesWidget",
                            provider: PickupTimelineProvider()) { entry in
            PickupWidgetView(entry: entry)
        }
        .configurationDisplayName("待取件")
        .description("显示待取数量和最近的取件码")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

struct PickupWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: PickupEntry

    private var snapshot: WidgetSnapshot { entry.snapshot }
    /// 与灵动岛共用隐私开关（主 App 镜像到 App Group）
    private var hideCodes: Bool { WidgetShared.hideCodes }
    private func displayCode(_ item: WidgetPickupItem) -> String {
        hideCodes ? "••••" : item.code
    }
    private var accent: Color { .widgetAccent }

    var body: some View {
        Group {
            if snapshot.pendingCount == 0 {
                emptyView
            } else if family == .systemSmall {
                smallView
            } else if family == .systemLarge {
                largeView
            } else {
                mediumView
            }
        }
        .widgetBackgroundCompat()
    }

    private var emptyView: some View {
        VStack(spacing: 6) {
            Image(systemName: "checkmark.circle.fill")
                .font(.title)
                .foregroundStyle(Color(light: (0.35, 0.55, 0.43), dark: (0.45, 0.72, 0.55)))
            Text("没有待取件")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.primary)
            Text("取件通")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    /// 小号：1 个时大字突出，多个时紧凑列表最多 3 个
    private var smallView: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Image(systemName: "shippingbox.fill")
                    .foregroundStyle(accent)
                Text("待取 \(snapshot.pendingCount)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if snapshot.pendingCount > 3 {
                    Text("还有 \(snapshot.pendingCount - 3)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            if snapshot.items.count == 1, let first = snapshot.items.first {
                Spacer()
                Text(displayCode(first))
                    .font(.system(.title2, design: .monospaced).bold())
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .privacySensitive()
                Text(metaText(first))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            } else {
                ForEach(snapshot.items.prefix(3)) { item in
                    VStack(alignment: .leading, spacing: 1) {
                        Text(displayCode(item))
                            .font(.system(size: 16, design: .monospaced).bold())
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        .privacySensitive()
                            .minimumScaleFactor(0.7)
                        Text(metaText(item))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity,
               alignment: .topLeading)
    }

    private func metaText(_ item: WidgetPickupItem) -> String {
        if hideCodes { return "已隐藏" }
        return item.station.isEmpty ? item.platform : item.station
    }

    /// iOS 17+ 交互小组件「已取」核销按钮；低版本不显示。
    @ViewBuilder
    private func pickedButton(_ item: WidgetPickupItem) -> some View {
        #if canImport(AppIntents)
        if #available(iOS 17.0, *) {
            Button(intent: MarkPickedIntent(itemID: item.id)) {
                Text("已取").font(.caption2.weight(.semibold))
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
        }
        #endif
    }

    /// 中号：紧凑列表最多 5 个
    private var mediumView: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Image(systemName: "shippingbox.fill")
                    .foregroundStyle(accent)
                Text("待取件 \(snapshot.pendingCount) 个")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Spacer()
                Text(snapshot.pendingCount > 5
                     ? "还有 \(snapshot.pendingCount - 5) 个…" : "取件通")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            ForEach(snapshot.items.prefix(5)) { item in
                HStack(spacing: 8) {
                    Text(displayCode(item))
                        .font(.system(size: 15, design: .monospaced).bold())
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .privacySensitive()
                        .minimumScaleFactor(0.8)
                    Spacer()
                    Text(metaText(item))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    pickedButton(item)
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity,
               alignment: .topLeading)
    }

    /// 大号：最多 9 个，带驿站/平台与等待时长
    private var largeView: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 5) {
                Image(systemName: "shippingbox.fill")
                    .foregroundStyle(accent)
                Text("待取件 \(snapshot.pendingCount) 个")
                    .font(.headline)
                    .foregroundStyle(.primary)
                Spacer()
                Text(snapshot.pendingCount > 9
                     ? "还有 \(snapshot.pendingCount - 9) 个…" : "取件通")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            ForEach(snapshot.items.prefix(9)) { item in
                // 单行布局保证 9 条在大号高度内不裁切。
                HStack(spacing: 8) {
                    Text(displayCode(item))
                        .font(.system(size: 16, design: .monospaced).bold())
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .privacySensitive()
                        .minimumScaleFactor(0.7)
                    Text(metaText(item))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer()
                    Text(item.createdAt, style: .relative)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    pickedButton(item)
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity,
               alignment: .topLeading)
    }
}

// MARK: - 灵动岛 Live Activity

@available(iOS 16.1, *)
struct PickupLiveActivityWidget: Widget {
    /// 多条展示数据源；旧版活动状态无 items 时用最近一条兜底
    private func displayItems(
        _ context: ActivityViewContext<PickupActivityAttributes>,
        limit: Int
    ) -> [PickupActivityAttributes.ContentState.Item] {
        if !context.state.items.isEmpty {
            return Array(context.state.items.prefix(limit))
        }
        return [.init(code: context.state.nearestCode,
                      station: context.state.nearestStation)]
    }

    private func isOverdue(_ context: ActivityViewContext<PickupActivityAttributes>) -> Bool {
        if context.state.hasOverdue { return true }
        if #available(iOS 16.2, *), context.isStale {
            return Date() >= context.state.oldestCreatedAt.addingTimeInterval(24 * 3600)
        }
        return false
    }

    var body: some WidgetConfiguration {
        ActivityConfiguration(for: PickupActivityAttributes.self) { context in
            // 锁屏 / 横幅
            HStack(spacing: 14) {
                Image(systemName: isOverdue(context)
                      ? "exclamationmark.circle.fill" : "shippingbox.fill")
                    .font(.title2)
                    .foregroundStyle(isOverdue(context)
                                     ? Color(light: (0.72, 0.42, 0.24),
                                             dark: (0.85, 0.55, 0.35))
                                     : Color.widgetAccent)
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("待取 \(context.state.pendingCount) 个")
                            .font(.subheadline.bold())
                        Spacer()
                        if isOverdue(context) {
                            Text("有包裹已满 24 小时")
                                .font(.caption.bold())
                                .foregroundStyle(.orange)
                        }
                    }
                    ForEach(Array(displayItems(context, limit: 3).enumerated()),
                            id: \.offset) { _, item in
                        HStack(spacing: 8) {
                            Text(item.code)
                                .font(.system(size: 19, design: .monospaced).bold())
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                                .privacySensitive()
                            Spacer()
                            if !item.station.isEmpty {
                                Text(item.station)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                    }
                    HStack(spacing: 6) {
                        if context.state.pendingCount > displayItems(context, limit: 3).count {
                            Text("还有 \(context.state.pendingCount - displayItems(context, limit: 3).count) 个…")
                        }
                        Spacer(minLength: 0)
                        Text("最早一件")
                        Text(context.state.oldestCreatedAt, style: .relative)
                            .monospacedDigit()
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                }
            }
            .padding()
            .activityBackgroundTint(.widgetBackgroundTop)
            .activitySystemActionForegroundColor(.widgetAccent)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label("\(context.state.pendingCount)",
                          systemImage: "shippingbox.fill")
                        .font(.headline)
                        .foregroundStyle(Color(red: 0.62, green: 0.72, blue: 0.86))
                        .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if isOverdue(context) {
                        Label("满 24h", systemImage: "clock.badge.exclamationmark")
                            .font(.caption.bold())
                            .foregroundStyle(.orange)
                            .padding(.trailing, 4)
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(Array(displayItems(context, limit: 4).enumerated()),
                                id: \.offset) { _, item in
                            HStack(spacing: 8) {
                                Text(item.code)
                                    .font(.system(size: 20, design: .monospaced).bold())
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.7)
                                    .privacySensitive()
                                Spacer()
                                if !item.station.isEmpty {
                                    Text(item.station)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }
                        }
                        if context.state.pendingCount > displayItems(context, limit: 4).count {
                            Text("还有 \(context.state.pendingCount - displayItems(context, limit: 4).count) 个待取…")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    // 展开态圆角较大，底部区左右加内边距避免贴边裁切
                    .padding(.horizontal, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } compactLeading: {
                Image(systemName: "shippingbox.fill")
                    .foregroundStyle(Color(red: 0.62, green: 0.72, blue: 0.86))
            } compactTrailing: {
                Text("\(context.state.pendingCount)")
                    .font(.caption.bold())
                    .foregroundStyle(isOverdue(context)
                                     ? Color(red: 0.85, green: 0.55, blue: 0.35)
                                     : .primary)
            } minimal: {
                Image(systemName: isOverdue(context)
                      ? "exclamationmark.circle.fill" : "shippingbox.fill")
                    .foregroundStyle(Color(red: 0.62, green: 0.72, blue: 0.86))
            }
        }
    }
}


// MARK: - iOS 16 / 17 小组件背景适配

/// containerBackground 是 iOS 17+；iOS 16 用 padding + 背景渐变兜底
/// （系统在 16 上自带小组件边距与圆角裁切）。
struct WidgetBackgroundCompatModifier: ViewModifier {
    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 17, *) {
            content.containerBackground(for: .widget) {
                LinearGradient(
                    colors: [.widgetBackgroundTop, .widgetBackgroundBottom],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing)
            }
        } else {
            content
                .padding()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(
                    LinearGradient(
                        colors: [.widgetBackgroundTop, .widgetBackgroundBottom],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing))
        }
    }
}

extension View {
    func widgetBackgroundCompat() -> some View {
        modifier(WidgetBackgroundCompatModifier())
    }
}
