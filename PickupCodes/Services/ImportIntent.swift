import AppIntents
import Foundation

/// 快捷指令后台导入动作（iOS 16+ App Intents）。
///
/// 与旧的 `pickupcodes://import` URL scheme 不同，本动作
/// `openAppWhenRun = false`：系统在后台唤起 App 进程执行，
/// 不把 App 拉到前台，因此 iPhone 锁屏时短信自动化也能
/// 解析入库，不再报「无法打开取件通，因为 iPhone 已锁定」。
/// URL scheme 仍保留作备用通道（需解锁状态）。
struct ImportPickupCodesIntent: AppIntent {
    static var title: LocalizedStringResource = "导入取件码"
    static var description = IntentDescription(
        "把短信文本在后台解析并导入取件通，不打开 App，锁屏时也能自动入库。")
    static var openAppWhenRun: Bool = false

    @Parameter(title: "短信文本",
               description: "要解析的短信全文，一般选「输入快捷指令的信息」。")
    var text: String

    static var parameterSummary: some ParameterSummary {
        Summary("导入取件码：\(\.$text)")
    }

    func perform() async throws
        -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let message = await AutoImport.importInBackground(text: text)
        return .result(value: message,
                       dialog: IntentDialog(stringLiteral: message))
    }
}
