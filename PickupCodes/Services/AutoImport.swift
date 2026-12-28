#if canImport(CryptoKit)
import CryptoKit
#endif
import Foundation
#if canImport(UIKit)
import UIKit
#endif

/// 自动识别导入：剪贴板检测去重 + URL scheme 导入。
///
/// iOS 限制说明：
/// - App 不能直接读短信收件箱；自动识别靠「复制短信 -> 打开 App」剪贴板识别，
///   以及快捷指令自动化把短信文本交给「导入取件码」动作后台入库
///   （锁屏可用）；`pickupcodes://import?text=...` 链接导入保留备用。
/// - 剪贴板：用 `changeCount` 门控，内容没变绝不重复读；
///   读之前先 `detectPatterns` 预检（不触发系统粘贴提示），
///   纯链接类内容直接跳过，减少「允许粘贴」弹窗打扰；
///   已导入/已忽略的内容按指纹去重，不再重复弹卡。
enum AutoImport {

    // MARK: - 指纹去重

    private static let importedKey = "autoImport.importedFingerprints"
    private static let dismissedKey = "autoImport.dismissedFingerprints"
    private static let lastChangeCountKey = "autoImport.lastClipboardChangeCount"

    /// 文本指纹：归一化空白后 SHA256 前 16 位十六进制
    static func fingerprint(of text: String) -> String {
        let normalized = text
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        let digest = SHA256.hash(data: Data(normalized.utf8))
        return digest.map { String(format: "%02x", $0) }.joined().prefix(16).description
    }

    static func isImported(fingerprint: String) -> Bool {
        storedFingerprints(importedKey).contains(fingerprint)
    }

    static func isDismissed(fingerprint: String) -> Bool {
        storedFingerprints(dismissedKey).contains(fingerprint)
    }

    static func markImported(fingerprint: String) {
        appendFingerprint(fingerprint, to: importedKey)
    }

    static func markDismissed(fingerprint: String) {
        appendFingerprint(fingerprint, to: dismissedKey)
    }

    private static func storedFingerprints(_ key: String) -> [String] {
        UserDefaults.standard.stringArray(forKey: key) ?? []
    }

    private static func appendFingerprint(_ fingerprint: String, to key: String) {
        var list = storedFingerprints(key)
        guard !list.contains(fingerprint) else { return }
        list.append(fingerprint)
        // 只保留最近 200 条，防止无限增长
        if list.count > 200 { list.removeFirst(list.count - 200) }
        UserDefaults.standard.set(list, forKey: key)
    }

    #if canImport(UIKit)
    // MARK: - 剪贴板门控

    /// 剪贴板内容自上次检查后是否变过（没变就不读，避免重复粘贴弹窗）
    static var clipboardChangedSinceLastCheck: Bool {
        UIPasteboard.general.changeCount
            != UserDefaults.standard.integer(forKey: lastChangeCountKey)
    }

    static func markClipboardChecked() {
        UserDefaults.standard.set(UIPasteboard.general.changeCount,
                                  forKey: lastChangeCountKey)
    }

    /// 预检剪贴板类型（不读内容、不触发系统提示）：
    /// 纯链接内容不可能是取件短信，跳过；其余（数字/搜索文本/检测失败）放行读取。
    static func clipboardMightContainPickupText(
        completion: @escaping (Bool) -> Void
    ) {
        guard UIPasteboard.general.hasStrings else {
            completion(false)
            return
        }
        UIPasteboard.general.detectPatterns(
            for: [.number, .probableWebSearch, .probableWebURL]
        ) { result in
            DispatchQueue.main.async {
                switch result {
                case .success(let patterns):
                    let onlyURL = patterns == [.probableWebURL]
                    completion(!onlyURL)
                case .failure:
                    completion(true)
                }
            }
        }
    }

    #endif

    // MARK: - 入库（去重）

    static func duplicateKey(code: String, station: String) -> String {
        // 同站别名参与匹配：用户把两个站名设为同一网点后，
        // 催取短信按别名找到原包裹更新，不再新增一件。
        [code, PickupCode.normalizedStation(StationAliases.load().name(station))].map {
            $0.trimmingCharacters(in: .whitespacesAndNewlines)
                .folding(options: [.widthInsensitive, .caseInsensitive], locale: nil)
        }.joined(separator: "\u{1F}")
    }

