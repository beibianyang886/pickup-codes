import SwiftUI
import UIKit

/// 本次取件使用打开时全站的待取清单，取件状态始终从 Store 获取。
struct StationPickupView: View {
    let group: PickupResults.StationGroup
    @EnvironmentObject private var store: PickupStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.verticalSizeClass) private var verticalSize
    @State private var advancing = false
    @State private var copied: UUID?
    @State private var page = 0
    @State private var lastPicked: UUID?
    @State private var boost = false
    @State private var originalBrightness: CGFloat?
    @State private var originalIdle: Bool?
    @State private var feedback = 0
    /// 合卡核销模式：同驿站多件合成一张卡逐个划掉（与逐件大字出示切换）
    @State private var combined = false

    var body: some View {
        let ids = Set(group.items.map(\.uuid))
        let pending = Set(store.codes.lazy.filter { !$0.isPickedUp && ids.contains($0.uuid) }.map(\.uuid))
        let total = group.items.count
        let current = group.items[page]
        let compact = verticalSize == .compact
        return NavigationStack {
            VStack(spacing: compact ? 4 : 10) {
                ProgressView(value: Double(total - pending.count), total: Double(total)) {
                    Text("已取 \(total - pending.count) / \(total) 件")
                        .monospacedDigit()
                        .font(.subheadline.weight(.medium))
                }
                .padding(.horizontal, 22)
                Picker("取件方式", selection: $combined) {
                    Text("逐件出示").tag(false)
                    Text("合卡核销").tag(true)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 22)
                if combined {
                    StationCombinedCardView(items: group.items, store: store,
                                            stationName: group.station)
                } else if pending.isEmpty {
                    Spacer()
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 68))
                        .foregroundStyle(.green)
                    Text("本次清单已取完").font(.title2.bold())
                    Text("共 \(total) 件").foregroundStyle(.secondary)
                    Spacer()
                } else {
                    TabView(selection: $page) {
                        ForEach(group.items.indices, id: \.self) { index in
                            let item = group.items[index]
                            ScrollView {
                                VStack(spacing: compact ? 4 : 16) {
                                    Text("第 \(index + 1) / \(total) 件")
                                        .font(.subheadline.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                    Text(item.code)
                                        .font(.system(size: compact ? 48 : 68, weight: .bold, design: .monospaced))
                                        .lineLimit(item.code.count > 16 ? 4 : 1)
                                        .minimumScaleFactor(0.22)
                                        .multilineTextAlignment(.center)
                                        .strikethrough(!pending.contains(item.uuid))
                                        .privacySensitive()
                                        .accessibilityLabel(([item.locker, item.carrier]
                                        .filter { !$0.isEmpty } + ["取件码 " + item.code.map { String($0) }.joined(separator: " ")])
                                        .joined(separator: "，"))
                                    if !item.locker.isEmpty {
                                        HStack(spacing: 5) {
                                            Image(systemName: "archivebox.fill")
                                                .font(.system(size: 15, weight: .semibold))
                                            Text(item.locker)
                                                .font(.title3.weight(.semibold))
                                                .lineLimit(1)
                                        }
                                        .foregroundStyle(AppPalette.accent)
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 6)
                                        .background(AppPalette.badge, in: Capsule())
                                        .fixedSize()
                                    }
                                    Text([item.carrier, item.platformRaw, item.note].filter { !$0.isEmpty }
                                        .joined(separator: " · "))
                                        .multilineTextAlignment(.center)
                                        .foregroundStyle(.secondary)
                                    if !pending.contains(item.uuid) {
                                        Label("已取件", systemImage: "checkmark.circle")
                                    }
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.horizontal, 12)
                                .padding(.vertical, compact ? 4 : 24)
                                .glassCard(cornerRadius: 28)
                                .padding(compact ? 4 : 12)
                            }
                            .tag(index)
                        }
                    }
                    .tabViewStyle(.page(indexDisplayMode: .never))
                    .allowsHitTesting(!advancing)
                    .onChangeCompat(of: page) { _ in copied = nil }
                    HStack {
                        Button { turn(to: page - 1) } label: {
                            Image(systemName: "chevron.left").frame(width: 44, height: 44)
                        }
                        .accessibilityLabel("上一件")
                        .disabled(page == 0)
                        Spacer()
                        Button {
                            UIPasteboard.general.string = current.code
                            copied = current.uuid
                            feedback += 1
                        } label: {
                            Label(copied == current.uuid ? "已复制" : "复制取件码",
                                  systemImage: copied == current.uuid ? "checkmark" : "doc.on.doc")
                                .frame(minHeight: 44)
                        }
                        .disabled(!pending.contains(current.uuid))
                        Spacer()
                        Button { turn(to: page + 1) } label: {
                            Image(systemName: "chevron.right").frame(width: 44, height: 44)
                        }
                        .accessibilityLabel("下一件")
                        .disabled(page == total - 1)
                    }
                    .padding(.horizontal, 20)
                    .disabled(advancing)
                    Button {
                        guard !advancing else { return }
                        if pending.contains(current.uuid) {
                            guard store.item(id: current.uuid)?.isPickedUp == false else { return }
                            advancing = true
                            copied = nil
                            store.setPickedUp(id: current.uuid, pickedUp: true)
                            lastPicked = current.uuid
                            feedback += 1
                            if let next = group.nextPending(after: page, pending: pending) { turn(to: next) }
                        } else {
                            restore(current.uuid)
                        }
                    } label: {
                        Label(pending.contains(current.uuid)
                              ? (pending.count == 1 ? "已取，完成本次取件" : "已取，下一件") : "恢复待取",
                              systemImage: pending.contains(current.uuid) ? "checkmark.circle" : "arrow.uturn.backward")
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .glassButton(prominent: true)
                    .padding(.horizontal)
                    .disabled(advancing)
                }
                Button {
                    if let lastPicked { restore(lastPicked) }
                } label: {
                    Label("撤销上次取件", systemImage: "arrow.uturn.backward")
                        .frame(minHeight: 44)
                }
                .disabled(lastPicked == nil || combined)
                .opacity(lastPicked == nil || combined ? 0 : 1)
                .accessibilityHidden(lastPicked == nil)
            }
            .padding(.vertical, compact ? 0 : 8)
            .background(AppBackground())
            .navigationTitle(group.station)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { boost.toggle() } label: {
                        Image(systemName: boost ? "sun.max.fill" : "sun.max")
                    }
                    .accessibilityLabel("提亮并保持屏幕常亮")
                    .accessibilityValue(boost ? "已开启" : "已关闭")
                }
                ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } }
            }
            .task(id: advancing) {
                guard advancing else { return }
                // 取件按钮的位置固定。翻页期间挡住第二次点击，撤销始终可用。
                do { try await Task.sleep(for: .milliseconds(420)) } catch { return }
                advancing = false
            }
            .task(id: copied) {
                guard copied != nil else { return }
                do { try await Task.sleep(for: .seconds(1.5)) } catch { return }
                copied = nil
            }
            .sensoryFeedbackCompat(.success, trigger: feedback)
            .onChangeCompat(of: boost) { active in setScreen(active && phase == .active) }
            .onChangeCompat(of: phase) { state in setScreen(boost && state == .active) }
            .onDisappear { setScreen(false) }
        }
    }

    private func turn(to index: Int) {
        guard group.items.indices.contains(index) else { return }
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.22)) { page = index }
    }

    private func restore(_ id: UUID) {
        advancing = false
        copied = nil
        store.setPickedUp(id: id, pickedUp: false)
        if let index = group.items.firstIndex(where: { $0.uuid == id }) { turn(to: index) }
        if lastPicked == id { lastPicked = nil }
    }

    private func setScreen(_ active: Bool) {
        if active && originalBrightness == nil {
            originalBrightness = UIScreen.main.brightness
            originalIdle = UIApplication.shared.isIdleTimerDisabled
            UIApplication.shared.isIdleTimerDisabled = true
            UIScreen.main.brightness = 1
        } else if !active, let brightness = originalBrightness {
            UIScreen.main.brightness = brightness
            UIApplication.shared.isIdleTimerDisabled = originalIdle ?? false
            originalBrightness = nil
            originalIdle = nil
        }
    }
}
