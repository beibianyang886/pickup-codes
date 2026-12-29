import Foundation

@main
enum PickupCodeParserTests {
    static func main() {
        var failures = 0
        var checks = 0
        func check(_ name: String, _ condition: Bool) {
            checks += 1
            if !condition {
                print("失败：\(name)")
                failures += 1
            }
        }

        let first = "【菜鸟驿站】您的中通包裹已到，取件码123456。"
        let conflict = first + first.replacingOccurrences(of: "中通", with: "申通")
        check("同码同品牌不同快递可核对", PickupCodeParser.parseAll(conflict).count == 2)
        check("无法区分包裹时不附原文", PickupCodeParser.rawText(for: "123456", station: "菜鸟驿站", in: conflict).isEmpty)
        let second = "【多多驿站】您的圆通包裹已到，取件码123456。"
        let sameCode = PickupCodeParser.parseAll(first + "\n" + second)
        check("同码不同站分别保留", sameCode.map(\.station) == ["菜鸟驿站", "多多驿站"])
        check("平台按短信识别", sameCode.map(\.platform) == [.sms, .pinduoduo])
        check("快递公司按短信识别", sameCode.map(\.carrier) == ["中通", "圆通"])
        check("原文按短信保存", sameCode.map(\.rawText) == [first, second])
        check("手动指定第二个驿站", PickupCodeParser.rawText(for: "123456", station: "多多驿站", in: first + second) == second)
        check("同码且驿站不明时原文留空", PickupCodeParser.rawText(for: "123456", station: "", in: first + second).isEmpty)
        check("单码编辑驿站后保留原文", PickupCodeParser.rawText(for: "123456", station: "东门", in: first) == first)
        check("重复短信只保留第一条原文", PickupCodeParser.parseAll(first + first).map(\.rawText) == [first])
        let greetings = "您的包裹已到东门菜鸟驿站，取件码8888。您的包裹已到西门妈妈驿站，取件码8888。"
        check("无抬头同码不同站", PickupCodeParser.parseAll(greetings).map(\.station) == ["东门菜鸟驿站", "西门妈妈驿站"])
        let carriers = "中通包裹已到东门菜鸟驿站，取件码8888。韵达包裹已到西门妈妈驿站，取件码8888。"
        check("快递公司开头同码不同站", PickupCodeParser.parseAll(carriers).map(\.station) == ["东门菜鸟驿站", "西门妈妈驿站"])

        let verification = "【测试银行】您的验证码为\"654321\"，请勿透露。"
        check("验证码不借用邻近短信的取件上下文", PickupCodeParser.parseAll(first + verification).map(\.code) == ["123456"])
        let delivery = "您的快递已到，取件码5555。"
        let login = "您的验证码为「123456」。"
        check("无抬头验证码在后", PickupCodeParser.parseAll(delivery + login).map(\.rawText) == [delivery])
        check("无抬头验证码在前", PickupCodeParser.parseAll(login + delivery).map(\.rawText) == [delivery])
        check("无取件码的抬头不串入原文", PickupCodeParser.parseAll("【天气】今日晴。" + first).map(\.rawText) == [first])
        check("一条短信重复提及同一码", PickupCodeParser.parseAll(first + "请凭123456取件。").count == 1)
        check("方括号里的货架码不是抬头", PickupCodeParser.parse("【菜鸟驿站】请凭【8-2-3456】取件")?.station == "菜鸟驿站")
        let branch = "【菜鸟驿站】您的快递已到【东门店】，取件码123456。"
        check("正文店名保留原抬头", PickupCodeParser.parse(branch)?.rawText == branch)
        check("方括号里的取件码标签不是抬头", PickupCodeParser.parse("【菜鸟驿站】【取件码】8-2-3456")?.station == "菜鸟驿站")
        check("全角货架码", PickupCodeParser.parse("取件码：８-２-３４５６")?.code == "8-2-3456")
        let fullWidth = "📦 快递已到，货架号ａ－３－５６７８。"
        check("全角字母数字连字符", PickupCodeParser.parse(fullWidth)?.code == "A-3-5678")
        check("全角原文保留", PickupCodeParser.parse(fullWidth)?.rawText == fullWidth)
        check("引号柜码", PickupCodeParser.parse("丰巢柜取件请使用「１２３４５６」")?.code == "123456")
        check("字母货架码", PickupCodeParser.parse("快递已到，请凭a-3-5678取件")?.code == "A-3-5678")
        check("多行单条保留换行", PickupCodeParser.parse("【丰巢】\n开柜码567890")?.rawText == "【丰巢】\n开柜码567890")
        check("无抬头多条按顺序返回", PickupCodeParser.parseAll("取件码123456。取件码876543。").map(\.code) == ["123456", "876543"])
        for (text, expected) in [
            ("【菜鸟驿站】取件码为【051627】请及时取件", "051627"),
            ("【丰巢】开柜码：“２１３５９６”", "213596"),
            ("【取件码】ab1234", "AB1234"),
            ("您的快递已到，提货码 (A33B5)", "A33B5"),
            ("取件码：２０９９１３４５", "20991345"),
            ("【中通】请凭【552011】取件", "552011")
        ] {
            check("取件格式 \(text)", PickupCodeParser.parse(text)?.code == expected)
        }
        for text in ["快递客服热线400-123-4567", "取件码：138-0013-8000",
                     "取件码2026-11-18", "取件码ABC123456789ABCDEZZ",
                     "【快递助手】您的登录验证码为「234567」", "取件码9---9",
                     "", verification, "取件码13800138000", "取件码20261218", "运单号1234567890123"] {
            check("忽略非取件码 \(text)", PickupCodeParser.parseAll(text).isEmpty)
        }
        let branches = "【菜鸟驿站】您的中通快递已到东门菜鸟驿站，取件码123456。【菜鸟驿站】您的申通快递已到西门菜鸟驿站，取件码123456。"
        check("同品牌不同站", PickupCodeParser.parseAll(branches).map(\.station) == ["东门菜鸟驿站", "西门菜鸟驿站"])
        let multi = "【菜鸟驿站】您的包裹已到东门店，取件码为123456、234567，请及时领取。"
        check("并列取件码", PickupCodeParser.parseAll(multi).map(\.code) == ["123456", "234567"])
        check("共享站点", PickupCodeParser.parseAll(multi).map(\.station) == ["东门店", "东门店"])
        check("重复标签保留来源", PickupCodeParser.parseAll(first.dropLast() + "，取件码654321。").map(\.platform) == [.sms, .sms])
        check("混合抬头", PickupCodeParser.parseAll(first + "您的顺丰包裹已到东门妈妈驿站，取件码345678。" + second).map(\.station) == ["菜鸟驿站", "东门妈妈驿站", "多多驿站"])
        check("验证码在后", PickupCodeParser.parse("【快递服务】「123456」是您的登录验证码") == nil)
        check("长验证码文本", PickupCodeParser.parse("【快递服务】验证码为：本次登录操作请在三分钟内输入「123456」。") == nil)
        check("不存错配原文", PickupCodeParser.rawText(for:"111111", station:"", in:verification).isEmpty)
        check("不存混合验证码", PickupCodeParser.parse("取件码 111111，验证码 234567")?.rawText == "")
        check("数学减号", PickupCodeParser.parse("顺丰取件码为 8−2−3456，请凭码取件。")?.code == "8-2-3456")
        // build-132 实测：截图 OCR 在「取」字处换行，京东快递柜纯数字码漏识别。
        let screenshotOCR = """
        信息
        【菜鸟驿站】您的圆通包裹已到幸福路菜鸟驿站，
        取件码为6-1-1024，请凭码取件。
        【菜鸟驿站】您的中通包裹已到幸福路菜鸟驿站，
        取件码为6-2-2048，请凭码取件。
        【菜鸟驿站】您的韵达包裹已到幸福路菜鸟驿站，
        取件码为6-3-4096，请凭码取件。
        【京东快递】您的京东包裹已存入京东快递柜，取
        件码：246810，请凭码开柜。
        【多多驿站】您的极兔包裹已到达多多驿站（幸福
        路店），提货码：B-2-3456，请及时领取。
        【验证码】您的验证码为778899，5分钟内有效，
        请勿泄露。
        """
        for tail in ["778899是您的支付验证码", "2026年12月18日截止", "1234元", "1234号柜", "1234.50元"] {
            check("并列数字排除 \(tail)", PickupCodeParser.parseAll("取件码123456，" + tail).map(\.code) == ["123456"])
        }
        check("方括号网点优先", PickupCodeParser.parse("【菜鸟驿站】您的快递已到【幸福路菜鸟驿站】，取件码123456")?.station == "幸福路菜鸟驿站")
        check("分组柜码", PickupCodeParser.parse("【丰巢】取件码 18 23 56")?.code == "182356")
        check("断行货架号", PickupCodeParser.parse("取件码：8 - 2 -\n3456")?.code == "8-2-3456")
        check("分别为", PickupCodeParser.parseAll("取件码分别为123456和234567").map(\.code) == ["123456", "234567"])
        check("三行货架码", PickupCodeParser.parseAll("取件码\n6-1-1024\n6-2-2048\n6-3-4096").map(\.code) == ["6-1-1024", "6-2-2048", "6-3-4096"])
        check("三行柜码", PickupCodeParser.parseAll("取件码\n123456\n234567\n345678").map(\.code) == ["123456", "234567", "345678"])
        check("时间不拼到取件码后", PickupCodeParser.parse("取件码 123456 18:00前领取")?.code == "123456")
        let screenshotParsed = PickupCodeParser.parseAll(screenshotOCR)
        check("截图OCR六条识别五条", screenshotParsed.map(\.code) == ["6-1-1024", "6-2-2048", "6-3-4096", "246810", "B-2-3456"])
        check("截图OCR京东平台与快递柜", screenshotParsed.first { $0.code == "246810" }?.platform == .jd
              && screenshotParsed.first { $0.code == "246810" }?.station == "京东快递柜")
        check("截图OCR验证码不误报", !screenshotParsed.contains { $0.code == "778899" })
        check("OCR标签换行拆字", PickupCodeParser.parse("【京东快递】包裹已存入京东快递柜，取件\n码：246810，请凭码开柜。")?.code == "246810")
        check("OCR标签空格拆字", PickupCodeParser.parse("【京东快递】包裹已存入京东快递柜，取 件 码：246810，请凭码开柜。")?.station == "京东快递柜")
        // 全功能审计修复回归
        check("驿站抬头不抢真实平台", PickupCodeParser.parse("【菜鸟驿站】您的拼多多包裹已到，取件码123456")?.platform == .pinduoduo)
        check("京东驿站不抢淘宝", PickupCodeParser.parse("【京东驿站】您的淘宝包裹已到，取件码123456")?.platform == .taobao)
        check("菜鸟驿站不误判淘宝", PickupCodeParser.parse("【菜鸟驿站】您的中通包裹已到，取件码123456")?.platform == .sms)
        check("淘宝包裹菜鸟驿站仍判淘宝", PickupCodeParser.parse("【菜鸟驿站】您的淘宝包裹已到，取件码123456")?.platform == .taobao)
        check("品牌不作快递公司", PickupCodeParser.parse("【菜鸟驿站】取件码123456")?.carrier == "")
        check("OCR拆数字拼合", PickupCodeParser.parse("【京东快递】包裹已存入京东快递柜，取件码 123 456，请凭码开柜")?.code == "123456")
        check("OCR货架码拆行", PickupCodeParser.parse("快递已到，取件码6-1-\n1024")?.code == "6-1-1024")
        check("显式标签三位码", PickupCodeParser.parse("您的包裹已到，取件码123")?.code == "123")
        check("动态码不误报", PickupCodeParser.parse("【银行】您的动态码为123456，请勿透露") == nil)
        // 学习安卓版经验：柜号前缀/复合区域码/在途拦截/尾号拦截
        check("数字柜号前缀", PickupCodeParser.parse("【丰巢】取件码6号柜123456")?.code == "123456")
        check("中文柜号前缀", PickupCodeParser.parse("【丰巢】取件码四号柜 123456")?.code == "123456")
        check("复合区域码大件区", PickupCodeParser.parse("您的包裹已到驿站，取件码大件区-12")?.code == "大件区-12")
        check("复合区域码冷链", PickupCodeParser.parse("包裹已到自提点，提货码冷链-05")?.code == "冷链-05")
        check("复合区域码灯条", PickupCodeParser.parse("包裹已到驿站，自提码灯条A-15")?.code == "灯条A-15")
        check("在途提醒不误报", PickupCodeParser.parse("【中通】您的包裹正在派件，运单尾号1234，派件员电话13800000000") == nil)
        check("已发货不误报", PickupCodeParser.parse("您的订单已发货，货架号8-2-3456为仓库内部编号") == nil)
        check("尾号不作取件码", PickupCodeParser.parse("包裹已到驿站，请凭手机尾号8866取件，取件码123456")?.code == "123456")
        let block = """
        【菜鸟驿站】您的中通包裹已到，取件码6-1-1024。
        【多多驿站】您的极兔包裹已到达多多驿站，提货码B-2-3456。
        【丰巢】开柜码567890，24小时内免费。
        【京东快递】您的京东包裹已存入京东快递柜，取件码246810。
        """
        let blockParsed = PickupCodeParser.parseAll(block)
        check("整块四条码", blockParsed.map(\.code) == ["6-1-1024", "B-2-3456", "567890", "246810"])
        check("整块抬头驿站不丢", blockParsed.map(\.station) == ["菜鸟驿站", "多多驿站", "丰巢快递柜", "京东快递柜"])
        check("整块平台不丢", blockParsed.map(\.platform) == [.sms, .pinduoduo, .sms, .jd])
        let jdMixed = PickupCodeParser.parseAll("包裹JD552108已到京东派，另有包裹JD663209在途。验证码 731204 请勿泄露")
        check("京东已到保留在途剔除", jdMixed.map(\.code) == ["JD552108"])
        check("小卖部口语驿站", PickupCodeParser.parse("老板你的快递到了，放2号楼楼下小卖部了，凭 7-3-2210 来拿")?.station == "2号楼楼下小卖部")
        // 回归：站名标签/动词残留、正文网点名优先于抬头、快递柜品牌、分组码与 AI 规范化
        check("地址标签不进站名", PickupCodeParser.parse("【菜鸟驿站】取件码123456，地址：幸福路菜鸟驿站")?.station == "幸福路菜鸟驿站")
        check("取件地址标签剥离", PickupCodeParser.parse("取件地址：2号楼楼下小卖部，取件码 7-3-2210")?.station == "2号楼楼下小卖部")
        check("快件已存放至不残留", PickupCodeParser.parse("【丰巢】快件已存放至丰巢快递柜，取件码123456")?.station == "丰巢快递柜")
        check("已存放至网点名", PickupCodeParser.parse("已存放至幸福路菜鸟驿站，取件码123456")?.station == "幸福路菜鸟驿站")
        check("快递柜品牌作站名", PickupCodeParser.parse("您的中通包裹已到达近邻宝，取件码123456")?.station == "近邻宝")
        check("正文柜品牌优先抬头", PickupCodeParser.parse("【丰巢】您的包裹已到格格货栈，取件码 123456")?.station == "格格货栈")
        check("兔喜生活完整站名", PickupCodeParser.parse("【兔喜生活】您的包裹已到兔喜生活驿站，取件码123456")?.station == "兔喜生活驿站")
        check("喵站站名", PickupCodeParser.parse("【喵站】您的包裹已到喵站，取件码123456")?.station == "喵站")
        let grouped = [
            ("取件码 1234 5678", "12345678"),
            ("取件码 12 34 5678", "12345678"),
            ("取件码 A 1234", "A1234"),
            ("取件码 JD 552108", "JD552108"),
            ("取件码 1 2 3 4 5 6", "123456"),
            ("取件码：１ ２ ３ ４ ５ ６", "123456"),
            ("取件码 12 34 56 78", "12345678")
        ]
        for (text, code) in grouped {
            check("OCR 分组码 \(text)", PickupCodeParser.parse(text)?.code == code)
        }
        check("自提点冒号地址", PickupCodeParser.parse("【多多买菜】自提点：幸福路店，取件码：123456，请当日提货。")?.station == "幸福路店")
        check("柜品牌不作快递公司", PickupCodeParser.parse("【丰巢】您的丰巢包裹已到丰巢快递柜，取件码123456")?.carrier == "")
        check("菜鸟品牌不作快递公司", PickupCodeParser.parse("【菜鸟驿站】您的菜鸟包裹已到幸福路菜鸟驿站，取件码123456")?.carrier == "")
        check("网点营业时间不作站名", PickupCodeParser.parse("【菜鸟驿站】取件码123456，网点：营业时间9:00-21:00")?.station == "菜鸟驿站")
        check("至诚站名不剥字", PickupCodeParser.parse("包裹已到至诚菜鸟驿站，取件码123456")?.station == "至诚菜鸟驿站")
        check("营销驿站不压抬头", PickupCodeParser.parse("【菜鸟驿站】积分兑换驿站好礼，取件码123456")?.station == "菜鸟驿站")
        check("分组码不截断", PickupCodeParser.parse("取件码 1234 5678 9012")?.code != "12345678")
        check("标签连字符码", PickupCodeParser.parse("包裹已到驿站，取件码-123456")?.code == "123456")

        // build-190 模拟测试修复回归：崩溃/在途/催取合并/截止/柜名归一/站名/团购/繁体/平台
        check("分组码字母后缀不崩", PickupCodeParser.parse("取件码4-2-9910A")?.code == "4-2-9910A")
        check("分组码字母后缀带站", PickupCodeParser.parse("您的包裹已到南门菜鸟驿站，取件码8-2-3310B")?.code == "8-2-3310B")
        check("凭字母后缀码取件", PickupCodeParser.parse("凭8-2-3310A取件")?.code == "8-2-3310A")
        check("在途带标签拦截京东", PickupCodeParser.parseAll("京东包裹派送中预计今天送达取件码JD663209").isEmpty)
        check("在途带标签拦截驿站", PickupCodeParser.parseAll("中通包裹在途预计明天到达南门菜鸟驿站取件码4-2-9910").isEmpty)
        check("运输中带标签拦截", PickupCodeParser.parseAll("菜鸟包裹运输中取件码4-2-9910").isEmpty)
        check("正在派件带标签拦截", PickupCodeParser.parseAll("京东快递员正在派件取件码JD552108").isEmpty)
        let urged = PickupCodeParser.parseAll("您的包裹已到南门菜鸟驿站，取件码5-3-9021\n滞留提醒：取件码5-3-9021免费保管至明天18:00，请尽快取件")
        check("催取无站名合并", urged.count == 1 && urged.first?.station == "南门菜鸟驿站" && urged.first?.freeUntil != nil)
        let urgedFirst = PickupCodeParser.parseAll("滞留提醒取件码5-3-9021免费保管至明天18:00\n您的包裹已到南门菜鸟驿站，取件码5-3-9021")
        check("催取在前合并无滞留站名", urgedFirst.count == 1 && urgedFirst.first?.station == "南门菜鸟驿站" && urgedFirst.first?.freeUntil != nil)
        check("请于明晚前截止", PickupCodeParser.parse("包裹已到西门驿站，取件码K-3-2741，请于明晚8点半前取件")?.freeUntil != nil)
        let returnDay = Calendar.current.date(byAdding: .day, value: 2, to: Date())!
        let returnParts = Calendar.current.dateComponents([.month, .day], from: returnDay)
        check("退回日期截止", PickupCodeParser.parse(
            "包裹已到西门驿站，取件码K-3-2741，\(returnParts.month!)月\(returnParts.day!)日前未取将退回")?.freeUntil != nil)
        check("48小时后收费截止", PickupCodeParser.parse("包裹已放入丰巢快递柜，取件码882310，48小时后开始收费")?.freeUntil != nil)
        check("免费保管相对时长不猜", PickupCodeParser.parse("包裹已放入丰巢快递柜，取件码882310，免费保管24小时")?.freeUntil == nil)
        check("丰巢柜归一", PickupCodeParser.parse("您的包裹已放入丰巢柜，取件码882310")?.station == "丰巢快递柜")
        check("丰巢智能柜归一", PickupCodeParser.parse("您的包裹已放入丰巢智能柜，取件码882311")?.station == "丰巢快递柜")
        check("小区门口丰巢归一", PickupCodeParser.parse("您的包裹已放入小区门口丰巢柜，取件码882313")?.station == "丰巢快递柜")
        check("东门丰巢保留位置", PickupCodeParser.parse("您的包裹已放入东门丰巢柜，取件码882314")?.station == "东门丰巢快递柜")
        check("京东柜归一", PickupCodeParser.parse("您的包裹已放入京东柜，取件码663211")?.station == "京东快递柜")
        check("学校快递服务中心站名", PickupCodeParser.parse("您的包裹已到学校快递服务中心，取件码663210")?.station == "学校快递服务中心")
        check("大学城快递站站名", PickupCodeParser.parse("您的包裹已到大学城快递站，取件码663210")?.station == "大学城快递站")
        check("物业前台站名", PickupCodeParser.parse("您的包裹已到物业前台，取件码663210")?.station == "物业前台")
        check("公司前台站名", PickupCodeParser.parse("您的包裹已到公司前台，取件码663210")?.station == "公司前台")
        check("门卫室站名", PickupCodeParser.parse("您的包裹已到门卫室，取件码663210")?.station == "门卫室")
        check("保安亭站名", PickupCodeParser.parse("您的包裹已到保安亭，取件码663210")?.station == "保安亭")
        check("物业办公室口语码是", PickupCodeParser.parse("包裹放物业办公室了，码是663210")?.station == "物业办公室")
        check("验证码是仍拦截", PickupCodeParser.parseAll("您的验证码是663210，请勿泄露").isEmpty)
        check("多多买菜站名不带商品已到", PickupCodeParser.parse("多多买菜商品已到自提点，取货码882310")?.station == "自提点")
        check("美团优选站名不带商品已到", PickupCodeParser.parse("美团优选商品已到自提点，提货码882310")?.station == "自提点")
        check("团购位置自提点", PickupCodeParser.parse("多多买菜商品已到幸福路自提点，取货码882310")?.station == "幸福路自提点")
        check("繁体菜鸟驿站", PickupCodeParser.parse("您的包裹已到南門菜鳥驛站，取件碼4-2-9910")?.station == "南门菜鸟驿站")
        check("极兔菜鸟驿站平台短信", PickupCodeParser.parse("【菜鸟驿站】极兔包裹已到达，取件码4-2-9910")?.platform == .sms)
        // build-194 实机串行回归：行尾裸「取件」不是标签续行，7 行整块不得串站/串快递
        let batch194 = PickupCodeParser.parseAll("""
        您的包裹已到南门菜鸟驿站，取件码4-2-9910A，请及时取件
        京东包裹派送中预计今天送达取件码JD663209
        您的包裹已到西门驿站，取件码K-3-2741，请于明晚8点半前取件
        您的包裹已放入小区门口丰巢柜，取件码882310，48小时后开始收费
        包裹放物业办公室了，码是663210
        多多买菜商品已到幸福路自提点，取货码882311
        您的包裹已到南門菜鳥驛站，取件碼8-2-3310B
        """)
        check("整块7行进6件在途不进", batch194.map(\.code) == ["4-2-9910A", "K-3-2741", "882310", "663210", "882311", "8-2-3310B"])
        check("整块首件无京东串扰", batch194.first?.station == "南门菜鸟驿站" && batch194.first?.carrier.isEmpty == true && batch194.first?.platform != .jd)
        check("整块西门驿站不串丰巢", batch194.first { $0.code == "K-3-2741" }?.station == "西门驿站")
        check("整块西门截止明晚", batch194.first { $0.code == "K-3-2741" }?.freeUntil != nil)
        check("整块丰巢柜站名不丢", batch194.first { $0.code == "882310" }?.station == "丰巢快递柜")
        check("整块丰巢48小时截止", batch194.first { $0.code == "882310" }?.freeUntil != nil)
        check("整块物业办公室", batch194.first { $0.code == "663210" }?.station == "物业办公室")
        check("整块幸福路自提点", batch194.first { $0.code == "882311" }?.station == "幸福路自提点")
        check("整块繁体南门菜鸟", batch194.first { $0.code == "8-2-3310B" }?.station == "南门菜鸟驿站")
        // 柜号显示：各种写法提取并归一为「N号柜」（格/机保留原字）
        for (text, locker) in [
            ("您的包裹已存入东门丰巢快递柜1号柜，取件码123456", "1号柜"),
            ("您的包裹已到自助取件柜，2号自助柜，取件码123456", "2号柜"),
            ("您的包裹已到自助取件柜，柜号3，取件码123456", "3号柜"),
            ("您的包裹已到自助取件柜，柜号：3，取件码123456", "3号柜"),
            ("您的包裹已到自助取件柜，四号柜，取件码123456", "4号柜"),
            ("您的包裹已到自助取件柜，6号格，取件码123456", "6号格"),
            ("您的包裹已到自助取件柜，3号机，取件码123456", "3号机"),
            ("您的包裹已到自助取件柜，十二号柜，取件码123456", "12号柜"),
            ("您的包裹已到自助取件柜，两号柜，取件码123456", "2号柜"),
            ("【丰巢】取件码6号柜123456", "6号柜"),
            ("【丰巢】取件码四号柜 123456", "4号柜"),
            ("【丰巢】取件码2号自助柜123456", "2号柜"),
            ("【丰巢】取件码柜号3：123456", "3号柜"),
            ("您的包裹已到东门菜鸟驿站，取件码123456", "")
        ] {
            let parsed = PickupCodeParser.parse(text)
            check("柜号提取 \(text)", parsed?.code == "123456" && parsed?.locker == locker)
        }
        check("柜台不是柜号", PickupCodeParser.parse("您的包裹已到东门菜鸟驿站1号柜台，取件码123456")?.locker == "")
        check("号楼不是柜号", PickupCodeParser.parse("您的包裹已到幸福路3号楼菜鸟驿站，取件码123456")?.locker == "")
        // 室内/室外柜号（2026-12-29 用户弹土反馈）：显示带室内外区分，
        // 地址前缀不吞进柜号，驿站名剥掉柜号段保留品牌。
        let indoor = PickupCodeParser.parse("【兔喜生活】请凭321704至春天大道2号室内兔喜快递柜取件，免费存48小时，超时收0.50元")
        check("2号室内兔喜快递柜", indoor?.code == "321704" && indoor?.locker == "2号室内柜"
              && indoor?.station == "春天大道兔喜快递柜")
        for (text, locker) in [
            ("请凭111111至春天大道2号室内快递柜取件", "2号室内柜"),
            ("请凭111111至3号室外快递柜取件", "3号室外柜"),
            ("请凭111111至室内2号柜取件", "2号室内柜"),
            ("请凭111111至室外1号自助柜取件", "1号室外柜"),
            ("请凭111111至2号室内柜取件", "2号室内柜"),
            ("请凭111111至阳光小区二号室内柜取件", "2号室内柜"),
            ("请凭111111至室内柜号2取件", "2号室内柜"),
            ("请凭111111至室外快递柜2号取件", "2号室外柜")
        ] {
            check("室内外柜号 \(text)", PickupCodeParser.parse(text)?.locker == locker)
        }
        check("小区室内柜驿站", PickupCodeParser.parse("请凭111111至阳光小区二号室内柜取件")?.station == "阳光小区")
        // 防误伤：号楼/号门/门牌号不是柜号
        for text in [
            "请凭111111至春天大道2号楼取件",
            "请凭111111至春天大道2号门取件",
            "请凭111111至春天大道2号楼室内快递柜取件",
            "请凭111111至春天大道2号，室内快递柜取件"
        ] {
            check("门牌不是柜号 \(text)", PickupCodeParser.parse(text)?.locker == "")
        }
        // 同码同站室内2号与室外2号是两件，不合并
        let indoorOutdoor = PickupCodeParser.parseAll(
            "兔喜生活：请凭321704至春天大道2号室内兔喜快递柜取件\n兔喜生活：请凭321704至春天大道2号室外兔喜快递柜取件")
        check("同码室内外保留两件", indoorOutdoor.count == 2
              && indoorOutdoor.map(\.locker) == ["2号室内柜", "2号室外柜"]
              && Set(indoorOutdoor.map(\.station)).count == 1)
        // 同码同站不同柜保留两件，同柜仍去重，一边无柜号合并并补柜号
        let twoLockers = PickupCodeParser.parseAll(
            "您的包裹已存入东门丰巢快递柜1号柜，取件码123456。您的包裹已存入东门丰巢快递柜2号柜，取件码123456。")
        check("同码同站不同柜保留两件", twoLockers.count == 2 && twoLockers.map(\.locker) == ["1号柜", "2号柜"])
        let sameLocker = PickupCodeParser.parseAll(
            "您的包裹已存入东门丰巢快递柜1号柜，取件码123456。您的包裹已存入东门丰巢快递柜1号柜，取件码123456。")
        check("同码同站同柜去重", sameLocker.count == 1 && sameLocker.first?.locker == "1号柜")
        let urgedLocker = PickupCodeParser.parseAll(
            "您的包裹已存入东门丰巢快递柜，取件码123456\n滞留提醒：取件码123456在2号柜，免费保管至明天18:00")
        check("催取补柜号合并", urgedLocker.count == 1 && urgedLocker.first?.locker == "2号柜"
              && urgedLocker.first?.freeUntil != nil)
        check("柜号不同判不同包裹",
              ParsedPickup(code: "123456", station: "东门", locker: "1号柜")
                  .differentParcel(carrier: "", note: "", locker: "2号柜"))
        check("一边无柜号不判不同包裹",
              !ParsedPickup(code: "123456", station: "东门", locker: "1号柜")
                  .differentParcel(carrier: "", note: "", locker: ""))
        // 极兔「凭X取货」模板（2026-12-29 Chris 实测）：无取件码标签、
        // 地点无驿站后缀、品牌头【极兔速递】，码与地点都要认出。
        let jitu = PickupCodeParser.parse("【极兔速递】包裹已到创业中等学院，凭28-6-2003取货")
        check("极兔凭码取货", jitu?.code == "28-6-2003" && jitu?.station == "创业中等学院"
              && jitu?.carrier == "极兔")
        check("凭X取货无上下文", PickupCodeParser.parse("凭28-6-2003取货")?.code == "28-6-2003")
        check("凭码X取货", PickupCodeParser.parse("包裹已到阳光小区，凭码5-3-9021取货")?.station == "阳光小区")
        check("凭取件码X取货", PickupCodeParser.parse("包裹已到创业中等学院，凭取件码28-6-2003取货")?.code == "28-6-2003")
        for (text, station) in [
            ("【中通快递】包裹已到阳光小区，凭5-3-9021取货", "阳光小区"),
            ("【圆通速递】包裹已到幸福社区，凭8-2-3310取货", "幸福社区"),
            ("【韵达快递】包裹已到城南中学，凭3-1-7788取货", "城南中学"),
            ("【申通快递】包裹已到青年公寓，凭6-4-1209取货", "青年公寓"),
            ("【顺丰速运】包裹已到科技园区，凭2-5-6641取货", "科技园区"),
            ("【京东快递】包裹已到市第一医院，凭7-3-2210取货", "市第一医院"),
            ("包裹已到阳光小区菜鸟驿站，凭5-3-9021取货", "阳光小区菜鸟驿站")
        ] {
            let parsed = PickupCodeParser.parse(text)
            check("品牌头已到地点凭码取货 \(text)", parsed?.station == station && !(parsed?.code.isEmpty ?? true))
        }
        // 防误伤：日期/电话/运单号/在途/营销不导入
        check("日期不误报", PickupCodeParser.parseAll("会议定于2026-12-29举行，请凭通知取货").isEmpty)
        check("电话不误报", PickupCodeParser.parseAll("【极兔速递】客服电话13812345678，包裹问题请咨询").isEmpty)
        check("运单号不误报", PickupCodeParser.parseAll("【极兔速递】运单号JT1234567890123已揽收").isEmpty)
        check("在途不误报", PickupCodeParser.parseAll("【极兔速递】您的包裹正在派送中，预计今天送达").isEmpty)
        CustomRules.blocklist = ["抽奖"]
        check("营销不误报", PickupCodeParser.parseAll(
            "【极兔速递】抽奖活动开启，凭28-6-2003取货赢好礼", rules: CustomRules()).isEmpty)
        check("极兔正规短信营销尾巴不误杀", PickupCodeParser.parseAll(
            "【极兔速递】包裹已到创业中等学院，凭28-6-2003取货，抽奖赢好礼",
            rules: CustomRules()).first?.code == "28-6-2003")
        CustomRules.blocklist = []
        print("\(checks - failures)/\(checks) 项检查通过")
        if failures > 0 { exit(1) }
    }
}
