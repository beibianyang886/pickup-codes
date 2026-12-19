import SwiftUI

/// AI 增强解析设置：本机 AI 自动启用；云端 AI 默认关闭，用户自愿填 Key。
struct AISettingsView: View {
    @AppStorage(AIParser.cloudEnabledKey) private var cloudEnabled = false
    @AppStorage(AIParser.cloudBaseURLKey) private var baseURL = "https://api.deepseek.com/v1"
    @AppStorage(AIParser.cloudModelKey) private var model = "deepseek-chat"
    @State private var apiKey = ""
    @State private var keySaved = false
    @FocusState private var fieldFocused: Bool

    var body: some View {
        Form {
            Section {
                HStack {
                    Text("本机 AI 解析")
                    Spacer()
                    Text(AIParser.onDeviceStatusText)
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("本机 AI")
            } footer: {
                Text("iOS 26 且支持 Apple Intelligence 的设备自动启用：规则解析不出的取件短信由本机模型兜底，离线运行，数据不出手机。")
            }

            Section {
                Toggle("云端 AI 兜底", isOn: $cloudEnabled)
                if cloudEnabled {
                    TextField("接口地址", text: $baseURL).focused($fieldFocused)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    TextField("模型", text: $model).focused($fieldFocused)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    SecureField(keySaved ? "API Key（已保存，输入可更换）" : "API Key", text: $apiKey).focused($fieldFocused)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    Button("保存 API Key") {
                        AIParser.setCloudAPIKey(apiKey)
                        apiKey = ""
                        keySaved = !(AIParser.cloudAPIKey ?? "").isEmpty
                    }
                    .disabled(apiKey.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            } header: {
                Text("云端 AI（可选）")
            } footer: {
                Text("默认关闭。开启并填写自己的 API Key 后，仅当规则解析不出一封像取件短信的文本时，才会把该文本发到你填写的接口解析（OpenAI 兼容格式，默认 DeepSeek）。Key 保存在系统钥匙串，不随备份导出。")
            }

            Section {
                if AIParser.triggerLogs.isEmpty {
                    Text("暂无触发记录").foregroundStyle(.secondary)
                } else {
                    ForEach(AIParser.triggerLogs) { log in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(log.channel) · \(log.source) AI")
                                Text(log.date.formatted(date: .abbreviated, time: .shortened))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(log.success ? "认出 \(log.count) 条" : "未认出")
                                .foregroundStyle(log.success ? .green : .secondary)
                        }
                    }
                    Button("清空触发记录", role: .destructive) {
                        AIParser.clearTriggerLogs()
                    }
                }
            } header: {
                Text("最近触发记录")
            } footer: {
                Text("规则解析不出的取件短信走 AI 兜底时记录，只记时间、入口和结果，不保存短信内容；记录保留 7 天自动清理，也可手动清空。")
            }
        }
        .navigationTitle("AI 增强解析")
        .scrollDismissesKeyboard(.interactively)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("完成") { fieldFocused = false }
            }
        }
        .onAppear { keySaved = !(AIParser.cloudAPIKey ?? "").isEmpty }
    }
}
