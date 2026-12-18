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
    @State private var carrier = ""
    @State private var platform: PickupPlatform = .other
    @State private var note = ""
    @State private var parseMessage = ""
    @State private var parseFeedback = 0
    @State private var parsedText: String?
    @State private var candidates: [ParsedPickup] = []
    @State private var isParsing = false
    @State private var isSaving = false
    @State private var saveFailed = false
    @State private var suggested: ParsedPickup?
    @State private var photo: PhotosPickerItem?
    @State private var review: ImportBatch?
    @State private var fromScreenshot = false
    @State private var duplicate = false
    @AppStorage("privacy.saveSMS") private var saveSMS = true
    let editing: PickupCode?

    init(editing: PickupCode? = nil) {
        self.editing = editing
        _code = State(initialValue: editing?.code ?? "")
        _station = State(initialValue: editing?.station ?? "")
        _carrier = State(initialValue: editing?.carrier ?? "")
        _platform = State(initialValue: editing?.platform ?? .other)
        _note = State(initialValue: editing?.note ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                if editing == nil { inputSection }
                Section("取件码信息") {
                    TextField("取件码（必填）", text: $code)
                        .font(.system(.body, design: .monospaced))
                        .autocorrectionDisabled()
                    if code.trimmingCharacters(in: .whitespacesAndNewlines).count > 32 {
                        Text("取件码最多 32 位，请核对").font(.caption).foregroundStyle(.red)
                    }
                    TextField("驿站 / 网点 / 快递柜", text: $station)
                    TextField("快递公司", text: $carrier)
                    Picker("平台来源", selection: $platform) {
                        ForEach(PickupPlatform.allCases) { p in
                            Text(p.rawValue).tag(p)
                        }
                    }
                    TextField("备注（可选）", text: $note)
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
            .onChangeCompat(of: photo) { picked in
                guard let picked else { return }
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
            .animation(.pickupSpring, value: parseMessage)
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
                PhotosPicker(selection: $photo, matching: .images) {
                    Label("选截图", systemImage: "photo")
                }
                Spacer()
                if isParsing { ProgressView() }
                Button("解析") { parseSMS(smsText) }
                    .glassButton(prominent: true)
                    .disabled(smsText.isEmpty)
            }
            .disabled(isParsing)
            .buttonStyle(.borderless)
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
            if items[0].code != editedCode { items[0].rawText = "" }
            items[0].code = editedCode
            items[0].carrier = carrier
            items[0].station = station
            items[0].note = note
            items[0].platform = platform
        }
        return ImportBatch(items: items, source: fromScreenshot ? "" : smsText)
    }

    private func replaceSource(_ value: String, screenshot: Bool) {
        if let previous = suggested {
            if code == previous.code { code = "" }
            if station == previous.station { station = "" }
            if carrier == previous.carrier { carrier = "" }
            if platform == previous.platform { platform = .other }
            if note == previous.note { note = "" }
        }
        suggested = nil
        parsedText = nil
        parseMessage = ""
        candidates = []
        smsText = value
        fromScreenshot = screenshot
    }

    private func recognize(_ picked: PhotosPickerItem) {
        // OCR 成功才替换旧内容，失败/取消不丢已粘贴的短信。
        isParsing = true
        Task { @MainActor in
            defer { photo = nil }
            do {
                guard let data = try await picked.loadTransferable(type: Data.self) else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                let text = try await Task.detached(priority: .userInitiated) {
                    try ScreenshotReader.recognize(data)
                }.value
                replaceSource(text, screenshot: true)
                parseSMS(text)
            } catch {
                isParsing = false
                parseMessage = "读取失败，请换一张清晰截图或手动输入。"
            }
        }
    }

    private func parseSMS(_ source: String) {
        isParsing = true
        Task { @MainActor in
            defer { isParsing = false }
            var results = await Task.detached(priority: .userInitiated) {
                PickupCodeParser.parseAll(source)
            }.value
            guard source == smsText else { return }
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
        carrier = parsed.carrier
        platform = parsed.platform
        if note.isEmpty || note == suggested?.note { note = parsed.note }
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
        if !confirmed && store.codes.contains(where: {
            !$0.isPickedUp && $0.uuid != editing?.uuid &&
                AutoImport.duplicateKey(code: $0.code, station: $0.station) == key
        }) {
            duplicate = true
            return
        }
        if let editing {
            store.update(id: editing.uuid) { value in
                if value.code != trimmedCode { value.rawText = "" }
                value.code = trimmedCode
                value.station = trimmedStation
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
        let item = PickupCode(
            code: trimmedCode,
            station: trimmedStation,
            carrier: carrier.trimmingCharacters(in: .whitespacesAndNewlines),
            platform: platform,
            note: note.trimmingCharacters(in: .whitespacesAndNewlines),
            rawText: saveSMS && !fromScreenshot ? ownRawText : ""
        )
        store.insert(item)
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