    /// 预览保留疑似不同的包裹，自动入库仍按码和站点去重。
    static func reviewCandidates(_ items: [ParsedPickup], existing: [PickupCode], includeUpdates: Bool = false) -> [ParsedPickup] {
        guard !items.isEmpty else { return [] }
        let pending = Dictionary(grouping: existing.filter { !$0.isPickedUp }) {
            duplicateKey(code: $0.code, station: $0.station)
        }
        var seen: [String: [ParsedPickup]] = [:]
        return items.filter { item in
            let key = duplicateKey(code: item.code, station: item.station)
            if includeUpdates, reminderUpdate(item, matches: pending[key] ?? []) != nil { return true }
            guard (pending[key] ?? []).allSatisfy({
                      item.differentParcel(carrier: $0.carrier, note: $0.note, locker: $0.locker)
                          || item.platformConflicts(with: $0.platform)
                  }),
                  (seen[key] ?? []).allSatisfy({
                      item.differentParcel(carrier: $0.carrier, note: $0.note, locker: $0.locker)
                          || item.platformConflicts(with: $0.platform)
                  })
            else { return false }
            seen[key, default: []].append(item)
            return true
        }
    }

    static func screenshotCandidates(_ hits: [ParsedPickup]) -> [ParsedPickup] {
        reviewCandidates(hits, existing: []).map { item in
            var copy = item
            copy.rawText = ""
            return copy
        }
    }

    /// 已取记录不阻止下次使用相同的码；无站名不同平台同码保留两件。
    static func newCandidates(_ items: [ParsedPickup], existing: [PickupCode]) -> [ParsedPickup] {
        guard !items.isEmpty else { return [] }
        let pending = existing.filter { !$0.isPickedUp }
        var seen: [ParsedPickup] = []
        return items.filter { item in
            let key = duplicateKey(code: item.code, station: item.station)
            let duplicate = pending.contains {
                duplicateKey(code: $0.code, station: $0.station) == key
                    && !item.differentParcel(carrier: $0.carrier, note: $0.note, locker: $0.locker)
                    && !item.platformConflicts(with: $0.platform)
            } || seen.contains {
                duplicateKey(code: $0.code, station: $0.station) == key
                    && !item.differentParcel(carrier: $0.carrier, note: $0.note, locker: $0.locker)
                    && !item.platformConflicts(with: $0.platform)
            }
            if !duplicate { seen.append(item) }
            return !duplicate
        }
    }

    struct ImportPlan {
        var additions: [ParsedPickup]
        var updates: [UUID: PickupCode] = [:]
        var count: Int { additions.count + updates.count }
    }

    /// 只有能定位到唯一一件待取包裹时才合并滞留提醒。不能凭同码修改别人的包裹。
    private static func reminderUpdate(_ parsed: ParsedPickup, matches: [PickupCode]) -> PickupCode? {
        let urgent = ["滞留", "即将超时", "免费保管即将", "已超时", "已逾期"].contains(where: parsed.rawText.contains)
        guard urgent || parsed.freeUntil != nil else { return nil }
        let compatible = matches.filter {
            !parsed.differentParcel(carrier: $0.carrier, note: $0.note, locker: $0.locker)
        }
        guard compatible.count == 1, let original = compatible.first else { return nil }
        var updated = original
        if updated.locker.isEmpty { updated.locker = parsed.locker }
        if urgent && !updated.note.contains("即将超时") {
            updated.note = updated.note.isEmpty ? "即将超时" : updated.note + " · 即将超时"
        }
        if let deadline = parsed.freeUntil, deadline < (updated.freeUntil ?? .distantFuture) {
            updated.freeUntil = deadline
        }
        return updated == original ? nil : updated
    }

