import SwiftUI
import PhotosUI
import Vision
import ImageIO

struct ImportBatch: Identifiable {
    let id = UUID()
    let items: [ParsedPickup]
    let source: String
}

struct ImportReviewView: View {
    let batch: ImportBatch
    let onSaved: (Int) -> Void
    @EnvironmentObject private var store: PickupStore
    @Environment(\.dismiss) private var dismiss
    @State private var drafts: [ParsedPickup]
    @State private var selected: Set<Int>
    @State private var keepDuplicates = false

    init(batch: ImportBatch, onSaved: @escaping (Int) -> Void) {
        self.batch = batch
        self.onSaved = onSaved
        _drafts = State(initialValue: batch.items)
        _selected = State(initialValue: Set(batch.items.indices))
    }

    private var normalized: [ParsedPickup] {
        drafts.enumerated().map { index, draft in
            var item = draft
            item.code = draft.code.trimmingCharacters(in: .whitespacesAndNewlines)
            item.station = draft.station.trimmingCharacters(in: .whitespacesAndNewlines)
            if item.code != batch.items[index].code { item.rawText = "" }
            return item
        }
    }

    var body: some View {
        let items = normalized
        let chosen = items.indices.compactMap { index -> ParsedPickup? in
            guard selected.contains(index), !items[index].code.isEmpty, items[index].code.count <= 32 else { return nil }
            return items[index]
        }
        let unique = AutoImport.newCandidates(chosen, existing: store.codes)
        let fresh = keepDuplicates ? chosen : unique
        let groups = Dictionary(grouping: chosen) { AutoImport.duplicateKey(code: $0.code, station: $0.station) }
        let existing = Set(store.codes.lazy.filter { !$0.isPickedUp }.map {
            AutoImport.duplicateKey(code: $0.code, station: $0.station)
        })
        return NavigationStack {
            List {
                Section {
                    Text("已选 \(selected.count) 条，可新增 \(fresh.count) 条。无效的记录会跳过。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    if chosen.count > unique.count {
                        Toggle("保留勾选的同码同站记录", isOn: $keepDuplicates)
                        Text("默认跳过重复项。若快递公司或尾号不同，请核对后再开启。")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                ForEach(items.indices, id: \.self) { index in
                    let item = items[index]
                    let key = AutoImport.duplicateKey(code: item.code, station: item.station)
                    Section {
                        Toggle("导入第 \(index + 1) 条", isOn: Binding(
                            get: { selected.contains(index) },
                            set: { if $0 { selected.insert(index) } else { selected.remove(index) } }
                        ))
                        TextField("取件码", text: $drafts[index].code)
                            .font(.system(.headline, design: .monospaced))
                            .autocorrectionDisabled()
                        TextField("驿站或快递柜", text: $drafts[index].station)
                        TextField("快递公司", text: $drafts[index].carrier)
                        TextField("备注", text: $drafts[index].note)
                        Picker("平台", selection: $drafts[index].platform) {
                            ForEach(PickupPlatform.allCases) { Text($0.rawValue).tag($0) }
                        }
                        if item.code.isEmpty || item.code.count > 32 {
                            Text("请填写 1 到 32 位取件码").foregroundStyle(.red)
                        } else if existing.contains(key) {
                            Label("待取列表已有同码同站记录", systemImage: "exclamationmark.circle")
                                .foregroundStyle(.orange)
                        } else if (groups[key]?.count ?? 0) > 1 {
                            Label("本批有同码同站记录", systemImage: "exclamationmark.circle")
                                .foregroundStyle(.orange)
                        } else if item.station.isEmpty {
                            Text("未识别出驿站，建议核对").foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .navigationTitle("核对取件码")
            .navigationBarTitleDisplayMode(.inline)
            .scrollDismissesKeyboard(.interactively)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("导入 \(fresh.count) 条") {
                        let source = fresh.count == items.count ? batch.source : ""
                        AutoImport.insert(fresh, rawText: source, into: store, keepDuplicates: keepDuplicates, onSaved: onSaved)
                        dismiss()
                    }
                    .disabled(fresh.isEmpty)
                }
            }
        }
    }
}

/// 仅处理用户主动选中的图片；缩略图带方向校正，原图不入库。
enum ScreenshotReader {
    static func recognize(_ data: Data) throws -> String {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 3072
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else { throw CocoaError(.fileReadCorruptFile) }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["zh-Hans", "en-US"]
        request.usesLanguageCorrection = false
        try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
            .joined(separator: "\n")
    }
}
