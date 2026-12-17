import SwiftUI
import SwiftData
import UIKit

struct PickupCodeListView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \PickupCode.createdAt, order: .reverse) private var codes: [PickupCode]

    @State private var showingAdd = false
    @State private var clipboardSuggestion: ParsedPickup?
    @State private var lastCheckedClipboard = ""

    private var pending: [PickupCode] { codes.filter { !$0.isPickedUp } }
    private var done: [PickupCode] { codes.filter { $0.isPickedUp } }

    var body: some View {
        NavigationStack {
            List {
                if let suggestion = clipboardSuggestion {
                    Section {
                        Button {
                            addFromClipboard(suggestion)
                        } label: {
                            Label("剪贴板里有取件码 \(suggestion.code)，点此添加",
                                  systemImage: "doc.on.clipboard")
                        }
                    }
                }

                if pending.isEmpty && done.isEmpty {
                    ContentUnavailableView(
                        "还没有取件码",
                        systemImage: "shippingbox",
                        description: Text("点右上角 + 手动添加，或粘贴取件短信自动解析")
                    )
                }

                if !pending.isEmpty {
                    Section("待取件（\(pending.count)）") {
                        ForEach(pending) { item in
                            NavigationLink {
                                PickupCodeDetailView(item: item)
                            } label: {
                                PickupCodeRow(item: item)
                            }
                            .swipeActions(edge: .trailing) {
                                Button(role: .destructive) {
                                    modelContext.delete(item)
                                } label: {
                                    Label("删除", systemImage: "trash")
                                }
                            }
                            .swipeActions(edge: .leading) {
                                Button {
                                    markPickedUp(item)
                                } label: {
                                    Label("已取", systemImage: "checkmark.circle")
                                }
                                .tint(.green)
                            }
                        }
                    }
                }

                if !done.isEmpty {
                    Section("已取件（\(done.count)）") {
                        ForEach(done) { item in
                            NavigationLink {
                                PickupCodeDetailView(item: item)
                            } label: {
                                PickupCodeRow(item: item)
                            }
                            .swipeActions(edge: .trailing) {
                                Button(role: .destructive) {
                                    modelContext.delete(item)
                                } label: {
                                    Label("删除", systemImage: "trash")
                                }
                            }
                            .swipeActions(edge: .leading) {
                                Button {
                                    item.isPickedUp = false
                                    item.pickedUpAt = nil
                                } label: {
                                    Label("恢复", systemImage: "arrow.uturn.backward")
                                }
                                .tint(.orange)
                            }
                        }
                    }
                }
            }
            .navigationTitle("取件码")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        showingAdd = true
                    } label: {
                        Image(systemName: "plus")
                    }
                }
            }
            .sheet(isPresented: $showingAdd) {
                AddPickupCodeView()
            }
            .onAppear(perform: checkClipboard)
            .onReceive(NotificationCenter.default.publisher(
                for: UIApplication.didBecomeActiveNotification)) { _ in
                checkClipboard()
            }
        }
    }

    private func markPickedUp(_ item: PickupCode) {
        item.isPickedUp = true
        item.pickedUpAt = Date()
    }

    /// 剪贴板里有疑似取件短信时给出添加建议（不自动添加）
    private func checkClipboard() {
        guard let text = UIPasteboard.general.string,
              text != lastCheckedClipboard else { return }
        lastCheckedClipboard = text
        if let parsed = PickupCodeParser.parse(text),
           !codes.contains(where: { $0.code == parsed.code && !$0.isPickedUp }) {
            clipboardSuggestion = parsed
        } else {
            clipboardSuggestion = nil
        }
    }

    private func addFromClipboard(_ parsed: ParsedPickup) {
        let item = PickupCode(code: parsed.code,
                              station: parsed.station,
                              carrier: parsed.carrier,
                              platform: parsed.platform,
                              rawText: UIPasteboard.general.string ?? "")
        modelContext.insert(item)
        clipboardSuggestion = nil
    }
}

struct PickupCodeRow: View {
    let item: PickupCode

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: item.platform.iconName)
                .foregroundStyle(item.isPickedUp ? .gray : .blue)
                .frame(width: 28)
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
                .font(.caption2)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Color.secondary.opacity(0.15))
                .clipShape(Capsule())
        }
        .padding(.vertical, 2)
    }

    private var subtitle: String {
        var parts: [String] = []
        if !item.station.isEmpty { parts.append(item.station) }
        if !item.carrier.isEmpty { parts.append(item.carrier) }
        parts.append(item.createdAt.formatted(date: .abbreviated, time: .shortened))
        return parts.joined(separator: " · ")
    }
}