    /// 核对页与后台共用。先找需要更新的旧件，再单独计算新件，防止提前去重吞掉提醒。
    static func plan(_ items: [ParsedPickup], existing: [PickupCode],
                     keepDuplicates: Bool = false, background: Bool = false) -> ImportPlan {
        if keepDuplicates { return ImportPlan(additions: items) }
        // 同批到件+催取先合并字段，截止/滞留不因导入顺序丢失。
        let items = PickupCodeParser.deduplicated(items)
        var plan = ImportPlan(additions: background ? reviewCandidates(items, existing: existing)
                                                   : newCandidates(items, existing: existing))
        if background {
            // 后台重放旧短信：24 小时内已取的同码同站，原文相同或
            // 迟到催取都不自动新增待取，避免用户白跑一趟；
            // 隔天同码新包裹不受影响，前台手动导入也不受此限。
            let picked = existing.filter { $0.isPickedUp && $0.deletedAt == nil }
            plan.additions = plan.additions.filter { item in
                !picked.contains { record in
                    guard let pickedAt = record.pickedUpAt,
                          Date().timeIntervalSince(pickedAt) < 86400,
                          duplicateKey(code: record.code, station: record.station)
                              == duplicateKey(code: item.code, station: item.station),
                          !item.differentParcel(carrier: record.carrier, note: record.note, locker: record.locker),
                          !item.platformConflicts(with: record.platform) else { return false }
                    let urgent = ["滞留", "即将超时", "免费保管即将", "已超时", "已逾期"]
                        .contains(where: item.rawText.contains)
                    let sameText = !item.rawText.isEmpty && item.rawText == record.rawText
                    return urgent || sameText
                }
            }
        }
        let pending = Dictionary(grouping: existing.filter { !$0.isPickedUp }) {
            duplicateKey(code: $0.code, station: $0.station)
        }
        for item in items {
            let key = duplicateKey(code: item.code, station: item.station)
            guard let matches = pending[key] else { continue }
            let latest = matches.map { plan.updates[$0.uuid] ?? $0 }
            if let update = reminderUpdate(item, matches: latest) { plan.updates[update.uuid] = update }
        }
        return plan
    }

    /// 把解析结果入库；与已有待取件记录同码同站的跳过。
    /// 不回填整段文本，避免把验证码、截图无关信息存入原文。
    @discardableResult
    static func insert(_ parsedList: [ParsedPickup],
                       rawText: String,
                       into store: PickupStore,
                       keepDuplicates: Bool = false,
                       onSaved: ((Int) -> Void)? = nil,
                       onFailed: (() -> Void)? = nil) -> Int {
        let batch = plan(parsedList, existing: store.codes, keepDuplicates: keepDuplicates)
        return commit(batch, rawText: rawText, into: store, onSaved: onSaved, onFailed: onFailed)
    }

    @discardableResult
    static func commit(_ batch: ImportPlan, rawText: String, into store: PickupStore,
                       onSaved: ((Int) -> Void)? = nil, onFailed: (() -> Void)? = nil) -> Int {
        var newItems: [PickupCode] = []
        for parsed in batch.additions {
            let ownRawText = UserDefaults.standard.object(forKey: "privacy.saveSMS") as? Bool == false
                ? "" : parsed.rawText
            newItems.append(PickupCode(code: parsed.code,
                                       station: parsed.station,
                                       locker: parsed.locker,
                                       carrier: parsed.carrier,
                                       platform: parsed.platform,
                                       note: parsed.note,
                                       rawText: ownRawText, freeUntil: parsed.freeUntil, aiParsed: parsed.aiParsed))
        }
        let count = batch.count
        guard count > 0 else { return 0 }
        store.insert(contentsOf: newItems, replacements: batch.updates, onSaved: {
            if !rawText.isEmpty { markImported(fingerprint: fingerprint(of: rawText)) }
            onSaved?(count)
        }, onFailed: onFailed)
        return count
    }

    // MARK: - 后台导入（App Intent，锁屏可用）

    /// 快捷指令「导入取件码」动作的后台入库：
    /// 与剪贴板 / URL 导入共用同一解析器、去重与分组规则，
    /// 原始短信逐条保存。疑似重复直接按码+驿站去重入库、不弹核对
    /// （锁屏无法核对）；核对页只保留给前台入口。
    /// 数据待恢复时不假装入库；等落盘完成（readyToSync）后再同步
    /// 小组件快照、灵动岛与超时提醒，最后才返回，避免进程被系统
    /// 挂起时丢同步。返回给快捷指令显示的结果文案。
    #if canImport(UIKit)
    @MainActor
    static func importInBackground(text: String) async -> String {
        await importInBackground(text: text, store: .shared) { codes in
            await ReminderService.syncAndWait(codes: codes)
        }
    }
    #endif

