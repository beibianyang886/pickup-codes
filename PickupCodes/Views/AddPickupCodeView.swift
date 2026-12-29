import SwiftUI
import UIKit
import PhotosUI

/// 添加取件码：粘贴短信自动解析 / 手动输入
struct AddPickupCodeView: View {
    @EnvironmentObject private var store: PickupStore
    @Environment(\.dismiss) private var dismiss

    @State private var smsText = ""
    @State private var code = ""
    @State private var station = ""
    @State private var locker = ""
    @State private var carrier = ""
    @State private var platform: PickupPlatform = .other
    @State private var note = ""
    @State private var parseMessage = ""
    @State private var parseFeedback = 0
    @State private var parsedText: String?
    @State private var candidates: [ParsedPickup] = []
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var recognitionTask: Task<Void, Never>?
    @State private var isParsing = false
    @State private var isSaving = false
    @State private var saveFailed = false
    @State private var suggested: ParsedPickup?
    @State private var photos: [PhotosPickerItem] = []
    @State private var progress = 0
    @State private var freeUntil: Date?
    @State private var review: ImportBatch?
    @State private var fromScreenshot = false
    @State private var duplicate = false
    @AppStorage("privacy.saveSMS") private var saveSMS = true
    let editing: PickupCode?

    init(editing: PickupCode? = nil) {
        self.editing = editing
        _code = State(initialValue: editing?.code ?? "")
        _station = State(initialValue: editing?.station ?? "")
        _locker = State(initialValue: editing?.locker ?? "")
        _carrier = State(initialValue: editing?.carrier ?? "")
        _platform = State(initialValue: editing?.platform ?? .other)
        _note = State(initialValue: editing?.note ?? "")
        _freeUntil = State(initialValue: editing?.freeUntil)
    }

