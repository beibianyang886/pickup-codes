import SwiftUI
import UIKit

/// 取件码详情：大字展示，方便在驿站出示（液态玻璃大卡片）
struct PickupCodeDetailView: View {
    /// 入口传入的记录快照；展示以 Store 里的最新值为准（标记已取即时刷新）。
    let initialItem: PickupCode
    @EnvironmentObject private var store: PickupStore
    @Environment(\.dismiss) private var dismiss

    private var item: PickupCode {
        store.item(id: initialItem.uuid) ?? initialItem
    }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @AppStorage(ReminderService.enabledKey) private var reminders = true
    @State private var editing = false
    @State private var confirmDelete = false
    @State private var copied = false
    @State private var appeared = false
    @State private var copyFeedback = 0
    @State private var actionFeedback = 0

    var body: some View {
        ZStack {
            AppBackground()
            ScrollView {
                VStack(spacing: 24) {
                    codeCard
                    if !item.isPickedUp, let date = item.freeUntil {
                        DeadlineLabel(date: date)
                        Text(date.formatted(date: .abbreviated, time: .shortened)).font(.footnote)
                    }
                    actionButtons
                    if !item.isPickedUp && reminders { snoozeButton }
                    infoCard
                    deleteButton
                }
                .padding()
            }
            .scrollEdgeFade()
        }
        .navigationTitle("取件码详情")
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("编辑") { editing = true }
            }
        }
        .sheet(isPresented: $editing) { AddPickupCodeView(editing: item) }
        .navigationBarTitleDisplayMode(.inline)
        .sensoryFeedbackCompat(.success, trigger: copyFeedback)
        .sensoryFeedbackCompat(.impactMedium, trigger: actionFeedback)
        .confirmationDialog("将 \(item.code) 移入最近删除？", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("删除", role: .destructive) {
                // 走 perform 出撤销条，与列表删除一致
                store.perform("已移入最近删除", ids: [item.uuid]) {
                    store.delete(id: item.uuid)
                }
                dismiss()
            }
            Button("取消", role: .cancel) {}
        }
        .task(id: copyFeedback) {
            guard copied else { return }
            do { try await Task.sleep(for: .seconds(1.6)) } catch { return }
            withAnimation(reduceMotion ? nil : .pickupSpring) { copied = false }
        }
        .onAppear {
            if reduceMotion { appeared = true; return }
            withAnimation(.spring(response: 0.55, dampingFraction: 0.72)) {
                appeared = true
            }
        }
    }

    /// 大字码玻璃容器：入场弹性缩放，中性玻璃，平台只以小图标 + 标签点缀
    @ViewBuilder
    private var codeCard: some View {
        let content = VStack(spacing: 10) {
            HStack(spacing: 8) {
                PlatformIconView(platform: item.platform,
                                 station: item.station,
                                 size: 28,
                                 muted: item.isPickedUp)
                Text(item.platform.rawValue)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
            }
            Text(item.code)
                .font(.system(size: 56, weight: .bold, design: .monospaced))
                .minimumScaleFactor(0.35)
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .foregroundStyle(item.isPickedUp ? Color.gray : Color.primary)
                .strikethrough(item.isPickedUp)
                .contentTransition(.numericText())
                .privacySensitive()
            if !item.station.isEmpty {
                Text(item.station)
                    .font(.title3.weight(.medium))
                    .multilineTextAlignment(.center)
            }
            if !item.carrier.isEmpty {
                Text(item.carrier)
                    .foregroundStyle(.secondary)
            }
            if !item.locker.isEmpty {
                Text(item.locker)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(AppPalette.accent)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                    .background(AppPalette.accent.opacity(0.12), in: Capsule())
                    .accessibilityLabel("柜号 \(item.locker)")
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 36)
        .padding(.horizontal, 16)

        Group {
            if #available(iOS 26, *) {
                GlassEffectContainer(spacing: 12) {
                    content.glassCard(cornerRadius: 28)
                }
            } else {
                content.glassCard(cornerRadius: 28)
            }
        }
        .scaleEffect(appeared ? 1 : 0.88)
        .opacity(appeared ? 1 : 0)
        .offset(y: appeared ? 0 : 28)
        .animation(reduceMotion ? nil : .pickupSpring, value: item.isPickedUp)
    }

    private var actionButtons: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 12)) : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            Button {
                UIPasteboard.general.string = item.code
                withAnimation(reduceMotion ? nil : .pickupSpring) { copied = true }
                copyFeedback += 1
            } label: {
                Label(copied ? "已复制" : "复制取件码",
                      systemImage: copied ? "checkmark" : "doc.on.doc")
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .symbolReplaceTransition()
            }
            .glassButton(tint: AppPalette.accent)

            Button {
                withAnimation(reduceMotion ? nil : .pickupSpring) {
                    store.togglePickedUp(id: item.uuid)
                }
                actionFeedback += 1
            } label: {
                Label(item.isPickedUp ? "恢复待取" : "标记已取",
                      systemImage: item.isPickedUp ? "arrow.uturn.backward" : "checkmark.circle")
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .symbolReplaceTransition()
            }
            .glassButton(prominent: true, tint: AppPalette.accent)
        }
        .opacity(appeared ? 1 : 0)
        .offset(y: appeared ? 0 : 20)
        .animation(reduceMotion ? nil : .spring(response: 0.5, dampingFraction: 0.8).delay(0.08),
                   value: appeared)
    }

    private var snoozeButton: some View {
        Menu {
            ForEach([30, 60, 180], id: \.self) { minutes in
                Button("\(minutes) 分钟后提醒") {
                    store.update(id: item.uuid) {
                        $0.snoozedUntil = Date().addingTimeInterval(Double(minutes * 60))
                    }
                    actionFeedback += 1
                }
            }
            if let date = item.snoozedUntil, date > Date() {
                Button("取消稍后提醒", role: .destructive) {
                    store.update(id: item.uuid) { $0.snoozedUntil = nil }
                    actionFeedback += 1
                }
            }
        } label: {
            if let date = item.snoozedUntil, date > Date() {
                Label("已设提醒 \(date.formatted(date: .abbreviated, time: .shortened))", systemImage: "bell.badge")
            } else {
                Label("稍后提醒", systemImage: "bell")
            }
        }
    }

    private var infoCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            infoRow("添加时间", item.createdAt.formatted(date: .abbreviated, time: .shortened))
            if item.aiParsed {
                infoRow("解析方式", "AI 解析")
            }
            if let pickedUpAt = item.pickedUpAt {
                infoRow("取件时间", pickedUpAt.formatted(date: .abbreviated, time: .shortened))
            }
            if !item.note.isEmpty {
                infoRow("备注", item.note)
            }
            if !item.rawText.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("原始短信")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(item.rawText)
                        .privacySensitive()
                        .font(.footnote)
                        .textSelection(.enabled)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .glassCard(cornerRadius: 20)
        .opacity(appeared ? 1 : 0)
        .offset(y: appeared ? 0 : 20)
        .animation(reduceMotion ? nil : .spring(response: 0.5, dampingFraction: 0.8).delay(0.16),
                   value: appeared)
    }

    private var deleteButton: some View {
        Button(role: .destructive) {
            confirmDelete = true
        } label: {
            Label("删除这条取件码", systemImage: "trash")
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
        }
        .glassButton(tint: Color(red: 0.72, green: 0.32, blue: 0.32))
        .padding(.top, 4)
    }

    private func infoRow(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 70, alignment: .leading)
            Text(value)
                .font(.subheadline)
            Spacer()
        }
    }
}
