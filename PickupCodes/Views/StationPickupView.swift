import SwiftUI
import UIKit

/// 此次取件的范围固定为打开时该组中可见的包裹，状态始终从 Store 获取。
struct StationPickupView: View {
    let group: PickupResults.StationGroup
    @EnvironmentObject private var store: PickupStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var page = 0
    @State private var lastPicked: UUID?
    @State private var boost = false
    @State private var originalBrightness: CGFloat?
    @State private var originalIdle: Bool?
    @State private var feedback = 0

    var body: some View {
        let ids = Set(group.items.map(\.uuid))
        let pending = Set(store.codes.lazy.filter { !$0.isPickedUp && ids.contains($0.uuid) }.map(\.uuid))
        let total = group.items.count
        let current = group.items[page]
        return NavigationStack {
            VStack(spacing: 18) {
                ProgressView(value: Double(total - pending.count), total: Double(total)) {
                    Text("已取 \(total - pending.count) / \(total) 件")
                        .font(.subheadline.weight(.medium))
                }
                .padding(.horizontal, 22)
                if pending.isEmpty {
                    Spacer()
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 68))
                        .foregroundStyle(.green)
                    Text("本站本次取件已完成").font(.title2.bold())
                    Spacer()
                } else {
                    TabView(selection: $page) {
                        ForEach(group.items.indices, id: \.self) { index in
                            let item = group.items[index]
                            ScrollView {
                                VStack(spacing: 18) {
                                    Text("第 \(index + 1) / \(total) 件")
                                        .font(.subheadline.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                    Text(item.code)
                                        .font(.system(size: 68, weight: .bold, design: .monospaced))
                                        .lineLimit(item.code.count > 16 ? 4 : 1)
                                        .minimumScaleFactor(0.22)
                                        .multilineTextAlignment(.center)
                                        .strikethrough(!pending.contains(item.uuid))
                                        .privacySensitive()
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
                                .padding(.vertical, 36)
                                .glassCard(cornerRadius: 28)
                                .padding(16)
                            }
                            .tag(index)
                        }
                    }
                    .tabViewStyle(.page(indexDisplayMode: .never))
                    HStack {
                        Button("上一件") { turn(to: page - 1) }.disabled(page == 0)
                        Spacer()
                        Button("下一件") { turn(to: page + 1) }.disabled(page == total - 1)
                    }
                    .padding(.horizontal, 24)
                    Button {
                        if pending.contains(current.uuid) {
                            store.setPickedUp(id: current.uuid, pickedUp: true)
                            lastPicked = current.uuid
                            feedback += 1
                            for step in 1..<total {
                                let next = (page + step) % total
                                if pending.contains(group.items[next].uuid) {
                                    turn(to: next)
                                    break
                                }
                            }
                        } else {
                            restore(current.uuid)
                        }
                    } label: {
                        Label(pending.contains(current.uuid) ? "已取，下一件" : "恢复待取",
                              systemImage: pending.contains(current.uuid) ? "checkmark.circle" : "arrow.uturn.backward")
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                    }
                    .glassButton(prominent: true)
                    .padding(.horizontal)
                }
                if !pending.isEmpty {
                    Button {
                        UIPasteboard.general.string = current.code
                        feedback += 1
                    } label: {
                        Label("复制本件取件码", systemImage: "doc.on.doc")
                    }
                }
                if let lastPicked {
                    Button("撤销上次取件") { restore(lastPicked) }
                }
                Toggle("本次提亮并保持屏幕常亮", isOn: $boost)
                    .font(.subheadline)
                    .padding(.horizontal, 22)
            }
            .padding(.vertical)
            .background(AppBackground())
            .navigationTitle(group.station)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } }
            }
            .sensoryFeedbackCompat(.success, trigger: feedback)
            .onChangeCompat(of: boost) { active in setScreen(active && phase == .active) }
            .onChangeCompat(of: phase) { state in setScreen(boost && state == .active) }
            .onDisappear { setScreen(false) }
        }
    }

    private func turn(to index: Int) {
        guard group.items.indices.contains(index) else { return }
        withAnimation(reduceMotion ? nil : .pickupSpring) { page = index }
    }

    private func restore(_ id: UUID) {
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
