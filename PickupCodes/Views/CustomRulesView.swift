import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// 自定义识别规则设置：关键词映射、屏蔽词、口令分享/导入。
struct CustomRulesView: View {
    @State private var rules: [CustomRules.Rule] = CustomRules.rules
    @State private var blocklist: [String] = CustomRules.blocklist
    @State private var newKeyword = ""
    @State private var newStation = ""
    @State private var newBlock = ""
    @State private var importText = ""
    @State private var message = ""
    @State private var presetMessage = ""
    @State private var confirmPreset = false
    @State private var testText = ""
    @State private var testResult: [String] = []
    @FocusState private var fieldFocused: Bool

    var body: some View {
        Form {
            Section {
                TextField("粘贴一条取件短信试试", text: $testText, axis: .vertical)
                    .lineLimit(3...6)
                    .focused($fieldFocused)
                Button("测试识别") { runTest() }
                    .disabled(testText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                ForEach(Array(testResult.enumerated()), id: \.offset) { _, line in
                    Text(line).font(.callout)
                }
            } header: {
                Text("识别测试")
            } footer: {
                Text("粘贴短信看识别结果，以及命中了哪条规则、被哪条屏蔽词拦截。只在本机解析，不入库。")
            }
            Section {
                Button("导入或更新通用规则") {
                    fieldFocused = false
                    let keys = Set(CustomRules.presetRules.map(\.keyword))
                    if rules.contains(where: { keys.contains($0.keyword) && !CustomRules.isPreset($0) })
                        || blocklist.contains(where: CustomRules.riskyBlocklist.contains) {
                        confirmPreset = true
                    } else {
                        installPreset()
                    }
                }
                .confirmationDialog("更新会覆盖同名规则并移除「退订」「优惠券」两个旧屏蔽词。",
                                    isPresented: $confirmPreset, titleVisibility: .visible) {
                    Button("继续更新", role: .destructive) { installPreset() }
                    Button("取消", role: .cancel) {}
                }
                if !presetMessage.isEmpty { Text(presetMessage).font(.callout) }
            } header: {
                Text("通用规则包")
            } footer: {
                Text("补全常见驿站和平台，保留具体网点、其他自建规则及个人屏蔽词。购物平台优先于快递公司。")
            }
            Section {
                ForEach(rules) { rule in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(rule.station.isEmpty ? "含「\(rule.keyword)」" : "含「\(rule.keyword)」→ \(rule.station)")
                        if !rule.platform.isEmpty {
                            Text("平台：\(rule.platform)").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                .onDelete { offsets in
                    rules.remove(atOffsets: offsets)
                    CustomRules.rules = rules
                }
                TextField("短信关键词（如 1号快递房）", text: $newKeyword)
                    .focused($fieldFocused)
                TextField("归到驿站（如 小区东门）", text: $newStation)
                    .focused($fieldFocused)
                Button("添加规则") {
                    let keyword = CustomRules.clean(newKeyword)
                    let station = CustomRules.clean(newStation)
                    guard !keyword.isEmpty, !station.isEmpty else { return }
                    rules.append(.init(keyword: keyword, station: station))
                    CustomRules.rules = rules
                    newKeyword = ""; newStation = ""
                }
                .disabled(CustomRules.clean(newKeyword).isEmpty || CustomRules.clean(newStation).isEmpty ||
                          rules.contains { $0.keyword == CustomRules.clean(newKeyword) &&
                              $0.station == CustomRules.clean(newStation) && $0.platform.isEmpty })
            } header: {
                Text("关键词规则")
            } footer: {
                Text("短信含关键词时，识别到的取件码自动归到指定驿站。左滑删除。")
            }

            Section {
                ForEach(blocklist, id: \.self) { word in Text(word) }
                    .onDelete { offsets in
                        blocklist.remove(atOffsets: offsets)
                        CustomRules.blocklist = blocklist
                    }
                TextField("屏蔽词（误识别内容）", text: $newBlock)
                        .focused($fieldFocused)
                Button("添加屏蔽词") {
                    let word = CustomRules.clean(newBlock)
                    guard !word.isEmpty, !blocklist.contains(word) else { return }
                    blocklist.append(word)
                    CustomRules.blocklist = blocklist
                    newBlock = ""
                }
                .disabled(CustomRules.clean(newBlock).isEmpty || blocklist.contains(CustomRules.clean(newBlock)))
            } header: {
                Text("屏蔽词")
            }

            Section {
                Button("复制规则口令") {
                    #if canImport(UIKit)
                    UIPasteboard.general.string = CustomRules.exportCode()
                    #endif
                    message = "口令已复制，发给家人粘贴导入即可"
                }
                TextField("粘贴规则口令导入", text: $importText)
                        .focused($fieldFocused)
                Button("导入口令") {
                    if let added = CustomRules.importCode(importText) {
                        rules = CustomRules.rules
                        blocklist = CustomRules.blocklist
                        importText = ""
                        message = "新增 \(added.rules) 条规则、\(added.blocked) 个屏蔽词"
                    } else {
                        message = "口令无效，请检查是否完整复制"
                    }
                }
                .disabled(importText.isEmpty)
                if !message.isEmpty {
                    Text(message).font(.caption).foregroundStyle(.secondary)
                }
            } header: {
                Text("规则分享")
            }
        }
        .navigationTitle("自定义识别规则")
        .onChangeCompat(of: testText) { _ in testResult = [] }
        .onChangeCompat(of: rules) { _ in testResult = [] }
        .onChangeCompat(of: blocklist) { _ in testResult = [] }
        .scrollDismissesKeyboard(.interactively)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("完成") { fieldFocused = false }
            }
        }
    }

    private func installPreset() {
        let installed = CustomRules.importPreset()
        rules = CustomRules.rules
        blocklist = CustomRules.blocklist
        testResult = []
        presetMessage = "已更新 \(installed.rules) 条通用规则和 \(installed.blocked) 个通用屏蔽词"
    }

    /// 可解释的识别测试：结果 + 命中/拦截原因，不入库。
    private func runTest() {
        let text = testText.trimmingCharacters(in: .whitespacesAndNewlines)
        fieldFocused = false
        let rules = CustomRules()
        let parsed = PickupCodeParser.parseAll(text, rules: rules)
        var lines: [String] = []
        if parsed.isEmpty {
            lines.append("未识别到取件码")
            if PickupCodeParser.containsCredential(text) {
                lines.append("原因：含验证码类关键词，按防误报规则拦截")
            }
            if PickupCodeParser.transitOnly(text) {
                lines.append("原因：像在途/派件提醒，没有取件标签")
            }
            if lines.count == 1 && !rules.blocks(text) {
                lines.append("原因：没找到取件码标签或货架号格式，可试试 AI 增强解析")
            }
        } else {
            for item in parsed {
                var line = "取件码 \(item.code)"
                if !item.station.isEmpty { line += " · 驿站 \(item.station)" }
                if !item.carrier.isEmpty { line += " · \(item.carrier)" }
                line += " · 平台 \(item.platform.rawValue)"
                lines.append(line)
            }
        }
        lines += rules.explain(text)
        testResult = lines
    }
}
