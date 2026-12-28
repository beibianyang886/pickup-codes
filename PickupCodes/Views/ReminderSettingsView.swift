import SwiftUI
import UIKit
import UserNotifications

struct ReminderSettingsView: View {
    @EnvironmentObject private var store: PickupStore
    @Environment(\.scenePhase) private var phase
    @AppStorage(ReminderService.deadlineKey) private var lead = 60
    @AppStorage(ReminderService.activityPrivacyKey) private var hideActivity = false
    @AppStorage(ReminderService.mergeKey) private var merge = true
    @AppStorage(ReminderService.privacyKey) private var privateMode = false
    @AppStorage(ReminderService.clockKey) private var minute = -1
    @AppStorage("privacy.saveSMS") private var saveSMS = true
    @AppStorage("privacy.exportSMS") private var exportSMS = true
    @AppStorage(ReminderService.activityWindowKey) private var windowEnabled = false
    @AppStorage(ReminderService.activityWindowStartKey) private var windowStart = 17 * 60 + 30
    @AppStorage(ReminderService.activityWindowEndKey) private var windowEnd = 22 * 60
    @State private var denied = false
    @State private var clock = Date()
    @State private var stationHoursCount = StationHoursSettings.load().count

    private var fixedTime: Binding<Bool> {
        Binding(get: { minute >= 0 }, set: { enabled in
            minute = enabled ? 18 * 60 : -1
            refreshClock()
        })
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

    var body: some View {
        Form {
            if denied {
                Section {
                    Text("系统通知已关闭，无法收到取件提醒。")
                    Link("打开系统设置", destination: URL(string: UIApplication.openSettingsURLString)!)
                }
            }
            Section {
                Toggle("固定时刻提醒", isOn: fixedTime)
                if minute >= 0 {
                    DatePicker("提醒时间", selection: $clock, displayedComponents: .hourAndMinute)
                        .onChangeCompat(of: clock) { value in
                            guard minute >= 0 else { return }
                            minute = Calendar.current.component(.hour, from: value) * 60
                                + Calendar.current.component(.minute, from: value)
                        }
                }
                Toggle("合并同站提醒", isOn: $merge)
            } header: {
                Text("待取满 24 / 48 小时")
            } footer: {
                Text("固定时间开启后，在满 24 和 48 小时后的首个指定时刻通知。同站同档位相隔 15 分钟内合并，按较晚时间发送。通知名额紧张时可能跨站汇总。")
            }
            Section {
                Picker("免费保管到期提醒", selection: $lead) {
                    Text("关闭").tag(0)
                    Text("提前 30 分钟").tag(30)
                    Text("提前 1 小时").tag(60)
                    Text("提前 2 小时").tag(120)
                }
            } footer: {
                Text("仅用于有明确截止时间的包裹。提前提醒时刻已过时，改在到期时通知。")
            }
            Section {
                NavigationLink {
                    StationHoursView()
                } label: {
                    HStack {
                        Text("驿站营业时间")
                        Spacer()
                        Text(stationHoursCount > 0 ? "已设 \(stationHoursCount) 个驿站" : "未设置")
                            .foregroundStyle(.secondary)
                    }
                }
            } footer: {
                Text("给驿站设关门时间后，有待取件时每天在关门前提醒，取完自动取消。")
            }
            Section {
                Toggle("灵动岛和锁屏实时活动隐藏码与站名", isOn: $hideActivity)
                Toggle("按取件时段更新灵动岛", isOn: $windowEnabled)
                if windowEnabled {
                    DatePicker("开始", selection: minuteBinding($windowStart), displayedComponents: .hourAndMinute)
                    DatePicker("结束", selection: minuteBinding($windowEnd), displayedComponents: .hourAndMinute)
                    Text(windowStart == windowEnd
                         ? "开始和结束相同，实时活动将不显示。"
                         : "支持跨午夜。停留在前台时按时段更新，后台可能要等再次打开应用或导入包裹后才更新。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Toggle("通知仅显示件数", isOn: $privateMode)
                Toggle("新记录保存短信原文", isOn: $saveSMS)
                Toggle("导出备份包含短信原文", isOn: $exportSMS)
            } header: {
                Text("隐私")
            } footer: {
                Text("通知设置只影响后续本地通知。实时活动隐私不改变桌面小组件。关闭保存不会清除历史短信。截图原图和识别全文始终不保存。")
            }
        }
        .navigationTitle("提醒与隐私")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            refreshClock()
            stationHoursCount = StationHoursSettings.load().count
        }
        .task(id: phase) {
            let settings = await UNUserNotificationCenter.current().notificationSettings()
            denied = settings.authorizationStatus == .denied
        }
        .onChangeCompat(of: hideActivity) { _ in sync() }
        .onChangeCompat(of: windowEnabled) { _ in sync() }
        .onChangeCompat(of: windowStart) { _ in sync() }
        .onChangeCompat(of: windowEnd) { _ in sync() }
        .onChangeCompat(of: lead) { _ in sync() }
        .onChangeCompat(of: minute) { _ in sync() }
        .onChangeCompat(of: merge) { _ in sync() }
        .onChangeCompat(of: privateMode) { _ in sync() }
    }

    private func refreshClock() {
        guard minute >= 0 else { return }
        clock = Calendar.current.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: Date()) ?? Date()
    }

    private func sync() {
        if store.readyToSync { ReminderService.sync(codes: store.codes) }
    }
}
