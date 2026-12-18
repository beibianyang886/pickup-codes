import SwiftUI
import UniformTypeIdentifiers

struct RecoveryView: View {
    @EnvironmentObject private var store: PickupStore
    @State private var picking = false
    @State private var exporting = false
    @State private var original: BackupDocument?
    @State private var backup: BackupService.BackupFile?
    @State private var message = ""
    @State private var confirmClear = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Label("暂时无法读取取件记录", systemImage: "externaldrive.badge.exclamationmark")
                        .font(.headline)
                    Text("原文件和已有提醒已保留。请先解锁设备，确认存储空间充足后重试。恢复前暂停新增和自动导入。")
                    Button("重新读取") {
                        store.retryLoad()
                        if store.needsRecovery { message = "仍无法读取，可选择之前导出的备份。" }
                    }
                }
                Section {
                    Button("导出原始文件") {
                        do {
                            original = BackupDocument(data: try store.originalDataForRecovery())
                            exporting = true
                        } catch {
                            message = "无法读取原文件，请解锁设备后重试。"
                        }
                    }
                    Button("选择 JSON 备份恢复") { picking = true }
                    if let backup {
                        Button("保留原文件并恢复（备份共 \(backup.items.count) 条，无效条目自动跳过）") {
                            do { try store.recover(from: backup) }
                            catch { message = "恢复失败。请检查备份是否完整、设备是否有足够空间。" }
                        }
                    }
                    if !message.isEmpty { Text(message).foregroundStyle(.secondary) }
                    Button("保留原文件副本，清空重新开始", role: .destructive) {
                        confirmClear = true
                    }
                } footer: {
                    Text("原始文件可能包含短信原文，请妥善保管。恢复时先复制原文件，复制失败不会写入。恢复完成后，请重新发送此前未导入的短信。")
                }
            }
            .navigationTitle("数据恢复")
            .confirmationDialog("清空全部记录重新开始？",
                                isPresented: $confirmClear,
                                titleVisibility: .visible) {
                Button("清空重新开始", role: .destructive) {
                    do { try store.clearAfterRecovery() }
                    catch { message = "清空失败，请检查存储空间后重试。" }
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("损坏的原文件会先复制保留，之后仍可凭副本或备份找回；当前列表将从空开始。")
            }
            .fileExporter(isPresented: $exporting, document: original,
                          contentType: .json, defaultFilename: "取件通原始数据") { result in
                original = nil
                switch result {
                case .success: message = "原始文件已导出。"
                case .failure: message = "导出失败或已取消。"
                }
            }
            .fileImporter(isPresented: $picking, allowedContentTypes: [.json]) { result in
                guard case .success(let url) = result else { return }
                backup = nil
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                if let data = try? Data(contentsOf: url), let file = BackupService.decode(data), !file.items.isEmpty {
                    backup = file
                    message = ""
                } else {
                    message = "请选择有效且非空的取件通备份。"
                }
            }
        }
    }
}

struct RecentlyDeletedView: View {
    @EnvironmentObject private var store: PickupStore
    @State private var confirmRestore = false
    @State private var confirmPurge = false
    @State private var purgeItem: PickupCode?

    var body: some View {
        List {
            Section {
                if store.deleted.isEmpty {
                    Text("暂无最近删除的取件码").foregroundStyle(.secondary)
                } else {
                    ForEach(store.deleted) { item in
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.code).font(.headline.monospaced()).privacySensitive()
                                Text(item.station.isEmpty ? item.platformRaw : item.station)
                                if let date = item.deletedAt {
                                    Text("将于 \(date.addingTimeInterval(30 * 86400).formatted(date: .abbreviated, time: .shortened)) 到期")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            Button("恢复") { store.restore(ids: [item.uuid]) }
                                .buttonStyle(.bordered)
                            Button(role: .destructive) {
                                purgeItem = item
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.bordered)
                            .accessibilityLabel("彻底删除 \(item.code)")
                        }
                    }
                }
            } footer: {
                Text("删除后保留 30 天，期间不提醒、不导出。恢复会保留原取件状态。")
            }
            if !store.deleted.isEmpty {
                Button("全部恢复") { confirmRestore = true }
                Button("全部彻底删除", role: .destructive) { confirmPurge = true }
            }
        }
        .navigationTitle("最近删除")
        .onAppear { store.expireTrash() }
        .confirmationDialog("彻底删除这条取件记录？",
                            isPresented: Binding(get: { purgeItem != nil }, set: { if !$0 { purgeItem = nil } }),
                            titleVisibility: .visible, presenting: purgeItem) { item in
            Button("彻底删除 \(item.code)", role: .destructive) {
                store.permanentlyDelete(ids: [item.uuid])
            }
            Button("取消", role: .cancel) {}
        } message: { _ in
            Text("取件码和原始短信将从最近删除中移除，此操作无法撤销。")
        }
        .confirmationDialog("恢复全部 \(store.deleted.count) 条记录？", isPresented: $confirmRestore, titleVisibility: .visible) {
            Button("全部恢复") { store.restore(ids: Set(store.deleted.map(\.uuid))) }
            Button("取消", role: .cancel) {}
        }
        .confirmationDialog("彻底删除全部 \(store.deleted.count) 条记录？",
                            isPresented: $confirmPurge, titleVisibility: .visible) {
            Button("彻底删除", role: .destructive) {
                store.permanentlyDelete(ids: Set(store.deleted.map(\.uuid)))
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("连短信原文一起清除，无法恢复。")
        }
    }
}
