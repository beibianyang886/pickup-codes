import Foundation

@main
struct ServiceTests {
    @MainActor
    static func main() async throws {
        var checks = 0
        func check(_ value: Bool, _ name: String) {
            precondition(value, name)
            checks += 1
        }
        let project = try String(contentsOfFile: "PickupCodes.xcodeproj/project.pbxproj", encoding: .utf8)
        let definitions = project.split(separator: "\n").compactMap { line -> String? in
            guard line.contains(" = {"), let token = line.split(whereSeparator: \.isWhitespace).first,
                  token.count == 24, token.allSatisfy(\.isHexDigit) else { return nil }
            return String(token)
        }
        check(!definitions.isEmpty && Set(definitions).count == definitions.count, "工程对象标识唯一")
        let plist = try PropertyListSerialization.propertyList(
            from: Data(contentsOf: URL(fileURLWithPath: "PickupCodes/Info.plist")),
            format: nil) as! [String: Any]
        let schemes = plist["LSApplicationQueriesSchemes"] as! [String]
        let fm = FileManager.default
        for target in PlatformJump.targets {
            let assets = "PickupCodes/Assets.xcassets/platform-\(target.id).imageset/Contents.json"
            check(fm.fileExists(atPath: assets), "图标")
            var attempts: [URL] = []
            let app = await PlatformJump.resolve(target) { url in attempts.append(url); return true }
            check(app == .app && attempts.count == 1, "首选直达")
            if target.fallbackAppURL != nil {
                var calls = 0
                let fallback = await PlatformJump.resolve(target) { _ in calls += 1; return calls == 2 }
                check(fallback == .fallback, "首选失败，改用备用入口")
            }
            let web = await PlatformJump.resolve(target) { url in
                if url.scheme == "https" { return true }
                check(schemes.contains(url.scheme!), "Scheme 必须声明")
                return false
            }
            check(web == .web, "未安装时回退网页")
            check(await PlatformJump.resolve(target) { _ in false } == .failed, "全部失败")
        }
        let prefs = UserDefaults.standard
        let keys = ["platformJump.order", "platformJump.hidden"]
        let saved = keys.map { prefs.object(forKey: $0) }
        defer { for (key, value) in zip(keys, saved) { prefs.set(value, forKey: key) } }
        keys.forEach { prefs.removeObject(forKey: $0) }
        let ids = Array(PlatformJump.targets.map(\.id).reversed())
        PlatformJump.saveOrder(ids)
        check(PlatformJump.visibleTargets.map(\.id) == ids, "保存自定义顺序")
        ids.forEach { PlatformJump.setHidden($0, true) }
        check(PlatformJump.visibleTargets.isEmpty, "全部关闭后不应恢复全部入口")
        PlatformJump.setHidden(ids[1], false)
        check(PlatformJump.visibleTargets.map(\.id) == [ids[1]], "单独恢复入口")
        PlatformJump.setHidden(ids[0], false)
        check(PlatformJump.visibleTargets.map(\.id) == Array(ids.prefix(2)), "恢复后保留原顺序")
        let guide = try String(contentsOfFile: "PickupCodes/Views/OnboardingView.swift", encoding: .utf8)
        for index in 1...5 {
            let data: Data
            if index <= 3 {
                let name = "onboard-step\(index)"
                data = try Data(contentsOf: URL(fileURLWithPath: "PickupCodes/Assets.xcassets/\(name).imageset/\(name).jpg"))
            } else {
                let marker = "private static let step\(index) = \"\"\""
                let chunk = guide.components(separatedBy: marker)[1].components(separatedBy: "\"\"\"")[0]
                data = Data(base64Encoded: chunk, options: .ignoreUnknownCharacters)!
            }
            check(data.starts(with: [0xff, 0xd8]) && data.suffix(2) == Data([0xff, 0xd9]), "教程图片 \(index)")
        }
        let payload = Data(###"{"tag_name":"build-141","body":"## **取件通**","html_url":"https://example.org"}"###.utf8)
        if case .updateAvailable(let info) = UpdateChecker.result(data: payload, status: 200, installed: 140) {
            check(info.notes == "取件通" && info.releaseURL.host == "github.com", "新版本提示与下载地址")
        } else { preconditionFailure("新版") }
        if case .upToDate = UpdateChecker.result(data: payload, status: 200, installed: 141) { checks += 1 }
        else { preconditionFailure("相同版本") }
        for status in [403, 429, 404, 500, 200] {
            let result = UpdateChecker.result(data: Data("{}".utf8), status: status, installed: 141)
            switch (status, result) {
            case (403, .rateLimited), (429, .rateLimited), (404, .privateOrNotFound), (500, .failed), (200, .failed): checks += 1
            default: preconditionFailure("错误响应 \(status)")
            }
        }
        let quarkPayload = Data(###"{"tag_name":"build-180","body":"更新内容\n夸克下载：https://pan.quark.cn/s/abc123XYZ"}"###.utf8)
        if case .updateAvailable(let info) = UpdateChecker.result(data: quarkPayload, status: 200, installed: 179) {
            check(info.quarkURL?.absoluteString == "https://pan.quark.cn/s/abc123XYZ"
                  && !info.notes.contains("pan.quark.cn"), "夸克链接提取且不进更新说明")
        } else { preconditionFailure("夸克新版") }
        let now = Date(timeIntervalSince1970: 1_000_000)
        check(!UpdateChecker.shouldPrompt(build: 180, snoozedBuild: 180,
                                          snoozedAt: now.timeIntervalSince1970 - 3600, now: now),
              "稍后更新 24 小时内不弹")
        check(UpdateChecker.shouldPrompt(build: 180, snoozedBuild: 180,
                                         snoozedAt: now.timeIntervalSince1970 - 25 * 3600, now: now),
              "稍后更新超过 24 小时再弹")
        check(UpdateChecker.shouldPrompt(build: 181, snoozedBuild: 180,
                                         snoozedAt: now.timeIntervalSince1970, now: now),
              "更新版本立即弹")
        // 身份码刷新跳转与过期提醒
        let taobaoRefresh = PlatformJump.identityRefreshTarget("taobao")
        check(taobaoRefresh?.appURL.contains("authCode.html") == true
              && taobaoRefresh?.fallbackAppURL == "taobao://", "淘宝刷新走身份码页、兜底开淘宝")
        let pddRefresh = PlatformJump.identityRefreshTarget("pinduoduo")
        check(pddRefresh?.appURL == "pinduoduo://com.xunmeng.pinduoduo/mdkd/package?tab=ID_CODE&entry_source=11",
              "拼多多刷新 scheme 原样")
        check(PlatformJump.identityRefreshTarget("jd") == nil, "无身份码平台不给刷新入口")
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!
        let imported = cal.date(from: DateComponents(year: 2026, month: 12, day: 20, hour: 23))!
        let day7 = cal.date(from: DateComponents(year: 2026, month: 12, day: 27, hour: 1))!
        let day8 = cal.date(from: DateComponents(year: 2026, month: 12, day: 28, hour: 1))!
        check(PlatformJump.identityAgeDays(importedAt: imported, now: imported, calendar: cal) == 0, "导入当天 0 天")
        check(PlatformJump.identityStaleWarning(importedAt: imported, now: day7, calendar: cal) == nil, "7 天不提醒")
        check(PlatformJump.identityStaleWarning(importedAt: imported, now: day8, calendar: cal)
              == "已导入 8 天，身份码可能过期，建议刷新", "超过 7 天提醒刷新")
        print("通过 \(checks) 项平台入口、资源与更新检查")
    }
}
