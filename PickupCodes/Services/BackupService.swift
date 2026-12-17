import Foundation
import SwiftData
import UniformTypeIdentifiers
import SwiftUI

/// 数据备份：全部取件码导出 / 导入 JSON。
/// 导出走 fileExporter（用户选保存位置，可存文件 App / iCloud），
/// 导入走 fileImporter，合并去重（同 uuid 或同码+同站+同创建时间跳过）。
enum BackupService {

    struct BackupFile: Codable {
        var app: String
        var version: Int
        var exportedAt: Date
        var items: [BackupItem]
    }

    struct BackupItem: Codable {
        var uuid: String
        var code: String
        var station: String
        var carrier: String
        var platform: String
        var createdAt: Date
        var isPickedUp: Bool
        var pickedUpAt: Date?
        var note: String
        var rawText: String
    }

    static func exportData(codes: [PickupCode]) -> Data? {
        let backup = BackupFile(
            app: "取件通",
            version: 1,
            exportedAt: Date(),
            items: codes.map {
                BackupItem(uuid: $0.uuid.uuidString,
                           code: $0.code,
                           station: $0.station,
                           carrier: $0.carrier,
                           platform: $0.platformRaw,
                           createdAt: $0.createdAt,
                           isPickedUp: $0.isPickedUp,
                           pickedUpAt: $0.pickedUpAt,
                           note: $0.note,
                           rawText: $0.rawText)
            })
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try? encoder.encode(backup)
    }

    static var exportFilename: String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmm"
        return "取件通备份-\(formatter.string(from: Date()))"
    }

    /// 导入合并：返回 (新增, 跳过)；解析失败返回 nil。
    static func importData(_ data: Data,
                           into context: ModelContext,
                           existing: [PickupCode]) -> (added: Int, skipped: Int)? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let backup = try? decoder.decode(BackupFile.self, from: data)
        else { return nil }

        var knownUUIDs = Set(existing.map { $0.uuid.uuidString })
        var knownKeys = Set(existing.map {
            "\($0.code)|\($0.station)|\($0.createdAt.timeIntervalSince1970)"
        })
        var added = 0
        var skipped = 0
        for item in backup.items {
            let key = "\(item.code)|\(item.station)"
                + "|\(item.createdAt.timeIntervalSince1970)"
            guard !knownUUIDs.contains(item.uuid), !knownKeys.contains(key)
            else {
                skipped += 1
                continue
            }
            knownUUIDs.insert(item.uuid)
            knownKeys.insert(key)
            let record = PickupCode(
                code: item.code,
                station: item.station,
                carrier: item.carrier,
                platform: PickupPlatform(rawValue: item.platform) ?? .other,
                note: item.note,
                rawText: item.rawText)
            if let uuid = UUID(uuidString: item.uuid) {
                record.uuid = uuid
            }
            record.createdAt = item.createdAt
            record.isPickedUp = item.isPickedUp
            record.pickedUpAt = item.pickedUpAt
            context.insert(record)
            added += 1
        }
        return (added, skipped)
    }
}

/// fileExporter 用的 JSON 文档包装。
struct BackupDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    var data: Data

    init(data: Data) { self.data = data }

    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