    @MainActor
    static func importInBackground(text: String, store: PickupStore,
                                   providers: AIParser.Providers? = nil,
                                   sync: ([PickupCode]) async -> Void) async -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "未识别到取件码" }
        // 恢复状态与长度先查，避免数据待恢复时仍把短信发云端 AI。
        guard !store.needsRecovery else {
            return "取件通数据待恢复，请解锁后打开取件通按提示恢复，再重新导入"
        }
        let input = String(trimmed.prefix(20000))
        // 规则优先，解析不出时 AI 兜底（本机优先，云端需用户开启）
        let parsed = await AIParser.parseWithFallback(input, channel: "后台导入", providers: providers)
        guard !parsed.isEmpty else { return "未识别到取件码" }
        // 重放同一短信先确认之前的写入。失败时重写现有快照，避免重复插入或误报成功。
        if !store.readyToSync, !(await store.waitForWrites()) {
            store.retrySave()
            guard await store.waitForWrites() else { return "取件码尚未保存，请检查存储空间后重试" }
        }
        let batch = plan(parsed, existing: store.codes, background: true)
        let candidates = batch.additions
        let ambiguous = candidates.contains { item in
            store.codes.contains {
                !$0.isPickedUp
                    && duplicateKey(code: $0.code, station: $0.station)
                        == duplicateKey(code: item.code, station: item.station)
            }
        }
        let inserted = commit(batch, rawText: text, into: store)
        guard await store.waitForWrites() else {
            return "识别到取件码，但保存失败，请解锁后打开取件通重试"
        }
        await sync(store.codes)
        if inserted == 0 {
            markImported(fingerprint: fingerprint(of: text))
            return "识别到的取件码都已在列表中，未重复导入"
        }
        let aiCount = candidates.filter(\.aiParsed).count
        var messages: [String] = []
        if !candidates.isEmpty { messages.append("已导入 \(candidates.count) 个取件码") }
        if aiCount > 0 { messages.append("其中 \(aiCount) 个由 AI 解析") }
        if !batch.updates.isEmpty { messages.append("已更新 \(batch.updates.count) 件待取提醒") }
        if ambiguous { messages.append("含同码包裹，请核对") }
        return messages.joined(separator: "，")
    }

    // MARK: - URL scheme 导入

    /// 解析 `pickupcodes://import?text=<短信全文>` 或
    /// `pickupcodes://import?code=8-2-3456&station=菜鸟驿站&carrier=中通&platform=淘宝/菜鸟`
    /// 返回 (解析结果, 原始文本)；不是本 App 的导入链接返回 nil。
    /// 链接导入与其它入口一致：规则解析不出时走 AI 兜底。
    static func parseImportURLWithFallback(_ url: URL) async -> (parsed: [ParsedPickup], rawText: String)? {
        guard let result = parseImportURL(url) else { return nil }
        guard !result.rawText.isEmpty else { return result }
        // 与其他入口一致逐段解析：规则命中一条不提前返回，
        // 同批第二件（如暗号码）仍走 AI 兜底，不漏件。
        let parsed = await AIParser.parseWithFallback(result.rawText, channel: "链接导入")
        return (parsed.isEmpty ? result.parsed : parsed, result.rawText)
    }

    static func parseImportURL(_ url: URL) -> (parsed: [ParsedPickup], rawText: String)? {
        #if PICKUP_BETA
        let scheme = "pickupcodes-beta"
        #else
        let scheme = "pickupcodes"
        #endif
        guard url.scheme == scheme, url.host == "import" else { return nil }
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems ?? []
        func value(_ name: String) -> String? {
            items.first(where: { $0.name == name })?.value
        }
        if let text = value("text"), !text.isEmpty, text.utf8.count <= 65536 {
            return (PickupCodeParser.parseAll(text), text)
        }
        if let code = value("code")?.trimmingCharacters(in: .whitespacesAndNewlines), !code.isEmpty, code.count <= 32,
           code.rangeOfCharacter(from: .controlCharacters) == nil {
            let platform = value("platform")
                .flatMap { PickupPlatform(rawValue: $0) } ?? .other
            func capped(_ name: String, _ limit: Int) -> String {
                String((value(name) ?? "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .prefix(limit))
            }
            let parsed = ParsedPickup(code: code,
                                      station: capped("station", 64),
                                      carrier: capped("carrier", 32),
                                      platform: platform,
                                      note: capped("note", 128))
            return ([parsed], "")
        }
        return ([], "")
    }
}
