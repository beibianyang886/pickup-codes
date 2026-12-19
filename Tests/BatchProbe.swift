import Foundation

/// 独立的大批量解析复测。编译与运行命令见 BUILD151-AUDIT.md。
@main
enum BatchProbe {
    static func main() {
        let savedRules = CustomRules.rules
        let savedWords = CustomRules.blocklist
        defer {
            CustomRules.rules = savedRules
            CustomRules.blocklist = savedWords
        }
        CustomRules.rules = [.init(keyword: "一号快递房", station: "东门"),
                             .init(keyword: "二号快递房", station: "西门")]
        CustomRules.blocklist = ["广告"]
        var blocks: [String] = []
        for index in 0..<500 {
            let code = String(601200 + index)
            blocks.append("【中通】一号快递房，取件码\(code)。")
            let west = "【中通】二号快递房，取件码\(code)。"
            blocks.append(west)
            if index.isMultiple(of: 10) {
                blocks += ["【银行】验证码\(864400 + index)。", "【中通】广告，取件码\(736800 + index)。", west]
            }
        }
        let input = blocks.joined()
        let start = Date()
        let result = PickupCodeParser.parseAll(input)
        let elapsed = Int(Date().timeIntervalSince(start) * 1000)
        precondition(result.count == 1000)
        for index in 0..<500 {
            let east = result[2 * index]
            let west = result[2 * index + 1]
            precondition(east.station == "东门" && west.station == "西门")
            precondition(east.code == String(601200 + index) && west.code == east.code)
            precondition(east.rawText.contains("一号快递房") && west.rawText.contains("二号快递房"))
        }
        print("\(blocks.count) 条短信，东门和西门各 500 件，逐项核对通过，解析用时 \(elapsed) ms")
    }
}
