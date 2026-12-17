import SwiftUI
import UIKit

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
    @State private var suggestedNote = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("粘贴取件短信自动解析") {
                    TextEditor(text: $smsText)
                        .frame(minHeight: 90)
                    HStack {
                        Button("从剪贴板粘贴") {
                            if let text = UIPasteboard.general.string {
                                smsText = text
                                parseSMS()
                            }
                        }
                        Spacer()
                        if isParsing { ProgressView() }
                        Button("解析") { parseSMS() }
                            .glassButton(prominent: true, tint: AppPalette.accent)
                            .disabled(smsText.isEmpty)
                    }
                    .disabled(isParsing)
                    .buttonStyle(.borderless)
                    if parsedText == smsText && !parseMessage.isEmpty {
                        Text(parseMessage)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                if parsedText == smsText && candidates.count > 1 {
                    Section("选择一条填入下方表单") {
                        ForEach(candidates) { candidate in
                            Button {
                                apply(candidate)
                            } label: {
                                HStack {
                                    PlatformIconView(platform: candidate.platform, station: candidate.station, size: 32)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(candidate.code)
                                            .font(.system(.headline, design: .monospaced))
                                            .foregroundStyle(.primary)
                                        Text(candidate.station.isEmpty ? candidate.platform.rawValue : candidate.station)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if candidate.code == code && candidate.station == station {
                                        Image(systemName: "checkmark.circle.fill")
                                            .foregroundStyle(AppPalette.accent)
                                    }
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                Section("取件码信息") {
                    TextField("取件码（必填）", text: $code)
                        .font(.system(.body, design: .monospaced))
                        .autocorrectionDisabled()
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
            .disabled(isSaving)
            .scrollDismissesKeyboard(.interactively)
            .scrollContentBackground(.hidden)
            .background(AppBackground())
            .navigationTitle("添加取件码")
            .navigationBarTitleDisplayMode(.inline)
            .sensoryFeedbackCompat(.success, trigger: parseFeedback)
            .animation(.pickupSpring, value: parseMessage)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }.disabled(isSaving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { save() }
                        .glassButton(prominent: true, tint: AppPalette.accent)
                        .disabled(isParsing || isSaving || code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    private func parseSMS() {
        let source = smsText
        isParsing = true
        Task { @MainActor in
            defer { isParsing = false }
            let results = await Task.detached(priority: .userInitiated) {
                PickupCodeParser.parseAll(source)
            }.value
            guard source == smsText else { return }
            parsedText = source
            candidates = results
            guard let first = results.first else {
                parseMessage = "没识别到取件码，请手动填写下面信息"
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
        if note.isEmpty || note == suggestedNote { note = parsed.note }
        suggestedNote = parsed.note
        parseFeedback += 1
        parseMessage = candidates.count > 1
            ? "识别到 \(candidates.count) 个取件码，保存时只添加选中的一条"
            : "已填入取件码 \(parsed.code)，请核对后保存"
    }

    private func save() {
        guard !isSaving else { return }
        isSaving = true
        let source = smsText
        let cached = parsedText == source ? candidates : nil
        let trimmedCode = code.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedStation = station.trimmingCharacters(in: .whitespacesAndNewlines)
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
            carrier: carrier.trimmingCharacters(in: .whitespaces),
            platform: platform,
            note: note.trimmingCharacters(in: .whitespaces),
            rawText: ownRawText
        )
        store.insert(item)
        dismiss()
    }
}
