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

    var body: some View {
        Form {
            Section {
                ForEach(rules) { rule in
                    VStack(alignment: .leading, spacing: 2) {
                        Text("含「\(rule.keyword)」→ \(rule.station)")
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
                TextField("归到驿站（如 小区东门）", text: $newStation)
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
                Button("一键导入通用规则") {
                    let added = CustomRules.importPreset()
                    rules = CustomRules.rules
                    blocklist = CustomRules.blocklist
                    message = added.rules + added.blocked > 0
                        ? "已导入通用规则：新增 \(added.rules) 条规则、\(added.blocked) 个屏蔽词"
                        : "通用规则已全部导入，无需重复添加"
                }
            } header: {
                Text("通用规则包")
            } footer: {
                Text("常见驿站品牌与平台自动归类（多多/菜鸟/京东派/丰巢等），并屏蔽营销短信词。与你的现有规则合并，不会覆盖。")
            }

            Section {
                Button("复制规则口令") {
                    #if canImport(UIKit)
                    UIPasteboard.general.string = CustomRules.exportCode()
                    #endif
                    message = "口令已复制，发给家人粘贴导入即可"
                }
                TextField("粘贴规则口令导入", text: $importText)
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
    }
}
