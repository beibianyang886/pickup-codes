import Foundation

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
        var snoozedUntil: Date?
        var pinned: Bool?
        var freeUntil: Date?
        var aiParsed: Bool?
        var locker: String?

        // 容错解码：旧备份缺字段给默认值，不整份拒绝。
        init(uuid: String, code: String, station: String, carrier: String,
             platform: String, createdAt: Date, isPickedUp: Bool,
             pickedUpAt: Date?, note: String, rawText: String,
             snoozedUntil: Date?, pinned: Bool = false, freeUntil: Date? = nil, aiParsed: Bool = false, locker: String = "") {
            self.uuid = uuid; self.code = code; self.station = station
            self.carrier = carrier; self.platform = platform
            self.createdAt = createdAt; self.isPickedUp = isPickedUp
            self.pickedUpAt = pickedUpAt; self.note = note
            self.pinned = pinned
            self.freeUntil = freeUntil
            self.aiParsed = aiParsed
            self.locker = locker
            self.rawText = rawText; self.snoozedUntil = snoozedUntil
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            uuid = try c.decodeIfPresent(String.self, forKey: .uuid) ?? UUID().uuidString
            code = try c.decodeIfPresent(String.self, forKey: .code) ?? ""
            station = try c.decodeIfPresent(String.self, forKey: .station) ?? ""
            carrier = try c.decodeIfPresent(String.self, forKey: .carrier) ?? ""
            platform = try c.decodeIfPresent(String.self, forKey: .platform) ?? "其他"
            createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
            isPickedUp = try c.decodeIfPresent(Bool.self, forKey: .isPickedUp) ?? false
            pickedUpAt = try c.decodeIfPresent(Date.self, forKey: .pickedUpAt)
            note = try c.decodeIfPresent(String.self, forKey: .note) ?? ""
            rawText = try c.decodeIfPresent(String.self, forKey: .rawText) ?? ""
            freeUntil = try c.decodeIfPresent(Date.self, forKey: .freeUntil)
            aiParsed = try c.decodeIfPresent(Bool.self, forKey: .aiParsed)
            pinned = try c.decodeIfPresent(Bool.self, forKey: .pinned)
            snoozedUntil = try c.decodeIfPresent(Date.self, forKey: .snoozedUntil)
            locker = try c.decodeIfPresent(String.self, forKey: .locker)
        }
    }

    static func exportData(codes: [PickupCode], includeRawText: Bool = true) -> Data? {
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
                           rawText: includeRawText ? $0.rawText : "",
                           snoozedUntil: $0.snoozedUntil, pinned: $0.pinned, freeUntil: $0.freeUntil, aiParsed: $0.aiParsed, locker: $0.locker)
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

    private struct Key: Hashable {
        let code: String
        let station: String
        // 同站同码分属室内/室外柜是两件，合并时不能因已有室内柜
        // 就把备份里的室外柜当重复跳过。
        let locker: String
        // 与导出时的 ISO 8601 秒级精度一致。
        let second: Int64

        init(_ code: String, _ station: String, _ locker: String, _ createdAt: Date) {
            self.code = code
            self.station = station
            let normalized = LockerLabel.normalized(locker)
            self.locker = normalized.isEmpty
                ? locker.trimmingCharacters(in: .whitespacesAndNewlines)
                    .folding(options: [.widthInsensitive, .caseInsensitive], locale: nil)
                : normalized
            second = Int64(createdAt.timeIntervalSince1970.rounded(.down))
        }
    }

    static func decode(_ data: Data) -> BackupFile? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let backup = try? decoder.decode(BackupFile.self, from: data),
              backup.app == "取件通", backup.version == 1 else { return nil }
        return backup
    }

    static func newRecords(from backup: BackupFile, existing: [PickupCode], keepConflicts: Bool = false) -> [PickupCode] {
        var knownUUIDs = Set(existing.map(\.uuid))
        // 只和导入前的库比对近似键。同一份备份内两个不同 UUID 不可因秒级精度而合并。
        let knownKeys = Set(existing.map { Key($0.code, $0.station, $0.locker, $0.createdAt) })
        var newItems: [PickupCode] = []
        for item in backup.items {
            let key = Key(item.code, item.station, item.locker ?? "", item.createdAt)
            guard let uuid = UUID(uuidString: item.uuid), !knownUUIDs.contains(uuid),
                  !item.code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  keepConflicts || !knownKeys.contains(key) else { continue }
            knownUUIDs.insert(uuid)
            var record = PickupCode(
                uuid: uuid,
                code: item.code.trimmingCharacters(in: .whitespacesAndNewlines),
                station: item.station.trimmingCharacters(in: .whitespacesAndNewlines),
                locker: item.locker ?? "",
                carrier: item.carrier.trimmingCharacters(in: .whitespacesAndNewlines),
                platform: PickupPlatform(rawValue: item.platform) ?? .other,
                createdAt: item.createdAt,
                isPickedUp: item.isPickedUp,
                pickedUpAt: item.pickedUpAt,
                note: item.note,
                rawText: item.rawText)
            record.pinned = item.pinned ?? false
            record.freeUntil = item.freeUntil
            record.aiParsed = item.aiParsed ?? false
            record.snoozedUntil = item.snoozedUntil
            newItems.append(record)
        }
        return newItems
    }
}
