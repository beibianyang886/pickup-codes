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
    @State private var saveFailed = false
    @State private var saving = false
    @State private var unsavedCount = 0
    @State private var pendingSource = ""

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
            if item.code != batch.items[index].code { item.rawText = ""; item.aiParsed = false }
            return item
        }
    }

    var body: some View {
        let items = normalized
        let chosen = items.indices.compactMap { index -> ParsedPickup? in
            guard selected.contains(index), !items[index].code.isEmpty, items[index].code.count <= 32 else { return nil }
            return items[index]
        }
        let standard = AutoImport.plan(chosen, existing: store.codes)
        let plan = keepDuplicates
            ? AutoImport.plan(chosen, existing: store.codes, keepDuplicates: true)
            : standard
        let aiCount = plan.additions.filter(\.aiParsed).count
        let updating = Set(plan.updates.values.map {
            AutoImport.duplicateKey(code: $0.code, station: $0.station)
        })
        // 同码同站不同柜是不同包裹，警告分组带上柜号，不误报重复。
        let groups = Dictionary(grouping: chosen) {
            AutoImport.duplicateKey(code: $0.code, station: $0.station) + "|" + $0.locker
        }
        let pendingExisting = store.codes.filter { !$0.isPickedUp }
        return NavigationStack {
            List {
                Section {
                    Text("已选 \(chosen.count) 条有效记录 · 新增 \(plan.additions.count) 件 · 更新 \(plan.updates.count) 件")
                        .font(.subheadline.bold())
                    if aiCount > 0 {
                        Label("新增包裹中有 \(aiCount) 件由 AI 解析，请核对取件码和站名。", systemImage: "sparkles")
                            .font(.callout)
                    }
                    if selected.count > chosen.count {
                        Text("有 \(selected.count - chosen.count) 条取件码无效，保存时将跳过。")
                            .foregroundStyle(.orange)
                    }
                    Text("仅保存已勾选的有效记录")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    HStack {
                        Button("全选") { selected = Set(drafts.indices) }
                        Spacer()
                        Button("全不选") { selected = [] }
                    }
                    .buttonStyle(.borderless)
                    .font(.subheadline)
                    if chosen.count > standard.additions.count {
                        Toggle("保留勾选的同码同站记录", isOn: $keepDuplicates)
                        Text("默认跳过重复项，并更新可确认的滞留提醒。开启后将全部另存为新件。")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                ForEach(items.indices, id: \.self) { index in
                    let item = items[index]
                    let key = AutoImport.duplicateKey(code: item.code, station: item.station)
                    let groupKey = key + "|" + item.locker
                    let hasExisting = pendingExisting.contains {
                        AutoImport.duplicateKey(code: $0.code, station: $0.station) == key &&
                        !item.differentParcel(carrier: $0.carrier, note: $0.note, locker: $0.locker)
                    }
                    Section {
                        if item.aiParsed {
                            Label("AI 解析", systemImage: "sparkles")
                                .font(.caption).foregroundStyle(.purple)
                        }
                        Toggle("导入第 \(index + 1) 条", isOn: Binding(
                            get: { selected.contains(index) },
                            set: { if $0 { selected.insert(index) } else { selected.remove(index) } }
                        ))
                        TextField("取件码", text: $drafts[index].code)
                            .font(.system(.headline, design: .monospaced))
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                            .keyboardType(.asciiCapable)
                        TextField("驿站或快递柜", text: $drafts[index].station)
                        TextField("快递公司", text: $drafts[index].carrier)
                        TextField("柜号（如 1号柜）", text: $drafts[index].locker)
                        TextField("备注", text: $drafts[index].note)
                        DeadlinePicker(date: $drafts[index].freeUntil)
                        Picker("平台", selection: $drafts[index].platform) {
                            ForEach(PickupPlatform.allCases) { Text($0.rawValue).tag($0) }
                        }
                        if item.code.isEmpty || item.code.count > 32 {
                            Text("请填写 1 到 32 位取件码").foregroundStyle(.red)
                        } else if updating.contains(key) {
                            Label("将更新已有包裹的提醒，保留原取件码", systemImage: "clock.arrow.circlepath")
                                .foregroundStyle(AppPalette.accent)
                        } else if hasExisting {
                            Label("待取列表已有同码同站记录", systemImage: "exclamationmark.circle")
                                .foregroundStyle(.orange)
                        } else if (groups[groupKey]?.count ?? 0) > 1 {
                            Label("本批有同码同站记录", systemImage: "exclamationmark.circle")
                                .foregroundStyle(.orange)
                        } else if item.station.isEmpty {
                            Text("未识别出驿站，建议核对").foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .allowsHitTesting(!saving && unsavedCount == 0)
            .accessibilityHidden(unsavedCount > 0)
            .interactiveDismissDisabled(saving || unsavedCount > 0)
            .alert("未能保存", isPresented: $saveFailed) {
                Button("重试保存") { retry() }
                Button("稍后再试", role: .cancel) {}
            } message: {
                Text("记录暂存在内存中。请检查存储空间后重试保存，无需重复导入。")
            }
            .navigationTitle("核对取件码")
            .navigationBarTitleDisplayMode(.inline)
            .scrollDismissesKeyboard(.interactively)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(unsavedCount > 0 ? "返回列表" : "取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if unsavedCount > 0 {
                        Button("重试保存") { retry() }
                    } else {
                        Button("保存 \(plan.count) 件") {
                            // 核对过程中可能有快捷指令同时写入，点击时以最新记录重新计算。
                            let current = AutoImport.plan(chosen, existing: store.codes, keepDuplicates: keepDuplicates)
                            guard current.count > 0 else { return }
                            // 部分勾选也记录来源指纹，避免同一短信反复弹核对
                            let source = batch.source
                            saving = true
                            AutoImport.commit(current, rawText: source, into: store,
                                                            onSaved: finish,
                                                            onFailed: {
                                                                saving = false
                                                                unsavedCount = current.count
                                                                pendingSource = source
                                                                saveFailed = true
                                                            })
                        }
                        .disabled(plan.count == 0)
                    }
                }
            }
        }
        .disabled(saving)
    }

    private func finish(_ count: Int) {
        saving = false
        onSaved(count)
        dismiss()
    }

    private func retry() {
        guard !saving else { return }
        saving = true
        Task { @MainActor in
            if !store.readyToSync { store.retrySave() }
            guard await store.waitForWrites() else {
                saving = false
                saveFailed = true
                return
            }
            if !pendingSource.isEmpty {
                AutoImport.markImported(fingerprint: AutoImport.fingerprint(of: pendingSource))
            }
            finish(unsavedCount)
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
