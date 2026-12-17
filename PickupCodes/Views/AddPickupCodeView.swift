import SwiftUI
import UIKit

/// 添加取件码：粘贴短信自动解析 / 手动输入
struct AddPickupCodeView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    @State private var smsText = ""
    @State private var code = ""
    @State private var station = ""
    @State private var carrier = ""
    @State private var platform: PickupPlatform = .other
    @State private var note = ""
    @State private var parseMessage = ""
    @State private var parseFeedback = 0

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
                        Button("解析") { parseSMS() }
                            .glassButton(prominent: true, tint: AppPalette.accent)
                            .disabled(smsText.isEmpty)
                    }
                    if !parseMessage.isEmpty {
                        Text(parseMessage)
                            .font(.caption)
                            .foregroundStyle(.secondary)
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
            .scrollContentBackground(.hidden)
            .background(AppBackground())
            .navigationTitle("添加取件码")
            .navigationBarTitleDisplayMode(.inline)
            .sensoryFeedback(.success, trigger: parseFeedback)
            .animation(.pickupSpring, value: parseMessage)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { save() }
                        .glassButton(prominent: true, tint: AppPalette.accent)
                        .disabled(code.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }

    private func parseSMS() {
        guard let parsed = PickupCodeParser.parse(smsText) else {
            parseMessage = "没识别到取件码，请手动填写下面信息"
            return
        }
        code = parsed.code
        station = parsed.station
        carrier = parsed.carrier
        platform = parsed.platform
        if note.isEmpty { note = parsed.note }
        parseFeedback += 1
        parseMessage = "已解析：取件码 \(parsed.code)" +
            (parsed.station.isEmpty ? "" : "，网点 \(parsed.station)") +
            (parsed.carrier.isEmpty ? "" : "，\(parsed.carrier)")
    }

    private func save() {
        let item = PickupCode(
            code: code.trimmingCharacters(in: .whitespaces),
            station: station.trimmingCharacters(in: .whitespaces),
            carrier: carrier.trimmingCharacters(in: .whitespaces),
            platform: platform,
            note: note.trimmingCharacters(in: .whitespaces),
            rawText: smsText
        )
        modelContext.insert(item)
        dismiss()
    }
}