    var body: some View {
        NavigationStack {
            Form {
                if editing == nil { inputSection }
                Section("取件码信息") {
                    TextField("取件码（必填）", text: $code)
                        .font(.system(.body, design: .monospaced))
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .keyboardType(.asciiCapable)
                    if code.trimmingCharacters(in: .whitespacesAndNewlines).count > 32 {
                        Text("取件码最多 32 位，请核对").font(.caption).foregroundStyle(.red)
                    }
                    TextField("驿站 / 网点 / 快递柜", text: $station)
                    TextField("柜号（如 2号室内柜，可选）", text: $locker)
                    TextField("快递公司", text: $carrier)
                    Picker("平台来源", selection: $platform) {
                        ForEach(PickupPlatform.allCases) { p in
                            Text(p.rawValue).tag(p)
                        }
                    }
                    TextField("备注（可选）", text: $note)
                    DeadlinePicker(date: $freeUntil)
                }
            }
            .disabled(isSaving || isParsing)
            .scrollDismissesKeyboard(.interactively)
            .scrollContentBackground(.hidden)
            .background(AppBackground())
            .navigationTitle(editing == nil ? "添加取件码" : "编辑取件码")
            .interactiveDismissDisabled(isSaving)
            .alert("未能保存", isPresented: $saveFailed) {
                Button("重试保存") {
                    store.retrySave()
                    finishAfterWrite()
                }
                Button("返回列表", role: .cancel) { dismiss() }
            } message: {
                Text("记录暂存在内存中，请检查存储空间并重试。退出应用前请确认已保存。")
            }
            .onChangeCompat(of: photos) { picked in
                guard !picked.isEmpty else { return }
                recognize(picked)
            }
            .sheet(item: $review) { batch in
                ImportReviewView(batch: batch) { _ in dismiss() }
            }
            .confirmationDialog("已有同码同站的待取记录，仍要保存吗？", isPresented: $duplicate, titleVisibility: .visible) {
                Button("仍然保存") { save(confirmed: true) }
            }
            .navigationBarTitleDisplayMode(.inline)
            .sensoryFeedbackCompat(.success, trigger: parseFeedback)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: parseMessage)
            .onDisappear { recognitionTask?.cancel() }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }.disabled(isSaving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(candidates.count > 1 && editing == nil
                           ? "核对导入 \(candidates.count) 条" : "保存") {
                        if candidates.count > 1 && editing == nil {
                            review = editedBatch
                        } else {
                            save()
                        }
                    }
                        .glassButton(prominent: true, tint: AppPalette.accent)
                        .disabled(isParsing || isSaving || (candidates.count <= 1 && !validCode))
                }
            }
        }
    }

    private var validCode: Bool {
        (1...32).contains(code.trimmingCharacters(in: .whitespacesAndNewlines).count)
    }

    private var inputSection: some View {
        Section("短信或截图") {
            TextEditor(text: Binding(get: { smsText }, set: { replaceSource($0, screenshot: fromScreenshot) }))
                .frame(minHeight: 84)
                .disabled(isParsing)
            HStack {
                Button("粘贴") {
                    guard let text = UIPasteboard.general.string else { return }
                    replaceSource(text, screenshot: false)
                    parseSMS(text)
                }
                Spacer()
                PhotosPicker(selection: $photos, maxSelectionCount: 10, selectionBehavior: .ordered, matching: .images) {
                    Label("多选截图", systemImage: "photo.stack")
                }
                Spacer()
                if isParsing { ProgressView() }
                Button("解析") { parseSMS(smsText) }
                    .glassButton(prominent: true)
                    .disabled(smsText.isEmpty)
            }
            .disabled(isParsing)
            .buttonStyle(.borderless)
            if isParsing && !photos.isEmpty {
                ProgressView("正在识别 \(progress) / \(photos.count)", value: Double(progress), total: Double(photos.count))
            }
            if suggested?.aiParsed == true && suggested?.code == code {
                Label("AI 解析，请核对取件码和站名", systemImage: "sparkles")
                    .font(.callout).foregroundStyle(AppPalette.accent)
            }
            if !parseMessage.isEmpty {
                Text(parseMessage).font(.caption).foregroundStyle(.secondary)
            }
            if candidates.count > 1 {
                Button("逐条核对并批量导入（\(candidates.count)）") {
                    review = editedBatch
                }
                .buttonStyle(.borderless)
            }
        }
    }

    /// 表单里的第一条可能已由用户修正，进入批量核对时不能用最初识别值覆盖。
    private var editedBatch: ImportBatch {
        var items = candidates
        if !items.isEmpty {
            let editedCode = code.trimmingCharacters(in: .whitespacesAndNewlines)
            if items[0].code != editedCode { items[0].rawText = ""; items[0].aiParsed = false }
            items[0].code = editedCode
            items[0].carrier = carrier
            items[0].station = station
            items[0].locker = locker.trimmingCharacters(in: .whitespacesAndNewlines)
            items[0].note = note
            items[0].freeUntil = freeUntil
            items[0].platform = platform
        }
        return ImportBatch(items: items, source: fromScreenshot ? "" : smsText)
    }

    private func replaceSource(_ value: String, screenshot: Bool) {
        if let previous = suggested {
            if code == previous.code { code = "" }
            if station == previous.station { station = "" }
            if locker == previous.locker { locker = "" }
            if carrier == previous.carrier { carrier = "" }
            if platform == previous.platform { platform = .other }
            if note == previous.note { note = "" }
            if freeUntil == previous.freeUntil { freeUntil = nil }
        }
        suggested = nil
        parsedText = nil
        parseMessage = ""
        candidates = []
        smsText = value
        fromScreenshot = screenshot
    }

    private func recognize(_ picked: [PhotosPickerItem]) {
        progress = 0
        isParsing = true
        recognitionTask = Task { @MainActor in
            defer { photos = []; isParsing = false }
            var texts: [String] = []
            var hits: [ParsedPickup] = []
            var missed: [Int] = []
            // 逐张处理，避免同时解码多张原图。截图 OCR 始终只走本机。
            for (index, photo) in picked.enumerated() {
                guard !Task.isCancelled else { return }
                progress = index + 1
                do {
                    guard let data = try await photo.loadTransferable(type: Data.self) else {
                        throw CocoaError(.fileReadCorruptFile)
                    }
                    let text = try await Task.detached(priority: .userInitiated) {
                        try ScreenshotReader.recognize(data)
                    }.value
                    let parsed = await AIParser.parseWithFallback(text, allowCloud: false, channel: "截图识别")
                    if parsed.isEmpty { missed.append(index + 1) }
                    if !text.isEmpty { texts.append(text) }
                    hits.append(contentsOf: parsed)
                } catch { missed.append(index + 1) }
            }
            guard !Task.isCancelled else { return }
            guard !texts.isEmpty else {
                parseMessage = "读取失败，请换一张清晰截图或手动输入。"
                return
            }
            let text = texts.joined(separator: "\n\n")
            replaceSource(text, screenshot: true)
            parsedText = text
            let items = AutoImport.screenshotCandidates(hits)
            candidates = items
            if let first = items.first { apply(first) }
            let warning = missed.isEmpty ? "" : "，第 \(missed.map { String($0) }.joined(separator: "、")) 张未识别到码"
            parseMessage = "\(picked.count) 张截图，识别到 \(items.count) 条\(warning)。请核对后保存。"
        }
    }

    private func parseSMS(_ source: String) {
        isParsing = true
        recognitionTask = Task { @MainActor in
            defer { isParsing = false }
            var results = await AIParser.parseWithFallback(source, allowCloud: !fromScreenshot, channel: fromScreenshot ? "截图识别" : "粘贴导入")
            guard !Task.isCancelled, source == smsText else { return }
            if fromScreenshot {
                for index in results.indices { results[index].rawText = "" }
            }
            parsedText = source
            candidates = results
            guard let first = results.first else {
                parseMessage = "未识别到取件码，请核对上方文字或手动填写。"
                return
            }
            apply(first)
        }
    }

    private func apply(_ parsed: ParsedPickup) {
        code = parsed.code
        station = parsed.station
        locker = parsed.locker
        carrier = parsed.carrier
        platform = parsed.platform
        if note.isEmpty || note == suggested?.note { note = parsed.note }
        freeUntil = parsed.freeUntil
        suggested = parsed
        parseFeedback += 1
        parseMessage = candidates.count > 1
            ? "识别到 \(candidates.count) 个取件码，下方填入第一条，可点批量导入逐条选择"
            : "已填入取件码 \(parsed.code)，请核对后保存"
    }

    private func save(confirmed: Bool = false) {
        guard !isSaving else { return }
        let source = smsText
        let cached = parsedText == source ? candidates : nil
        let trimmedCode = code.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedStation = station.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = AutoImport.duplicateKey(code: trimmedCode, station: trimmedStation)
                let suggestedLocker = locker.trimmingCharacters(in: .whitespacesAndNewlines)
        if !confirmed && store.codes.contains(where: {
            !$0.isPickedUp && $0.uuid != editing?.uuid &&
                AutoImport.duplicateKey(code: $0.code, station: $0.station) == key &&
                !( !suggestedLocker.isEmpty && !$0.locker.isEmpty && suggestedLocker != $0.locker )
        }) {
            if editing == nil, candidates.count == 1,
               !AutoImport.plan(editedBatch.items, existing: store.codes).updates.isEmpty {
                review = editedBatch
                return
            }
            duplicate = true
            return
        }
        if let editing {
            store.update(id: editing.uuid) { value in
                if value.code != trimmedCode { value.rawText = ""; value.aiParsed = false }
                value.freeUntil = freeUntil
                value.code = trimmedCode
                value.station = trimmedStation
                value.locker = locker.trimmingCharacters(in: .whitespacesAndNewlines)
                value.carrier = carrier.trimmingCharacters(in: .whitespacesAndNewlines)
                value.platform = platform
                value.note = note.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            finishAfterWrite()
            return
        }
        isSaving = true
        Task { @MainActor in
            let raw = await Task.detached(priority: .userInitiated) {
                PickupCodeParser.rawText(for: trimmedCode, station: trimmedStation, in: source,
                                         parsed: cached ?? PickupCodeParser.parseAll(source))
            }.value
            saveRecord(trimmedCode, station: trimmedStation, rawText: raw)
        }
    }

    private func saveRecord(_ trimmedCode: String, station trimmedStation: String, rawText ownRawText: String) {
        // 单条截图不保留原文，柜号必须随记录一起存，不能只靠原文回填。
        let item = PickupCode(
            code: trimmedCode,
            station: trimmedStation,
            locker: locker.trimmingCharacters(in: .whitespacesAndNewlines),
            carrier: carrier.trimmingCharacters(in: .whitespacesAndNewlines),
            platform: platform,
            note: note.trimmingCharacters(in: .whitespacesAndNewlines),
            rawText: saveSMS && !fromScreenshot ? ownRawText : "", freeUntil: freeUntil,
            aiParsed: suggested?.aiParsed == true && suggested?.code == trimmedCode
        )
        store.insert(item)
        AutoImport.recordMessageFingerprint(text: ownRawText)
        finishAfterWrite()
    }

    private func finishAfterWrite() {
        isSaving = true
        Task { @MainActor in
            if await store.waitForWrites() {
                dismiss()
            } else {
                saveFailed = true
            }
        }
    }
}
