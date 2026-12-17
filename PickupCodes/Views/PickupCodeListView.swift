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

    private var pending: [PickupCode] { codes.filter { !$0.isPickedUp } }
    private var done: [PickupCode] { codes.filter { $0.isPickedUp } }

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
                                        leadingTint: .green) {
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
                                        leadingTint: .orange) {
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
            .navigationTitle("取件码")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        showingAdd = true
                    } label: {
                        Image(systemName: "plus")
                    }
                    .glassButton(prominent: true, tint: .blue)
                    .accessibilityLabel("添加取件码")
                }
            }
            .sheet(isPresented: $showingAdd) {
                AddPickupCodeView()
                    .presentationDragIndicator(.visible)
            }
            .sensoryFeedback(.success, trigger: feedbackTrigger)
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
                    .foregroundStyle(
                        LinearGradient(colors: [.blue, .purple],
                                       startPoint: .topLeading,
                                       endPoint: .bottomTrailing))
                Image(systemName: "qrcode")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(7)
                    .glassCard(cornerRadius: 12, tint: .orange)
                    .offset(x: 44, y: 34)
            }
            .frame(width: 132, height: 132)
            .glassCard(cornerRadius: 66, tint: .blue)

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
            .glassButton(prominent: true, tint: .blue)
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
        NavigationLink {
            PickupCodeDetailView(item: item)
        } label: {
            PickupCodeRow(item: item)
        }
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
        .listRowInsets(EdgeInsets(top: 5, leading: 16, bottom: 5, trailing: 16))
        .transition(.asymmetric(
            insertion: .move(edge: .top).combined(with: .opacity),
            removal: .move(edge: .leading).combined(with: .opacity)))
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
                .foregroundStyle(.blue)
            ForEach(clipboardCandidates) { candidate in
                HStack(spacing: 10) {
                    Image(systemName: candidate.platform.iconName)
                        .foregroundStyle(candidate.platform.tintColor)
                        .frame(width: 36, height: 36)
                        .glassCard(cornerRadius: 11, tint: candidate.platform.tintColor)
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
                .glassButton(prominent: true, tint: .blue)
                Button("忽略") {
                    dismissClipboardCandidates()
                }
                .glassButton(tint: .gray)
            }
        }
        .padding(14)
        .glassCard(cornerRadius: 20, tint: .blue)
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
            Image(systemName: item.platform.iconName)
                .font(.title3)
                .foregroundStyle(item.isPickedUp ? .gray : item.platform.tintColor)
                .frame(width: 44, height: 44)
                .glassCard(cornerRadius: 14,
                           tint: item.isPickedUp ? nil : item.platform.tintColor)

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
            Text(item.platform.rawValue)
                .font(.caption2.weight(.medium))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .glassCard(cornerRadius: 999,
                           tint: item.isPickedUp ? nil : item.platform.tintColor)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .glassCard(cornerRadius: 20,
                   tint: item.isPickedUp ? nil : item.platform.tintColor,
                   interactive: true)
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
