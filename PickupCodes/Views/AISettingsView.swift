import SwiftUI

/// AI 增强解析设置：本机 AI 自动启用；云端 AI 默认关闭，用户自愿填 Key。
struct AISettingsView: View {
    @AppStorage(AIParser.cloudEnabledKey) private var cloudEnabled = false
    @AppStorage(AIParser.freeProxyEnabledKey) private var freeProxyEnabled = false
    @AppStorage(AIParser.cloudBaseURLKey) private var baseURL = "https://api.deepseek.com/v1"
    @AppStorage(AIParser.cloudModelKey) private var model = "deepseek-chat"
    @State private var apiKey = ""
    @State private var keySaved = false
    @State private var logs: [AIParser.TriggerLog] = []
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
                Text("默认关闭。开启并填写自己的 API Key 后，本地规则未能识别且本机模型不可用或调用失败时，才会把相关短信片段发到所填接口（默认 DeepSeek）。截图只在本机处理。Key 保存在系统钥匙串，不随备份导出。")
            }

            Section {
                Toggle("免费体验 AI 解析", isOn: $freeProxyEnabled)
                    .disabled(!AIParser.freeProxyConfigured)
                if !AIParser.freeProxyConfigured {
                    Text("即将上线：免费服务部署中，暂不可开启。")
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("免费体验（可选）")
            } footer: {
                Text("默认关闭。开启后，本地规则和本机模型都认不出的取件短信，会把脱敏后的短信片段（已移除验证码、手机号、详细地址和姓名）经开发者服务器转发到第三方 AI 服务解析。服务器不保存短信内容，只统计调用次数用于限流。免费额度有限，繁忙时可能解析失败并自动回退本地结果。填了自己的 API Key 时优先用自己的，不占免费额度。可随时关闭。")
            }

            Section {
                if logs.isEmpty {
                    Text("暂无触发记录").foregroundStyle(.secondary)
                } else {
                    ForEach(logs) { log in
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
                        logs = []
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
        .onAppear {
            keySaved = !(AIParser.cloudAPIKey ?? "").isEmpty
            logs = AIParser.triggerLogs
        }
    }
}
