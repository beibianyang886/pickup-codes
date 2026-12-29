import SwiftUI
import UIKit

struct StationAliasView: View {
    @EnvironmentObject private var store: PickupStore
    @State private var selected: Set<String> = []
    @State private var target = ""
    @State private var extra = ""

    private var names: [String] {
        Set(store.codes.map(\.station).filter { !$0.isEmpty }).sorted()
    }

    private var candidates: [[String]] {
        let groups = Dictionary(grouping: names, by: StationAliases.signature)
        return groups.filter { key, values in
            key.count >= 2 && Set(values.map { store.aliases.name($0) }).count > 1
        }.map { $0.value }.sorted { $0[0] < $1[0] }
    }

    var body: some View {
        Form {
            if !candidates.isEmpty {
                Section("可能是同一驿站") {
                    ForEach(candidates, id: \.self) { group in
                        Button {
                            selected = Set(group)
                            target = group[0]
                        } label: {
                            Label(group.joined(separator: "、"), systemImage: "wand.and.stars")
                        }
                    }
                }
            }
            Section {
                TextField("统一显示名称，例如小区东门", text: $target)
                TextField("另加一个原站名（可选）", text: $extra)
                Button("保存分组 · 已选 \(selected.count) 个站名") {
                    // 营业时间随别名迁移：改名前的关门设置不能失效。
                    let sources = Array(selected) + [extra]
                    let oldKeys = sources.map {
                        StationHoursSettings.key(for: $0, aliases: store.aliases)
                    }
                    store.aliases.assign(sources, to: target)
                    StationHoursSettings.migrate(
                        from: oldKeys,
                        to: StationHoursSettings.key(for: target, aliases: store.aliases),
                        name: target.trimmingCharacters(in: .whitespacesAndNewlines))
                    selected.removeAll()
                    extra = ""
                    target = ""
                    sync()
                }
                .disabled(target.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                          (selected.isEmpty && extra.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
            } footer: {
                Text("选中下方原站名，填写统一名称再保存。当前和以后收到的包裹会一起显示。别名仅存本机，原站名和取件码不变。")
            }
            Section("原站名") {
                ForEach(names, id: \.self) { name in
                    Button {
                        if selected.contains(name) { selected.remove(name) }
                        else { selected.insert(name) }
                    } label: {
                        Label(name, systemImage: selected.contains(name) ? "checkmark.circle.fill" : "circle")
                    }
                }
            }
            if !store.aliases.names.isEmpty {
                Section("已设置 · 左滑解除") {
                    ForEach(store.aliases.names.keys.sorted(), id: \.self) { key in
                        HStack {
                            Text(key)
                            Spacer()
                            Text(store.aliases.names[key] ?? "").foregroundStyle(.secondary)
                        }
                        .swipeActions {
                            Button("解除", role: .destructive) {
                                let destination = store.aliases.names[key] ?? ""
                                store.aliases.names.removeValue(forKey: key)
                                // 该别名再无其他原站名时，营业时间迁回原站名，
                                // 关门提醒不因解除别名消失。
                                if !destination.isEmpty,
                                   !store.aliases.names.values.contains(destination) {
                                    StationHoursSettings.migrate(
                                        from: [PickupCode.normalizedStation(destination)],
                                        to: key, name: key)
                                }
                                sync()
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("驿站别名")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func sync() {
        if store.readyToSync { ReminderService.sync(codes: store.codes) }
    }
}

struct DeadlinePicker: View {
    @Binding var date: Date?

    var body: some View {
        Toggle("免费保管截止时间", isOn: Binding(
            get: { date != nil },
            set: { date = $0 ? Date().addingTimeInterval(12 * 3600) : nil }
        ))
        if let date {
            DatePicker("截止", selection: Binding(get: { date }, set: { self.date = $0 }),
                       displayedComponents: [.date, .hourAndMinute])
            Text("请以柜机通知为准，不确定时可关闭。")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct DeadlineLabel: View {
    let date: Date
    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let left = date.timeIntervalSince(context.date)
            let minutes = max(1, Int(ceil(left / 60)))
            Label(left <= 0 ? "已过免费期" : "免费剩余 \(minutes / 60) 小时 \(minutes % 60) 分",
                  systemImage: "clock")
                .font(.caption.weight(.medium)).monospacedDigit()
                .foregroundStyle(left <= 0 ? Color.red : (left < 7200 ? Color.orange : AppPalette.accent))
        }
    }
}

struct PickupShareView: View {
    let batch: PickupShare
    @Environment(\.dismiss) private var dismiss
    @State private var copied = false
    @State private var images: [UIImage] = []
    @State private var showingImages = false
    @State private var failed = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Label("取件码可用于领取包裹，请只发给可信的人。", systemImage: "lock.shield")
                        .font(.footnote).foregroundStyle(.secondary)
                    Text(batch.text)
                        .font(.system(.body, design: .monospaced))
                        .textSelection(.enabled)
                        .lineSpacing(6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(18)
                        .glassCard(cornerRadius: 22)
                    HStack {
                        Button {
                            UIPasteboard.general.string = batch.text
                            copied = true
                        } label: {
                            Label(copied ? "已复制" : "复制", systemImage: "doc.on.doc")
                        }.glassButton()
                        Spacer()
                        ShareLink(item: batch.text) {
                            Label("分享文字", systemImage: "square.and.arrow.up")
                        }.glassButton()
                    }
                    Button { makeImages() } label: {
                        Label("生成并分享长图", systemImage: "photo")
                            .frame(maxWidth: .infinity)
                    }.glassButton(prominent: true)
                    .disabled(batch.items.count > 100)
                    Text("仅含站名、柜号、快递公司和取件码。每 10 件分为一张图，单次最多 100 件。")
                        .font(.caption).foregroundStyle(.secondary)
                    if failed { Text("图片生成失败，请改用文字分享。").foregroundStyle(.red) }
                }.padding()
            }
            .navigationTitle("分享 \(batch.items.count) 件待取包裹")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
            .sheet(isPresented: $showingImages, onDismiss: { images = [] }) {
                ImageShareSheet(images: images)
            }
        }
    }

    @MainActor private func makeImages() {
        let rows = batch.items
        guard !rows.isEmpty, rows.count <= 100 else { failed = true; return }
        var rendered: [UIImage] = []
        for start in stride(from: 0, to: rows.count, by: 10) {
            let page = Array(rows[start..<min(start + 10, rows.count)])
            let renderer = ImageRenderer(content: SharePoster(rows: page, page: start / 10 + 1,
                                                               total: rows.count))
            renderer.scale = 2
            guard let image = renderer.uiImage else { failed = true; return }
            rendered.append(image)
        }
        images = rendered
        showingImages = true
    }
}

private struct SharePoster: View {
    let rows: [PickupCode]
    let page: Int
    let total: Int
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("取件通").font(.system(size: 25, weight: .bold))
                Spacer()
                Text("共 \(total) 件  ·  \(page) / \((total + 9) / 10)").font(.system(size: 15))
            }.foregroundStyle(Color(red: 0.16, green: 0.34, blue: 0.53))
            ForEach(rows) { item in
                VStack(alignment: .leading, spacing: 6) {
                    Text([item.station.isEmpty ? item.platformRaw : item.station, item.locker, item.carrier]
                        .filter { !$0.isEmpty }.map(PickupShare.safe).joined(separator: " · "))
                        .font(.system(size: 16)).foregroundStyle(.secondary)
                    Text(PickupShare.safe(item.code))
                        .font(.system(size: 28, weight: .bold, design: .monospaced))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(16).frame(maxWidth: .infinity, alignment: .leading)
                .background(.white, in: RoundedRectangle(cornerRadius: 16))
            }
        }
        .padding(22).frame(width: 390).fixedSize(horizontal: false, vertical: true)
        .background(Color(red: 0.92, green: 0.95, blue: 0.98))
        .environment(\.colorScheme, .light)
    }
}

private struct ImageShareSheet: UIViewControllerRepresentable {
    let images: [UIImage]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: images, applicationActivities: nil)
    }
    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
