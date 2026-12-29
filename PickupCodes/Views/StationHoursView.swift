import SwiftUI

/// 驿站营业时间设置：给驿站设关门时间（可含开门时间）与提前量，
/// 有待取件时每天在关门前提前量时刻发本地通知（见 ReminderService）。
///
/// 列表 = 当前有待取件的驿站 ∪ 已设置的驿站，按别名归一后的
/// 驿站名对键；点进编辑页改时间 / 提前量，左滑或编辑页内删除。
struct StationHoursView: View {
    @EnvironmentObject private var store: PickupStore
    @State private var table: [String: StationHours] = StationHoursSettings.load()

    private struct Row: Identifiable {
        let key: String
        let name: String
        let pendingCount: Int
        // 改别名前按原站名存的营业时间键，查表回退用。
        var originalKeys: [String] = []
        var id: String { key }
    }

    private func hours(for row: Row) -> StationHours? {
        StationClosingReminder.hours(key: row.key, originalKeys: row.originalKeys, in: table)
    }

    private var rows: [Row] {
        let pending = StationClosingReminder.pendingStations(store.codes, aliases: store.aliases)
        var result = pending.map {
            Row(key: $0.key, name: $0.name, pendingCount: $0.count, originalKeys: $0.originalKeys)
        }
        // 原站名键的设置已归入别名行，不再单独列一行孤儿设置。
        let pendingKeys = Set(pending.flatMap { [$0.key] + $0.originalKeys })
        // 已设置但当前无待取件的驿站也列出，方便改时间或删除。
        for (key, hours) in table where !pendingKeys.contains(key) {
            result.append(Row(key: key,
                              name: hours.name.isEmpty ? key : hours.name,
                              pendingCount: 0))
        }
        return result.sorted {
            if ($0.pendingCount > 0) != ($1.pendingCount > 0) { return $0.pendingCount > 0 }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }

    var body: some View {
        Form {
            Section {
                if rows.isEmpty {
                    Text("还没有待取件的驿站。导入取件码后，可在这里给驿站设置关门时间。")
                        .foregroundStyle(.secondary)
                }
                ForEach(rows) { row in
                    NavigationLink {
                        StationHoursEditorView(key: row.key, name: row.name,
                                               originalKeys: row.originalKeys)
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(row.name)
                                Text(subtitle(for: row))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if let hours = hours(for: row) {
                                Text("\(hours.closeText) 关门")
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                            } else {
                                Text("未设置")
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .onDelete { offsets in
                    let current = rows
                    for index in offsets {
                        table.removeValue(forKey: current[index].key)
                        for originalKey in current[index].originalKeys {
                            table.removeValue(forKey: originalKey)
                        }
                    }
                    saveAndSync()
                }
            } header: {
                Text("驿站营业时间")
            } footer: {
                Text("设置后，该驿站有待取件时，每天在关门前提前量时刻提醒；取完自动取消，无待取不提醒。开门时间仅作记录展示。")
            }
        }
        .navigationTitle("驿站营业时间")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { table = StationHoursSettings.load() }
    }

    private func subtitle(for row: Row) -> String {
        var parts: [String] = []
        if row.pendingCount > 0 { parts.append("\(row.pendingCount) 件待取") }
        if let hours = hours(for: row) {
            if let open = hours.openMinute {
                parts.append("\(StationHours.clockText(open)) 开门")
            }
            parts.append("提前 \(hours.leadMinutes) 分钟提醒")
        }
        return parts.isEmpty ? "暂无待取件" : parts.joined(separator: " · ")
    }

    private func saveAndSync() {
        StationHoursSettings.save(table)
        if store.readyToSync { ReminderService.sync(codes: store.codes) }
    }
}

/// 单个驿站的营业时间编辑：开关即设置 / 删除，改动即时保存并重排通知。
private struct StationHoursEditorView: View {
    @EnvironmentObject private var store: PickupStore
    @Environment(\.dismiss) private var dismiss
    let key: String
    let name: String
    var originalKeys: [String] = []

    @State private var enabled = false
    @State private var hasOpen = false
    @State private var openMinute = 8 * 60
    @State private var closeMinute = 21 * 60 + 30
    @State private var leadMinutes = 30
    @State private var loaded = false

    var body: some View {
        Form {
            Section {
                Toggle("关门提醒", isOn: $enabled)
                if enabled {
                    DatePicker("关门时间", selection: minuteBinding($closeMinute),
                               displayedComponents: .hourAndMinute)
                    Picker("提前提醒", selection: $leadMinutes) {
                        Text("提前 15 分钟").tag(15)
                        Text("提前 30 分钟").tag(30)
                        Text("提前 60 分钟").tag(60)
                        if ![15, 30, 60].contains(leadMinutes) {
                            Text("提前 \(leadMinutes) 分钟").tag(leadMinutes)
                        }
                    }
                    Toggle("记录开门时间", isOn: $hasOpen)
                    if hasOpen {
                        DatePicker("开门时间", selection: minuteBinding($openMinute),
                                   displayedComponents: .hourAndMinute)
                    }
                }
            } footer: {
                Text(enabled
                     ? "每天 \(StationHours.clockText(closeMinute - leadMinutes)) 提醒（\(StationHours.clockText(closeMinute)) 关门前 \(leadMinutes) 分钟），只要该站还有待取件。关门时间可设为凌晨，如 00:30。"
                     : "开启后，该驿站有待取件时会在关门前提醒你。")
            }
            if enabled {
                Section {
                    Button("删除该驿站设置", role: .destructive) {
                        enabled = false
                        persist()
                        dismiss()
                    }
                }
            }
        }
        .navigationTitle(name)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { loadOnce() }
        .onChangeCompat(of: enabled) { _ in persist() }
        .onChangeCompat(of: hasOpen) { _ in persist() }
        .onChangeCompat(of: openMinute) { _ in persist() }
        .onChangeCompat(of: closeMinute) { _ in persist() }
        .onChangeCompat(of: leadMinutes) { _ in persist() }
    }

    private func minuteBinding(_ value: Binding<Int>) -> Binding<Date> {
        Binding(get: {
            Calendar.current.date(bySettingHour: value.wrappedValue / 60,
                                  minute: value.wrappedValue % 60, second: 0, of: Date()) ?? Date()
        }, set: { date in
            value.wrappedValue = Calendar.current.component(.hour, from: date) * 60
                + Calendar.current.component(.minute, from: date)
        })
    }

    private func loadOnce() {
        guard !loaded else { return }
        loaded = true
        guard let hours = StationClosingReminder.hours(
            key: key, originalKeys: originalKeys, in: StationHoursSettings.load()) else { return }
        enabled = true
        hasOpen = hours.openMinute != nil
        openMinute = hours.openMinute ?? openMinute
        closeMinute = hours.closeMinute
        leadMinutes = hours.leadMinutes
    }

    /// 改动即时落盘并重排通知；初次载入回填状态时不触发保存。
    private func persist() {
        guard loaded else { return }
        var table = StationHoursSettings.load()
        // 保存时统一写当前键并清掉原站名旧键，同站只留一份设置。
        for originalKey in originalKeys where originalKey != key {
            table.removeValue(forKey: originalKey)
        }
        if enabled {
            table[key] = StationHours(name: name,
                                      openMinute: hasOpen ? openMinute : nil,
                                      closeMinute: closeMinute,
                                      leadMinutes: leadMinutes)
        } else {
            table.removeValue(forKey: key)
        }
        StationHoursSettings.save(table)
        if store.readyToSync { ReminderService.sync(codes: store.codes) }
    }
}
