import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// 不读取真实密钥，不发网络请求，经过生产用分段、模型响应解码、去重与存储路径。
@main
enum RecognitionFlowTests {
    @MainActor
    static func main() async throws {
        let defaults = UserDefaults.standard
        let keys = ["customRules.rules", "customRules.blocklist", "ai.triggerLog",
                    "privacy.saveSMS", "autoImport.importedFingerprints",
                    "autoImport.recentMessageFingerprints"]
        let previous = keys.map { defaults.object(forKey: $0) }
        defer { for (key, value) in zip(keys, previous) { defaults.set(value, forKey: key) } }
        defaults.set(true, forKey: "privacy.saveSMS")
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        var count = 0
        var failures: [String] = []
        func check(_ ok: Bool, _ title: String) {
            count += 1
            if !ok { failures.append(title) }
        }
        CustomRules.rules = [.init(keyword: "北门丰巢", station: "宿舍"),
                             .init(keyword: "菜鸟驿站", station: "旧配置")]
        CustomRules.blocklist = ["退订", "专属营销"]
        let pack = CustomRules.importPreset()
        check(pack.rules == 42 && pack.blocked == 12, "通用包规模")
        CustomRules.importPreset()
        check(CustomRules.rules.count == 43 && CustomRules.blocklist.count == 13, "反复更新不重复")
        check(CustomRules.blocklist.contains("专属营销") && !CustomRules.blocklist.contains("退订"), "迁移私人屏蔽词")
        check(!CustomRules.rules.contains { $0.station == "旧配置" }, "更新旧版同名规则")
        for rule in CustomRules.presetRules {
            let parsed = PickupCodeParser.parse("【\(rule.keyword)】您的包裹已到，取件码779922")
            let match = parsed?.code == "779922" &&
                (rule.station.isEmpty || parsed?.station == rule.station) &&
                (rule.platform.isEmpty || parsed?.platform.rawValue == rule.platform)
            check(match, "通用规则 \(rule.keyword) \(parsed?.station ?? "-") \(parsed?.platform.rawValue ?? "-")")
        }
        for word in CustomRules.presetBlocklist {
            check(PickupCodeParser.parseAll("【快递】\(word)取件码654321").isEmpty, "通用屏蔽 \(word)")
        }
        let east = "【丰巢】包裹已存入东门丰巢快递柜，取件码123456。"
        let west = east.replacingOccurrences(of: "东门", with: "西门")
        check(PickupCodeParser.parseAll(east + west).map(\.station) == ["东门丰巢快递柜","西门丰巢快递柜"], "品牌不能覆盖分店")
        check(PickupCodeParser.parse(east.replacingOccurrences(of: "东门", with: "北门"))?.station == "宿舍", "个人规则优先")
        check(PickupCodeParser.parse("【妈妈驿站】您的快递已到阳光小区妈妈驿站，取件码123456。")?.station == "阳光小区妈妈驿站", "保留具体地址")
        check(PickupCodeParser.parse("【多多驿站】中通快递已到，提货码ABC1234。")?.platform == .pinduoduo, "物流兜底不抢平台")
        check(PickupCodeParser.parse("【菜鸟驿站】拼多多包裹由京东快递配送，取件码123456")?.platform == .pinduoduo, "购物平台优先")
        check(PickupCodeParser.parse("【菜鸟驿站】中通快递已到，取件码123456，优惠券，退订回T")?.code == "123456", "营销尾注不误杀")
        let mixed = "【京东】包裹已到，运单号JD123456，取件码789012，验证码AB123456，请勿泄露"
        check(PickupCodeParser.parseAll(mixed).map(\.code) == ["789012"] && PickupCodeParser.parse(mixed)?.rawText == "", "运单及字母验证码")
        check(PickupCodeParser.parseAll("包裹已到，另有包裹JD663209在途。").isEmpty, "只有在途编号")
        check(PickupCodeParser.parseAll("取件码123456、654321，验证码123123").map(\.code) == ["123456", "654321"], "验证码不吞并列码")
        check(PickupCodeParser.parseAll("取件码2026-6-9").isEmpty, "非补零日期")
        for tail in ["运单号JD123456", "订单编号JD123456", "优惠券码B778899", "查询 https://abc.com/X12345", "如已取件请忽略"] {
            check(PickupCodeParser.parseAll("【丰巢】快递已入柜，开柜码A1056，" + tail).map(\.code) == ["A1056"], "附注 \(tail)")
        }
        for t in ["包裹JD778899已签收", "包裹JD778899已取件", "取件码6-1-"] {
            check(PickupCodeParser.parseAll(t).isEmpty, "非待取或残码 \(t)")
        }
        check(PickupCodeParser.parse("【丰巢】包裹已签收，请凭取件码123456取件")?.code == "123456", "保留代签待取")
        let split = "【菜鸟驿站】您的快递已到东门店，取件码6-1-\n1024"
        let detail = "【京东快递】包裹已到东门店\n取件码123456\n免费保管至明天18:00"
        let rows = "【丰巢】取件码123456\n654321"
        for input in [split, detail, rows, east + "\n" + west] {
            let local = PickupCodeParser.parseAll(input)
            let combined = await AIParser.parseWithFallback(input, providers: .init())
            check(!local.isEmpty && combined == local, "分段一致 \(input)")
        }
        check(PickupCodeParser.parse(split)?.code == "6-1-1024", "折行拼接")
        let d = PickupCodeParser.parse(detail)
        check(d?.station == "东门店" && d?.platform == .jd && d?.freeUntil != nil, "跨行元数据")
        check(PickupCodeParser.parseAll(rows).map(\.code) == ["123456", "654321"], "连续柜码")
        check(PickupCodeParser.parse("取件码是零八八三")?.code == "0883", "中文码保留前导零")
        check(PickupCodeParser.parse("取件码是十二点前领取") == nil, "不猜自然语言")
        print("通用规则及本地解析 \(count - failures.count)/\(count)")

        let ruleCount = count
        let ruleFailures = failures.count
        AIParser.clearTriggerLogs()
        let obscure = "【社区】快递放南门，报暗号 739201 领包裹"
        let payload = #"{"items":[{"code":"739201","station":"南门","platform":"菜鸟"},{"code":"000000"},{"code":"739201","station":"南门"}]}"#
        let model = "示例\n" + payload + "\n结束"
        let body = try JSONSerialization.data(withJSONObject: ["choices": [["message": ["content": model]]]])
        var requests: [URLRequest] = []
        var deviceInputs: [String] = []
        var providers = AIParser.Providers(device: { text in
            deviceInputs.append(text)
            return nil
        }, cloud: { text in
            await AIParser.cloudParse(text, baseURL: "https://example.invalid/v1/", key: "mock", model: "mock-model") { request in
                requests.append(request)
                return (body, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            }
        })
        let result = await AIParser.parseWithFallback(east + "\n" + obscure + "\n" + west, providers: providers)
        check(result.map(\.code) == ["123456","739201","123456"], "只有中间一条走 AI，保持顺序")
        check(result.filter(\.aiParsed).map(\.rawText) == [obscure], "AI 删除幻觉与重复，原文隔离")
        check(result.first(where: \.aiParsed)?.platform == .taobao, "菜鸟映射")
        check(requests.count == 1 && deviceInputs == [obscure], "本机失败后云端兜底")
        let req = requests.first
        check(req?.url?.absoluteString == "https://example.invalid/v1/chat/completions" &&
              req?.httpMethod == "POST" && req?.value(forHTTPHeaderField: "Authorization") == "Bearer mock", "请求地址、方法和鉴权")
        func sent(_ request: URLRequest?) -> String? {
            guard let data = request?.httpBody, let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let messages = json["messages"] as? [[String: String]], json["model"] as? String == "mock-model"
            else { return nil }
            return messages.last?["content"]
        }
        check(sent(req) == obscure, "只提交未识别的短信")
        check(AIParser.triggerLogs.map(\.source) == ["云端","本机"] && AIParser.triggerLogs.first?.count == 1, "日志区分两次模型尝试")
        let tagged = obscure + "。验证码 556677 请勿泄露"
        let safe = await AIParser.parseWithFallback(tagged, providers: providers)
        check(sent(requests.last) == obscure + "。凭据已隐藏 请勿泄露", "检查实际请求体已打码")
        check(safe.count == 1 && safe.first?.rawText == "", "凭据短信不保存原文")
        let calls = requests.count
        for unsafe in ["快递验证码123456789012", "包裹验证码1234 5678", "包裹验证码AB123456", "快递安全码 １２ ３４５６",
                       "快递验证码1234.5678", "快递验证码1234—5678", "包裹JD778899已签收", "包裹JD778899已取件",
                       "包裹JD663209在途", "包裹已发货，单号739201", "【快递】贷款739201", "快递验证码123456", "快递专属营销739201"] {
            let ignored = await AIParser.parseWithFallback(unsafe, providers: providers)
            check(ignored.isEmpty && calls == requests.count, "禁止上传 \(unsafe)")
        }
        _ = await AIParser.parseWithFallback(obscure, allowCloud: false, channel: "截图识别", providers: providers)
        check(requests.count == calls, "截图不得访问云端")
        providers.device = { text in AIParser.decode(model, rawText: text) }
        let offline = await AIParser.parseWithFallback(obscure, providers: providers)
        check(offline.map(\.code) == ["739201"] && offline.first?.aiParsed == true && requests.count == calls, "本机成功不调用云端")
        check(AIParser.decode("broken", rawText: obscure) == nil, "模型响应损坏")
        for status in [200, 401, 429, 500] {
            let parsed = await AIParser.cloudParse(obscure, baseURL: "https://example.invalid", key: "mock", model: "test") { request in
                (status == 200 ? Data("bad".utf8) : body,
                 HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
            }
            check(parsed == nil, "拒绝非法响应 \(status)")
        }
        let timeout = await AIParser.cloudParse(obscure, baseURL: "https://example.invalid", key: "mock", model: "test") { _ in
            throw URLError(.timedOut)
        }
        check(timeout == nil, "超时安全返回")
        // 免费体验档：签名向量与 worker.js 对齐（python hmac 独立算出）
        check(AIParser.freeProxySignature(deviceID: "device-1234", ts: 1700000000000,
                                          text: "包裹暗号739201", secret: "test-secret")
              == "97b82a50365814adcd06c95f5d22e4556f55558c7b7fa4878435e89250b2d30e", "免费档签名向量")
        check(AIParser.freeProxyConfigured && AIParser.freeProxyEndpoint.hasPrefix("https://"),
              "免费档端点已配置且为 https")
        var freeRequests: [URLRequest] = []
        let freeOK = await AIParser.freeProxyParse(obscure, endpoint: "https://proxy.example.invalid",
                                                   secret: "test-secret", deviceID: "device-1234") { request in
            freeRequests.append(request)
            return (Data(payload.utf8),
                    HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        check(freeOK?.first?.code == "739201" && freeRequests.first?.url?.path == "/parse"
              && freeRequests.first?.timeoutInterval == 8, "免费档成功解析与短超时")
        for status in [400, 401, 429, 503] {
            let degraded = await AIParser.freeProxyParse(obscure, endpoint: "https://proxy.example.invalid",
                                                         secret: "test-secret", deviceID: "device-1234") { request in
                (Data("{\"error\":\"x\",\"fallback\":true}".utf8),
                 HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
            }
            check(degraded == nil, "免费档降级 \(status)")
        }
        // 顺序：自带 Key 云端优先于免费档；云端失败才走免费档并记触发来源
        AIParser.clearTriggerLogs()
        var order: [String] = []
        let freeProviders = AIParser.Providers(
            device: { _ in order.append("device"); return nil },
            cloud: { _ in order.append("cloud"); return nil },
            freeProxy: { text in order.append("free"); return AIParser.decode(payload, rawText: text) })
        let freeResult = await AIParser.parseWithFallback(obscure, providers: freeProviders)
        check(order == ["device", "cloud", "free"] && freeResult.map(\.code) == ["739201"], "免费档排在自带Key之后")
        check(AIParser.triggerLogs.first?.source == "免费体验", "免费档触发记录来源")
        order = []
        let cloudFirst = AIParser.Providers(
            device: { _ in order.append("device"); return nil },
            cloud: { text in order.append("cloud"); return AIParser.decode(payload, rawText: text) },
            freeProxy: { _ in order.append("free"); return nil })
        _ = await AIParser.parseWithFallback(obscure, providers: cloudFirst)
        check(order == ["device", "cloud"], "自带Key成功不占免费额度")
        order = []
        let deviceEmpty = AIParser.Providers(
            device: { _ in order.append("device"); return [] },
            cloud: { _ in order.append("cloud"); return nil },
            freeProxy: { _ in order.append("free"); return nil })
        _ = await AIParser.parseWithFallback(obscure, providers: deviceEmpty)
        check(order == ["device"], "本机明确空结果不往下走")
        for url in ["http://example.invalid","https://example.invalid?key=1","/missing"] {
            let rejected = await AIParser.cloudParse(obscure, baseURL: url, key: "mock", model: "test") { _ in
                fatalError("不允许发送")
            }
            check(rejected == nil, "拒绝不适用的地址 \(url)")
        }
        for t in ["包裹739201在途","包裹运单号739201","包裹尾号739201","快递739201元","包裹739201号柜"] {
            check(!AIParser.validate(.init(code: "739201"), in: t), "AI 防误报 \(t)")
        }
        // 回归：模型返回全角/小写/分组码与平台别名时仍应通过校验入库。
        check(AIParser.normalizedCode(" １２３４５６ ") == "123456", "全角码归一")
        check(AIParser.normalizedCode("jd 552108") == "JD552108", "小写与空格归一")
        check(AIParser.normalizedCode("8−2−3456") == "8-2-3456", "减号与首尾连字符")
        check(AIParser.normalizedCode("--ＡＢ １２３４--") == "AB1234", "全角字母与首尾连字符")
        let normalizedModel = #"{"items":[{"code":"１２３４５６","station":"幸福路驿站","platform":"菜鸟"},{"code":"b-2-3456","station":"多多驿站","platform":"拼多多"},{"code":"JD 552108","platform":"JD"},{"code":"654321","platform":"抖音"},{"code":"765432","platform":"未知平台"}]}"#
        let normalizedItems = AIParser.decode(normalizedModel, rawText: "原文") ?? []
        check(normalizedItems.map(\.code) == ["123456", "B-2-3456", "JD552108", "654321", "765432"], "模型码形态统一")
        check(normalizedItems.map(\.platform) == [.taobao, .pinduoduo, .jd, .douyin, .sms], "模型平台别名映射")
        let fullWidthText = "【社区】快递放南门，报暗号 ７３９２０１ 领包裹"
        check(AIParser.validate(.init(code: "７３９２０１"), in: fullWidthText), "全角码校验通过")
        check(AIParser.verifiedItems([.init(code: "７３９２０１", station: "南门")], in: fullWidthText, rules: CustomRules()).map(\.code) == ["739201"], "全角码通过原文核对")
        let store = PickupStore(support: root)
        func receive(_ input: String) async -> String {
            await AutoImport.importInBackground(text: input, store: store, providers: providers) { _ in }
        }
        check(await receive(obscure).contains("由 AI 解析"), "后台来源提示")
        check(await receive(obscure).contains("未重复"), "AI 重放")
        let persisted = PickupStore(support: root).codes
        check(persisted.count == 1 && persisted.first?.aiParsed == true, "重启保留 AI 标记")
        let backup = BackupService.exportData(codes: persisted, includeRawText: false)!
        let restored = BackupService.newRecords(from: BackupService.decode(backup)!, existing: [])
        check(restored.first?.aiParsed == true && restored.first?.rawText == "", "脱敏备份保留来源")
        for _ in 0..<22 { _ = await AIParser.parseWithFallback(obscure, providers: providers) }
        let logData = defaults.data(forKey: "ai.triggerLog")!
        check(AIParser.triggerLogs.count == 20 && !String(decoding: logData, as: UTF8.self).contains("739201"), "日志上限与隐私")
        AIParser.clearTriggerLogs()
        check(AIParser.triggerLogs.isEmpty, "清空日志")
        print("AI 解析与接口模拟 \(count - ruleCount - failures.count + ruleFailures)/\(count - ruleCount)")

        check(await receive(east + west).contains("已导入 2"), "同码不同柜真实落盘")
        let reminder = east + "包裹滞留，请尽快取件，免费保管至明天18:00"
        check(await receive(reminder).contains("已更新 1"), "滞留更新不新增")
        check(await receive(reminder).contains("未重复"), "相同提醒幂等")
        let restart = PickupStore(support: root)
        let eastItem = restart.codes.first { $0.station == "东门丰巢快递柜" }!
        check(eastItem.freeUntil != nil && eastItem.note == "即将超时" && restart.codes.count == 3, "滞留重启")
        check(restart.codes.first(where: { $0.station == "西门丰巢快递柜" })?.note == "", "不影响另一个柜")
        let earlier = ParsedPickup(code: eastItem.code, station: eastItem.station, freeUntil: Date())
        check(AutoImport.plan([earlier], existing: restart.codes).updates[eastItem.uuid]?.freeUntil == earlier.freeUntil, "更早截止")
        var conflict = eastItem
        conflict.uuid = UUID()
        check(AutoImport.plan([earlier], existing: [eastItem, conflict]).count == 0, "不猜同码同站更新对象")
        let t = ParsedPickup(code: "123456", station: eastItem.station, note: "尾号1234")
        conflict.note = "尾号1234 · 即将超时"
        check(AutoImport.plan([t], existing: [conflict], background: true).count == 0, "提醒标签不改变尾号身份")
        let counter = PickupStore(support: root.appendingPathComponent("station"))
        let first = PickupCode(code: "8-1-1111", station: "东门店", carrier: "中通", createdAt: Date(timeIntervalSince1970: 100))
        let second = PickupCode(code: "8-1-2222", station: "东门快递超市", carrier: "申通", createdAt: Date(timeIntervalSince1970: 200))
        let third = PickupCode(code: "8-1-3333", station: "东门店", carrier: "圆通", createdAt: Date(timeIntervalSince1970: 300))
        let other = PickupCode(code: "8-1-1111", station: "西门店")
        let done = PickupCode(code: "1001", station: "东门店", isPickedUp: true)
        counter.insert(contentsOf: [first,second,third,other,done])
        var aliases = StationAliases()
        aliases.assign(["东门店","东门快递超市"], to: "小区东门")
        let results = PickupResults(counter.codes, query: "申通", status: .pending, platform: nil, aliases: aliases)
        check(results.count == 1, "筛选仅见申通")
        let group = results.groups[0].expanded(in: counter.codes, aliases: aliases, order: .oldest)
        check(group.items.map(\.uuid) == [first.uuid, second.uuid, third.uuid], "到站展开别名组，排除已取和其他站")
        func pending() -> Set<UUID> { Set(counter.codes.filter { !$0.isPickedUp }.map(\.uuid)) }
        counter.setPickedUp(id: second.uuid, pickedUp: true)
        check(group.nextPending(after: 1, pending: pending()) == 2, "从中间取件")
        counter.setPickedUp(id: third.uuid, pickedUp: true)
        check(group.nextPending(after: 2, pending: pending()) == 0, "末尾回到第一件")
        counter.setPickedUp(id: first.uuid, pickedUp: true)
        check(group.nextPending(after: 0, pending: pending()) == nil && pending() == [other.uuid], "本站取完不影响其他站")
        counter.setPickedUp(id: first.uuid, pickedUp: false)
        check(group.nextPending(after: 2, pending: pending()) == 0, "撤销最后一件")
        check(await counter.waitForWrites(), "批次落盘")
        let reopened = PickupStore(support: root.appendingPathComponent("station"))
        check(reopened.item(id: first.uuid)?.isPickedUp == false && reopened.item(id: second.uuid)?.isPickedUp == true, "重启保留取件和撤销")
        check(group.expanded(in: [], aliases: aliases, order: .oldest).items.isEmpty, "旧筛选结果不展示已删除记录")
        let reimport = ParsedPickup(code: third.code, station: third.station)
        check(AutoImport.plan([reimport], existing: reopened.codes).count == 1, "已取后可重用同码")
        // 2026-12-20 模拟用户审计修复回归
        for tail in ["凭码可免费领取环保袋一个", "积分兑换好礼活动进行中", "限时秒杀专场别错过"] {
            check(PickupCodeParser.parseAll("【菜鸟驿站】包裹已到站，取件码7-7-3344，" + tail).map(\.code) == ["7-7-3344"],
                  "屏蔽词营销尾巴不误杀 \(tail)")
        }
        check(PickupCodeParser.parseAll("包裹已到驿站【取件码-12-3-4567】请凭码领取").map(\.code) == ["12-3-4567"],
              "括号码标签连字符")
        check(!AIParser.redactingCredentials("动态密码：123 456，包裹已到").contains("123"),
              "空格分组凭据遮盖")
        check(!AIParser.redactingCredentials("验证码AB1234请勿泄露，包裹已到").contains("AB1234"),
              "字母数字凭据遮盖")
        let cal = Calendar(identifier: .gregorian)
        let noon = cal.date(from: DateComponents(year: 2026, month: 12, day: 20, hour: 12))!
        check(LockerDeadline.detect("免费保管至明天上午9点", now: noon, calendar: cal)
              == cal.date(from: DateComponents(year: 2026, month: 12, day: 21, hour: 9)),
              "免费期明天上午")
        check(LockerDeadline.detect("免费保管至今晚22点", now: noon, calendar: cal)
              == cal.date(from: DateComponents(year: 2026, month: 12, day: 20, hour: 22)),
              "免费期今晚")
        check(LockerDeadline.detect("免费保管至明天晚上9点", now: noon, calendar: cal)
              == cal.date(from: DateComponents(year: 2026, month: 12, day: 21, hour: 21)),
              "免费期明天晚上")
        let smsGroup = PickupCode(code: "9-9-0001", station: "", platform: .other)
        check(PickupResults([smsGroup], query: "短信", status: .all, platform: nil).count == 1,
              "搜索短信组标签")
        var snoozed = PickupCode(code: "9-9-0002", station: "东门店",
                                 freeUntil: noon.addingTimeInterval(3600))
        snoozed.snoozedUntil = noon.addingTimeInterval(7200)
        check(PickupReminder.plan([snoozed], now: noon, limit: 10).allSatisfy { $0.hours >= 0 },
              "稍后提醒抑制免费期提醒")
        let phoneLike = PickupCode(code: "13800138000", station: "东门店")
        check(PickupShare([phoneLike]).text.contains("13800138000"), "分享不脱敏取件码")
        // build-187 复测第一批回归
        let arrive = "【丰巢】包裹已存入东门丰巢快递柜，取件码123456。"
        let urge = "【丰巢】包裹已存入东门丰巢快递柜，取件码123456，包裹滞留，免费保管至明天18:00。"
        for batch in [arrive + "\n" + urge, urge + "\n" + arrive] {
            let mergedBatch = PickupCodeParser.parseAll(batch)
            check(mergedBatch.count == 1 && mergedBatch.first?.freeUntil != nil
                  && mergedBatch.first?.note.contains("即将超时") == true,
                  "同批到件催取合并 \(batch.prefix(12))")
        }
        let late = ParsedPickup(code: "123456", station: "东门丰巢快递柜",
                                freeUntil: noon.addingTimeInterval(86400))
        let early = ParsedPickup(code: "123456", station: "东门丰巢快递柜",
                                 freeUntil: noon.addingTimeInterval(3600))
        check(PickupCodeParser.deduplicated([late, early]).first?.freeUntil == early.freeUntil,
              "同批截止取较早")
        check(!AIParser.redactingCredentials("验证码 12 34 56 78 90，请勿泄露").contains("90"),
              "分组验证码整段遮")
        check(!AIParser.redactingCredentials("验证码 123 456 7，请勿泄露").contains("456"),
              "分组验证码尾巴遮")
        let pii = AIParser.redactingCredentials("张三，包裹到幸福路3号楼101室，报暗号739201领取，联系电话13800138000")
        check(!pii.contains("张三") && !pii.contains("幸福路") && !pii.contains("13800138000")
              && pii.contains("739201"), "姓名门牌手机号脱敏 \(pii)")
        var captured: [String] = []
        let secretProviders = AIParser.Providers(device: { input in
            captured.append(input)
            return [ParsedPickup(code: "739201", station: "南门")]
        })
        let withCredential = await AIParser.parseWithFallback(
            "【社区】快递放南门，报暗号739201领包裹，免费保管至明天18:00。验证码 556677 请勿泄露",
            providers: secretProviders)
        check(withCredential.count == 1 && withCredential.first?.freeUntil != nil
              && withCredential.first?.rawText == ""
              && !captured.joined().contains("556677"), "含验证码保留截止且不外发")
        let twoLines = await AIParser.parseWithFallback(
            "【丰巢】包裹已存入东门丰巢快递柜，取件码123456。\n【社区】快递放南门，报暗号 739201 领包裹",
            providers: secretProviders)
        check(Set(twoLines.map(\.code)) == ["123456", "739201"], "一批两件不漏暗号")
        let sameLine = await AIParser.parseWithFallback(
            "【丰巢】包裹已存入东门丰巢快递柜，取件码123456，另有包裹放南门，报暗号739201领包裹",
            providers: secretProviders)
        check(Set(sameLine.map(\.code)) == ["123456", "739201"], "同行标准码加暗号不漏")
        let pickedRecord = PickupCode(code: "123456", station: "东门丰巢快递柜",
                                      isPickedUp: true, pickedUpAt: Date(), rawText: arrive)
        check(AutoImport.plan(PickupCodeParser.parseAll(arrive), existing: [pickedRecord],
                              background: true).count == 0, "已取重放原文不新增")
        check(AutoImport.plan(PickupCodeParser.parseAll(urge), existing: [pickedRecord],
                              background: true).count == 0, "已取后催取不新增")
        var oldPicked = pickedRecord
        oldPicked.pickedUpAt = Date().addingTimeInterval(-2 * 86400)
        check(AutoImport.plan(PickupCodeParser.parseAll(arrive), existing: [oldPicked],
                              background: true).count == 1, "隔天同码新件可导入")
        let aliasKey = StationAliases.preference
        let savedAliases = defaults.object(forKey: aliasKey)
        var stationAliases = StationAliases()
        stationAliases.assign(["东门丰巢柜", "东门丰巢快递柜"], to: "小区东门")
        defaults.set(stationAliases.names, forKey: aliasKey)
        let aliasExisting = PickupCode(code: "123456", station: "东门丰巢柜")
        let aliasPlan = AutoImport.plan(PickupCodeParser.parseAll(urge),
                                        existing: [aliasExisting], background: true)
        check(aliasPlan.additions.isEmpty && aliasPlan.updates.count == 1, "同站别名参与匹配更新")
        defaults.set(savedAliases, forKey: aliasKey)
        let jdItem = ParsedPickup(code: "456789", platform: .jd)
        let taobaoItem = ParsedPickup(code: "456789", platform: .taobao)
        check(PickupCodeParser.deduplicated([jdItem, taobaoItem]).count == 2,
              "无站名不同平台同码同批保留")
        check(AutoImport.newCandidates([taobaoItem],
                                       existing: [PickupCode(code: "456789", platform: .jd)]).count == 1,
              "无站名不同平台同码分批保留")
        for (phrase, day, hour, minute) in [("今晚8点半", 20, 20, 30),
                                            ("明天上午9点半", 21, 9, 30),
                                            ("明天中午1点", 21, 13, 0),
                                            ("明晚8点", 21, 20, 0)] {
            check(LockerDeadline.detect("免费保管至" + phrase, now: noon, calendar: cal)
                  == cal.date(from: DateComponents(year: 2026, month: 12, day: day,
                                                   hour: hour, minute: minute)),
                  "口语时间 \(phrase)")
        }
        // 柜号：AI JSON 带/不带 locker、原文补提取、入库去重按柜号区分
        let aiLocker = AIParser.decode(
            #"{"items":[{"code":"123456","station":"东门丰巢快递柜","locker":"二号自助柜"}]}"#,
            rawText: "原文") ?? []
        check(aiLocker.first?.locker == "2号柜", "AI JSON locker 归一")
        let aiNoLocker = AIParser.decode(
            #"{"items":[{"code":"123456","station":"东门丰巢快递柜"}]}"#,
            rawText: "原文") ?? []
        check(aiNoLocker.count == 1 && aiNoLocker.first?.locker == "", "AI JSON 无 locker 不失败")
        let aiBareLocker = AIParser.decode(
            #"{"items":[{"code":"123456","locker":"1"}]}"#, rawText: "原文") ?? []
        check(aiBareLocker.first?.locker == "1号柜", "AI JSON 裸数字柜号归一")
        let lockerText = "【社区】快递放南门自助柜2号柜，报暗号739201领包裹"
        check(AIParser.verifiedItems([.init(code: "739201", station: "南门")],
                                     in: lockerText, rules: CustomRules()).first?.locker == "2号柜",
              "AI 漏填柜号从原文补提取")
        let lockerExisting = [PickupCode(code: "123456", station: "东门丰巢快递柜", locker: "1号柜")]
        let otherLocker = ParsedPickup(code: "123456", station: "东门丰巢快递柜", locker: "2号柜")
        let sameLockerItem = ParsedPickup(code: "123456", station: "东门丰巢快递柜", locker: "1号柜")
        let noLockerItem = ParsedPickup(code: "123456", station: "东门丰巢快递柜")
        check(AutoImport.newCandidates([otherLocker], existing: lockerExisting).count == 1,
              "同码同站不同柜分批保留")
        check(AutoImport.newCandidates([sameLockerItem], existing: lockerExisting).isEmpty,
              "同码同站同柜分批去重")
        check(AutoImport.newCandidates([noLockerItem], existing: lockerExisting).isEmpty,
              "无柜号重导入不重复入库")
        check(AutoImport.reviewCandidates([otherLocker], existing: lockerExisting).count == 1,
              "核对页同码不同柜保留")
        check(AutoImport.plan([otherLocker, sameLockerItem], existing: lockerExisting).additions == [otherLocker],
              "入库计划只新增不同柜一件")
        // build-206 审计修复回归
        // 1 同码跨平台：调序、分批、后台都不吞件、不串截止时间
        let jdEast = "【京东】包裹已到东门驿站，取件码456789"
        let taobaoUrge = "【淘宝】取件码456789，包裹滞留，免费保管至明天18:00"
        for batch in [jdEast + "\n" + taobaoUrge, taobaoUrge + "\n" + jdEast] {
            let items = PickupCodeParser.parseAll(batch)
            check(items.count == 2 && Set(items.map(\.platform)) == [.jd, .taobao]
                  && items.first { $0.platform == .jd }?.freeUntil == nil
                  && items.first { $0.platform == .taobao }?.freeUntil != nil,
                  "跨平台同码调序保留两件 \(items.map(\.platform))")
        }
        let crossStore = PickupStore(support: root.appendingPathComponent("audit-cross"))
        func receiveCross(_ text: String) async -> String {
            await AutoImport.importInBackground(text: text, store: crossStore, providers: .init()) { _ in }
        }
        _ = await receiveCross("【京东】包裹已到，取件码456789")
        _ = await receiveCross(taobaoUrge)
        check(crossStore.codes.count == 2
              && crossStore.codes.first { $0.platform == .jd }?.freeUntil == nil
              && crossStore.codes.first { $0.platform == .jd }?.note == ""
              && crossStore.codes.first { $0.platform == .taobao }?.freeUntil != nil,
              "后台跨平台催取只更新淘宝")
        let eastArrive = "【丰巢】包裹已存入东门丰巢快递柜，取件码123456。"
        let westArrive = eastArrive.replacingOccurrences(of: "东门", with: "西门")
        let noStationUrge = "包裹滞留，取件码123456，免费保管至明天18:00"
        for batch in [eastArrive + "\n" + westArrive + "\n" + noStationUrge,
                      westArrive + "\n" + eastArrive + "\n" + noStationUrge,
                      noStationUrge + "\n" + eastArrive + "\n" + westArrive] {
            let items = PickupCodeParser.parseAll(batch)
            check(items.count == 3
                  && items.filter { $0.note.contains("即将超时") }.count == 1
                  && items.first { $0.note.contains("即将超时") }?.station == "",
                  "无站催取不绑东西站 \(items.map(\.station))")
        }
        // 品牌泛称催取唯一候选时并入具体门店，不新开品牌站
        let brandUrge = PickupCodeParser.parseAll(
            eastArrive + "\n【丰巢】取件码123456，包裹滞留，免费保管至明天18:00")
        check(brandUrge.count == 1 && brandUrge.first?.station == "东门丰巢快递柜"
              && brandUrge.first?.freeUntil != nil, "丰巢催取并入具体门店")
        // 2 关闭保存原文：已取重放靠本机指纹拦截，不同柜/隔天同码放行
        defaults.set(false, forKey: "privacy.saveSMS")
        defaults.removeObject(forKey: "autoImport.recentMessageFingerprints")
        let replayStore = PickupStore(support: root.appendingPathComponent("audit-replay"))
        func receiveReplay(_ text: String) async -> String {
            await AutoImport.importInBackground(text: text, store: replayStore, providers: .init()) { _ in }
        }
        let tuXi = "【兔喜】包裹已到春天大道兔喜快递柜2号室内柜，取件码321704"
        _ = await receiveReplay(tuXi)
        check(replayStore.codes.count == 1 && replayStore.codes.first?.rawText == "",
              "关闭原文入库无原文")
        if let pickedID = replayStore.codes.first?.uuid {
            replayStore.setPickedUp(id: pickedID, pickedUp: true)
            _ = await replayStore.waitForWrites()
        }
        let replayMessage = await receiveReplay(tuXi)
        check(replayMessage.contains("未重复")
              && replayStore.codes.filter { !$0.isPickedUp }.isEmpty,
              "关闭原文已取重放不新增 \(replayMessage)")
        _ = await receiveReplay(tuXi.replacingOccurrences(of: "室内", with: "室外"))
        check(replayStore.codes.filter { !$0.isPickedUp }.count == 1
              && replayStore.codes.first { !$0.isPickedUp }?.locker == "2号室外柜",
              "同码不同柜新件放行")
        AutoImport.recordMessageFingerprint(text: "指纹过期样本",
                                            now: Date().addingTimeInterval(-31 * 86400))
        check(!AutoImport.recentMessageFingerprints()
                .contains(AutoImport.fingerprint(of: "指纹过期样本")),
              "短信指纹过期清除")
        defaults.set(true, forKey: "privacy.saveSMS")
        // 3 免费截止与可取/退回时间分层
        check(LockerDeadline.detect("请于今天17点后取件，免费保管至明天18:00", now: noon, calendar: cal)
              == cal.date(from: DateComponents(year: 2026, month: 12, day: 21, hour: 18)),
              "17点后取件不覆盖免费截止")
        check(LockerDeadline.detect("免费保管至12月21日18:00，12月24日前未取将退回", now: noon, calendar: cal)
              == cal.date(from: DateComponents(year: 2026, month: 12, day: 21, hour: 18)),
              "退回日不覆盖免费日")
        check(LockerDeadline.detect("免费保管至12月21日18:00，48小时后开始收费", now: noon, calendar: cal)
              == cal.date(from: DateComponents(year: 2026, month: 12, day: 21, hour: 18)),
              "明确免费期优先于收费时长")
        check(LockerDeadline.detect("免费保管至今晚12点", now: noon, calendar: cal)
              == cal.date(from: DateComponents(year: 2026, month: 12, day: 21, hour: 0)),
              "今晚12点是次日零点")
        check(LockerDeadline.detect("免费保管至明天晚上12点", now: noon, calendar: cal)
              == cal.date(from: DateComponents(year: 2026, month: 12, day: 22, hour: 0)),
              "明晚12点是后天零点")
        check(LockerDeadline.detect("免费保管至明日24:00", now: noon, calendar: cal)
              == cal.date(from: DateComponents(year: 2026, month: 12, day: 22, hour: 0)),
              "明日24点顺延零点")
        check(LockerDeadline.detect("免费保管至明天凌晨1点", now: noon, calendar: cal)
              == cal.date(from: DateComponents(year: 2026, month: 12, day: 21, hour: 1)),
              "明天凌晨1点")
        // 4 AI 脱敏：全角电话、连续空格验证码、幢单元室门牌、句中姓名
        let redactedFullWidth = AIParser.redactingCredentials(
            "【社区】包裹到南门，报暗号739201领取，联系电话１３８００１３８０００")
        check(!redactedFullWidth.contains("13800138000") && redactedFullWidth.contains("739201"),
              "全角电话遮挡 \(redactedFullWidth)")
        check(!AIParser.redactingCredentials("验证码12 34  56，包裹已到").contains("56"),
              "连续空格验证码整段遮")
        let redactedAddress = AIParser.redactingCredentials(
            "【社区】包裹到南门，报暗号739201领取，收件地址春天小区3幢2单元1201室")
        check(!redactedAddress.contains("1201") && !redactedAddress.contains("3幢")
              && redactedAddress.contains("739201"), "幢单元室门牌遮挡 \(redactedAddress)")
        let redactedName = AIParser.redactingCredentials(
            "【社区】包裹到南门，报暗号739201领取，收件人张三，地址幸福路8号3栋1201室")
        check(!redactedName.contains("张三") && !redactedName.contains("1201")
              && redactedName.contains("739201"), "句中收件人遮挡 \(redactedName)")
        check(!AIParser.redactingCredentials("包裹已到，联系张先生领取").contains("张先生"),
              "联系人称谓遮挡")
        // 8 后续普通通知补柜号（唯一匹配补空字段，不要求催取词）
        let supplementExisting = [PickupCode(code: "321704", station: "春天大道兔喜快递柜")]
        let supplement = PickupCodeParser.parseAll(
            "【兔喜】包裹已到春天大道兔喜快递柜2号室内柜，取件码321704")
        let supplementPlan = AutoImport.plan(supplement, existing: supplementExisting)
        check(supplementPlan.additions.isEmpty
              && supplementPlan.updates[supplementExisting[0].uuid]?.locker == "2号室内柜",
              "后续通知补柜号")
        let supplementTwice = AutoImport.plan(
            supplement,
            existing: [supplementPlan.updates[supplementExisting[0].uuid] ?? supplementExisting[0]])
        check(supplementTwice.count == 0, "补柜号重放幂等")
        // 9 强营销带码拒绝，真实件积分尾巴不误杀
        check(PickupCodeParser.parseAll("【快递】恭喜中奖，包裹已到驿站，取件码654321").isEmpty,
              "中奖带码拒绝")
        check(PickupCodeParser.parseAll("【快递】低息贷款，包裹已到驿站，取件码654321").isEmpty,
              "贷款带码拒绝")
        check(PickupCodeParser.parseAll("【菜鸟驿站】包裹已到站，取件码7-7-3344，积分兑换好礼活动进行中")
              .map(\.code) == ["7-7-3344"], "真实件积分尾巴不误杀")
        // 10 超长换行两条都导入；真超长明确部分成功且不记整段已导入
        let longStore = PickupStore(support: root.appendingPathComponent("audit-long"))
        func receiveLong(_ text: String) async -> String {
            await AutoImport.importInBackground(text: text, store: longStore, providers: .init()) { _ in }
        }
        let blankFlood = eastArrive + String(repeating: "\n", count: 20030) + westArrive
        let blankMessage = await receiveLong(blankFlood)
        check(blankMessage.contains("已导入 2") && longStore.codes.count == 2,
              "两万换行两条都导入 \(blankMessage)")
        let partialText = "【丰巢】包裹已存入南门丰巢快递柜，取件码654321。"
            + String(repeating: "啊", count: 21000) + eastArrive
        let partialMessage = await receiveLong(partialText)
        check(partialMessage.contains("仅处理前一部分")
              && !AutoImport.isImported(fingerprint: AutoImport.fingerprint(of: partialText)),
              "超长部分成功不记已导入 \(partialMessage)")
        for failure in failures { print("失败 \(failure)") }
        print("新增检查合计 \(count - failures.count)/\(count)")
        if !failures.isEmpty { exit(1) }
    }
}
