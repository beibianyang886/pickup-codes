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

    // MARK: - 已导入短信指纹（防已取重放）

    private static let messageFingerprintKey = "autoImport.recentMessageFingerprints"
    /// 指纹保留 30 天：足够覆盖「导入后多日才取件、取后 24 小时内
    /// 旧短信被自动化重放」，过期自动清除，不永久按码过滤。
    private static let messageFingerprintLifetime: TimeInterval = 30 * 86400

    /// 记录一条已导入短信的本机指纹（只存哈希与时间，不存原文；
    /// 关闭保存原文时靠它认出重放）。
    static func recordMessageFingerprint(text: String, now: Date = Date()) {
        guard !text.isEmpty else { return }
        recordMessageFingerprints([fingerprint(of: text)], now: now)
    }

    static func recordMessageFingerprints(_ fingerprints: [String], now: Date = Date()) {
        guard !fingerprints.isEmpty else { return }
        var table = storedMessageFingerprints(now: now)
        for fingerprint in fingerprints {
            table[fingerprint] = now.timeIntervalSince1970
        }
        // 上限 500 条，超限删最旧的。
        if table.count > 500 {
            for key in table.sorted(by: { $0.value < $1.value }).prefix(table.count - 500) {
                table.removeValue(forKey: key.key)
            }
        }
        UserDefaults.standard.set(table, forKey: messageFingerprintKey)
    }

    /// 仍在保留期内的短信指纹集合；读取时顺带清除过期条目。
    static func recentMessageFingerprints(now: Date = Date()) -> Set<String> {
        Set(storedMessageFingerprints(now: now).keys)
    }

    private static func storedMessageFingerprints(now: Date) -> [String: Double] {
        let raw = UserDefaults.standard.dictionary(forKey: messageFingerprintKey) ?? [:]
        var table: [String: Double] = [:]
        for (key, value) in raw {
            if let stamp = value as? Double,
               now.timeIntervalSince1970 - stamp < messageFingerprintLifetime {
                table[key] = stamp
            }
        }
        if table.count != raw.count {
            if table.isEmpty {
                UserDefaults.standard.removeObject(forKey: messageFingerprintKey)
            } else {
                UserDefaults.standard.set(table, forKey: messageFingerprintKey)
            }
        }
        return table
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

    /// 解析结果与一条待取记录是否可能指同一件包裹：同码、站名相容
    /// （别名归一相等/一边为空/品牌泛称对同品牌具体门店）、
    /// 柜号快递尾号无冲突、平台无冲突。对称判断，不依赖导入顺序。
    static func compatible(_ item: ParsedPickup, with record: PickupCode,
                           aliases: StationAliases = StationAliases.load()) -> Bool {
        item.code.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.widthInsensitive, .caseInsensitive], locale: nil)
            == record.code.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.widthInsensitive, .caseInsensitive], locale: nil)
            && (StationName.compatible(item.station, record.station)
                || StationName.compatible(aliases.name(item.station), aliases.name(record.station)))
            && !item.differentParcel(carrier: record.carrier, note: record.note, locker: record.locker)
            && !item.platformConflicts(with: record.platform)
    }

    /// 字段级确切命中：站名（别名归一）/柜号/快递都写明且相等。
    /// 同站同码有两条一模一样的待取记录时，重导入是重复不是歧义，
    /// 不能再新增一件；无站名催取对东西两站则不算确切命中。
    private static func specificMatch(_ item: ParsedPickup, with record: PickupCode,
                                      aliases: StationAliases) -> Bool {
        let station = PickupCode.normalizedStation(aliases.name(item.station))
        return !station.isEmpty
            && station == PickupCode.normalizedStation(aliases.name(record.station))
            && item.locker == record.locker
            && item.carrier == record.carrier
            && !item.differentParcel(carrier: record.carrier, note: record.note, locker: record.locker)
            && !item.platformConflicts(with: record.platform)
    }

    private static func specificMatch(_ item: ParsedPickup, with other: ParsedPickup) -> Bool {
        !item.station.isEmpty && item.station == other.station
            && item.locker == other.locker
            && item.carrier == other.carrier
            && !item.differentParcel(carrier: other.carrier, note: other.note, locker: other.locker)
            && !item.platformConflicts(with: other.platform)
    }

    /// 预览保留疑似不同的包裹：与待取记录无相容候选的是新件；
    /// 相容候选多于一件的是同码歧义（东西两站同码加无站名催取），
    /// 也保留展示让用户核对，禁止随意绑给第一件；
    /// 唯一候选的只在 includeUpdates 且能补齐/更新字段时展示。
    static func reviewCandidates(_ items: [ParsedPickup], existing: [PickupCode], includeUpdates: Bool = false) -> [ParsedPickup] {
        guard !items.isEmpty else { return [] }
        let aliases = StationAliases.load()
        let pending = existing.filter { !$0.isPickedUp }
        var seen: [ParsedPickup] = []
        return items.filter { item in
            let matches = pending.filter { compatible(item, with: $0, aliases: aliases) }
            if includeUpdates, fieldUpdate(item, matches: matches) != nil { return true }
            let seenMatches = seen.filter { PickupCodeParser.compatible(item, $0) }
            guard matches.count != 1,
                  !matches.contains(where: { specificMatch(item, with: $0, aliases: aliases) }),
                  seenMatches.count != 1,
                  !seenMatches.contains(where: { specificMatch(item, with: $0) })
            else { return false }
            seen.append(item)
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

    /// 已取记录不阻止下次使用相同的码；不同平台同码保留两件。
    /// 与待取记录恰有一个相容候选时视为同一件不重复入库
    /// （字段补齐走 plan 的更新）；多候选歧义保留为新件待核对。
    static func newCandidates(_ items: [ParsedPickup], existing: [PickupCode]) -> [ParsedPickup] {
        guard !items.isEmpty else { return [] }
        let aliases = StationAliases.load()
        let pending = existing.filter { !$0.isPickedUp }
        var seen: [ParsedPickup] = []
        return items.filter { item in
            let matches = pending.filter { compatible(item, with: $0, aliases: aliases) }
            let seenMatches = seen.filter { PickupCodeParser.compatible(item, $0) }
            let duplicate = matches.count == 1
                || matches.contains { specificMatch(item, with: $0, aliases: aliases) }
                || seenMatches.count == 1
                || seenMatches.contains { specificMatch(item, with: $0) }
            if !duplicate { seen.append(item) }
            return !duplicate
        }
    }

    struct ImportPlan {
        var additions: [ParsedPickup]
        var updates: [UUID: PickupCode] = [:]
        /// 本批各条短信的本机指纹，落盘后记录，防已取后重放
        /// （关闭保存原文时原文为空，只能靠指纹认出同一条短信）。
        var sourceFingerprints: [String] = []
        var count: Int { additions.count + updates.count }
    }

    /// 只有能定位到唯一一件待取包裹时才合并信息：滞留提醒、
    /// 免费截止，以及后续短信补充的柜号/快递/站名/平台/尾号
    /// （只补空字段，不覆盖已有值）。多候选不猜，不能凭同码
    /// 修改别人的包裹；无任何变化返回 nil，保证重放幂等。
    private static func fieldUpdate(_ parsed: ParsedPickup, matches: [PickupCode]) -> PickupCode? {
        guard matches.count == 1, let original = matches.first else { return nil }
        var updated = original
        if updated.locker.isEmpty { updated.locker = parsed.locker }
        if updated.carrier.isEmpty { updated.carrier = parsed.carrier }
        if (updated.station.isEmpty || StationName.isGeneric(updated.station)),
           !parsed.station.isEmpty, !StationName.isGeneric(parsed.station) {
            updated.station = parsed.station
        }
        if updated.platform == .sms, parsed.platform != .sms {
            updated.platform = parsed.platform
        }
        if updated.note.isEmpty, parsed.note.hasPrefix("尾号") {
            updated.note = parsed.note
        }
        let urgent = ["滞留", "即将超时", "免费保管即将", "已超时", "已逾期"]
            .contains(where: parsed.rawText.contains)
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
        let fingerprints = items.map(\.rawText).filter { !$0.isEmpty }.map { fingerprint(of: $0) }
        if keepDuplicates {
            return ImportPlan(additions: items, sourceFingerprints: fingerprints)
        }
        // 同批到件+催取先合并字段，截止/滞留不因导入顺序丢失。
        let items = PickupCodeParser.deduplicated(items)
        var plan = ImportPlan(additions: background ? reviewCandidates(items, existing: existing)
                                                   : newCandidates(items, existing: existing),
                              sourceFingerprints: fingerprints)
        if background {
            // 后台重放旧短信：24 小时内已取的同码相容件，同一条短信
            // （原文相同或本机指纹命中）或迟到催取都不自动新增待取，
            // 避免用户白跑一趟。关闭保存原文时原文为空，靠导入时
            // 记录的指纹认出重放；指纹只存哈希、30 天自动清除，
            // 不永久按取件码过滤：不同柜（柜号冲突）与隔天同码
            // 新包裹不受影响，前台手动导入也不受此限。
            let picked = existing.filter { $0.isPickedUp && $0.deletedAt == nil }
            let recent = recentMessageFingerprints()
            plan.additions = plan.additions.filter { item in
                !picked.contains { record in
                    guard let pickedAt = record.pickedUpAt,
                          Date().timeIntervalSince(pickedAt) < 86400,
                          compatible(item, with: record) else { return false }
                    let urgent = ["滞留", "即将超时", "免费保管即将", "已超时", "已逾期"]
                        .contains(where: item.rawText.contains)
                    let sameText = !item.rawText.isEmpty && item.rawText == record.rawText
                    let replay = !item.rawText.isEmpty
                        && recent.contains(fingerprint(of: item.rawText))
                    return urgent || sameText || replay
                }
            }
        }
        let aliases = StationAliases.load()
        let pending = existing.filter { !$0.isPickedUp }
        for item in items {
            let matches = pending
                .map { plan.updates[$0.uuid] ?? $0 }
                .filter { compatible(item, with: $0, aliases: aliases) }
            if let update = fieldUpdate(item, matches: matches) {
                plan.updates[update.uuid] = update
            }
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
            recordMessageFingerprints(batch.sourceFingerprints)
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
        // 先折叠成片空行再限长：两条短信间夹上万个换行时，
        // 不能只存首条却把整段记为已导入。折叠后仍超长则只处理
        // 前一部分并明确告知，不记整段已导入，余下可分段再导。
        let collapsed = trimmed.replacingOccurrences(
            of: #"(?:[ \t]*\r?\n){3,}"#, with: "\n\n", options: .regularExpression)
        let truncated = collapsed.count > 20000
        let input = String(collapsed.prefix(20000))
        // 规则优先，解析不出时 AI 兜底（本机优先，云端需用户开启）
        let parsed = await AIParser.parseWithFallback(input, channel: "后台导入", providers: providers)
        guard !parsed.isEmpty else {
            return truncated ? "内容较长，前一部分未识别到取件码，请分段导入" : "未识别到取件码"
        }
        // 重放同一短信先确认之前的写入。失败时重写现有快照，避免重复插入或误报成功。
        if !store.readyToSync, !(await store.waitForWrites()) {
            store.retrySave()
            guard await store.waitForWrites() else { return "取件码尚未保存，请检查存储空间后重试" }
        }
        let batch = plan(parsed, existing: store.codes, background: true)
        let candidates = batch.additions
        // 同码多候选歧义（无站名催取对东西两站都相容）单独保留并提示核对，
        // 不绑给其中一件；同码同站不同快递/柜号也提示。
        let ambiguous = candidates.contains { item in
            store.codes.contains {
                !$0.isPickedUp
                    && (duplicateKey(code: $0.code, station: $0.station)
                        == duplicateKey(code: item.code, station: item.station)
                        || compatible(item, with: $0))
            }
        }
        // 部分成功不把整段记为已导入，余下内容还能再导。
        let inserted = commit(batch, rawText: truncated ? "" : text, into: store)
        guard await store.waitForWrites() else {
            return "识别到取件码，但保存失败，请解锁后打开取件通重试"
        }
        await sync(store.codes)
        if inserted == 0 {
            if !truncated { markImported(fingerprint: fingerprint(of: text)) }
            recordMessageFingerprints(batch.sourceFingerprints)
            return truncated
                ? "识别到的取件码都已在列表中，未重复导入；内容较长，仅处理前一部分，请分段导入剩余内容"
                : "识别到的取件码都已在列表中，未重复导入"
        }
        let aiCount = candidates.filter(\.aiParsed).count
        var messages: [String] = []
        if !candidates.isEmpty { messages.append("已导入 \(candidates.count) 个取件码") }
        if aiCount > 0 { messages.append("其中 \(aiCount) 个由 AI 解析") }
        if !batch.updates.isEmpty { messages.append("已更新 \(batch.updates.count) 件待取信息") }
        if ambiguous { messages.append("含同码包裹，请核对") }
        if truncated { messages.append("内容较长，仅处理前一部分，请分段导入剩余内容") }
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
