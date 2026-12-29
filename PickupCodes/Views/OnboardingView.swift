import SwiftUI
import UIKit

/// 首次启动配置引导：5 步配置 + 识别增强页（同步规则/AI 兜底）
/// + 最后一页详细图片教程，可跳过。
/// 跳过/完成后写 UserDefaults 标记，之后可在自动识别页/关于页「配置教程」重开。
enum Onboarding {
    static let seenKey = "onboardingSeenV1"
    static var hasSeen: Bool { UserDefaults.standard.bool(forKey: seenKey) }
    static func markSeen() { UserDefaults.standard.set(true, forKey: seenKey) }
}

private struct OnboardStep: Identifiable {
    let id: Int
    let title: String
    let detail: String
    /// 是否有对应系统界面的真实截图；iOS 16/17 版没有截图，用文字示意卡代替，
    /// 不要拿新版截图冒充旧版界面。
    var showsImage = true
    /// 无截图时的示意卡：图标 + 要点按的路径。
    var symbol = "hand.tap"
    var tapPath = ""
    var image: String { "onboard-step\(id)" }
}

/// iOS 16/17 的快捷指令自动化界面与 iOS 18+ 不同（个人自动化流程、
/// 变量叫「快捷指令输入」、开关是「运行前询问」），教程按系统版本分支。
/// iOS 16 核对结论：变量名「快捷指令输入」、开关「运行前询问 / 运行时通知」
/// 与 17 版一致，未查到 16 独有文案差异，故 16/17 共用同一套步骤；
/// 个别 17 界面把运行方式显示为「立即运行」，文案里一并注明。
private var usesLegacyShortcutsGuide: Bool {
    ProcessInfo.processInfo.operatingSystemVersion.majorVersion < 18
}

private let onboardSteps: [OnboardStep] = [
    OnboardStep(id: 1, title: "第 1 步 · 新建自动化",
                detail: "打开「快捷指令」App →「自动化」→ 右上角 +，搜索并选择「信息」。"),
    OnboardStep(id: 2, title: "第 2 步 · 设置触发条件",
                detail: "信息包含填「取件」，再加一个包含条件「取货」（极兔等「凭码取货」短信没有「取件」二字，只填取件会漏）；运行方式选「立即运行」，并关掉「运行时通知」，避免每次弹通知。"),
    OnboardStep(id: 3, title: "第 3 步 · 确认信息变量",
                detail: "确认条件为「信息 包含 信息关键词」，变量选「信息」（整条短信内容），不要选发件人。"),
    OnboardStep(id: 4, title: "第 4 步 · 添加「导入取件码」动作",
                detail: "点「添加操作」，搜索「导入取件码」，选择取件通的「导入取件码」动作。这个动作在后台解析入库，不打开 App，锁屏时也能自动导入。"),
    OnboardStep(id: 5, title: "第 5 步 · 传入短信并保存",
                detail: "点动作里的参数，选「输入快捷指令的信息」（即收到的整条短信），保存完成。不用 URL 编码、不用打开链接；之后取件短信一到就会自动导入取件通，锁屏也不受影响。已经配过旧版的，把「URL 编码、文本、打开 URL」三步删掉换成这两步即可。"),
]

/// iOS 16/17 版步骤（无真实截图，一步一页文字示意卡）。
private let legacyOnboardSteps: [OnboardStep] = [
    OnboardStep(id: 1, title: "第 1 步 · 新建个人自动化",
                detail: "打开「快捷指令」App → 底部「自动化」→ 右上角 + →「创建个人自动化」→ 选择「信息」。",
                showsImage: false, symbol: "bolt.fill",
                tapPath: "快捷指令 → 自动化 → + → 创建个人自动化 → 信息"),
    OnboardStep(id: 2, title: "第 2 步 · 设置触发条件",
                detail: "「发件人」留空，不要选；「信息包含」填「取件」，然后点「下一步」。配完再按同样步骤建一条、触发词换成「取货」——极兔等「凭码取货」短信没有「取件」二字，只建一条会漏。",
                showsImage: false, symbol: "message.fill",
                tapPath: "发件人留空 → 信息包含填「取件」→ 下一步"),
    OnboardStep(id: 3, title: "第 3 步 · 添加「导入取件码」动作",
                detail: "点「添加操作」，搜索「导入」，选择取件通的「导入取件码」动作（注意别选菜鸟的，看清是取件通）。这个动作在后台解析入库，不打开 App，锁屏时也能自动导入。",
                showsImage: false, symbol: "square.and.arrow.down.fill",
                tapPath: "添加操作 → 搜索「导入」→ 取件通「导入取件码」"),
    OnboardStep(id: 4, title: "第 4 步 · 传入短信",
                detail: "点动作里的参数 →「选择变量」→ 选「快捷指令输入」（即收到的整条短信），然后点「下一步」。不用 URL 编码、不用打开链接。",
                showsImage: false, symbol: "text.bubble.fill",
                tapPath: "点参数 → 选择变量 → 快捷指令输入 → 下一步"),
    OnboardStep(id: 5, title: "第 5 步 · 关询问与通知，完成",
                detail: "关掉「运行前询问」（如果这一页显示的是「立即运行」，就选「立即运行」），再关掉「运行时通知」，点「完成」。自测一下：让人发一条含取件码的短信，锁屏等一会儿，再打开取件通看是否已自动入库。已经配过旧版的，把「URL 编码、文本、打开 URL」三步删掉换成第 3、4 步即可。",
                showsImage: false, symbol: "checkmark.circle.fill",
                tapPath: "关「运行前询问」→ 关「运行时通知」→ 完成"),
]

struct OnboardingView: View {
    /// 完成/跳过时回调（由呈现方关闭并标记已看）
    var onFinish: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var page = 0
    @State private var rulesSyncMessage = ""
    @State private var showingAISettings = false
    @AppStorage(AIParser.freeProxyEnabledKey) private var freeProxyEnabled = false
    private var steps: [OnboardStep] {
        usesLegacyShortcutsGuide ? legacyOnboardSteps : onboardSteps
    }
    private var totalPages: Int { steps.count + 2 } // 5 步 + 识别增强页 + 图片教程页

    var body: some View {
        ZStack {
            AppBackground()
            VStack(spacing: 0) {
                header
                TabView(selection: $page) {
                    ForEach(steps) { step in
                        stepPage(step).tag(step.id - 1)
                    }
                    enhancePage.tag(steps.count)
                    tutorialPage.tag(steps.count + 1)
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .animation(reduceMotion ? nil : .pickupSpring, value: page)
                footer
            }
        }
        .sheet(isPresented: $showingAISettings) {
            NavigationStack {
                AISettingsView()
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("完成") { showingAISettings = false }
                        }
                    }
            }
        }
    }

    private var header: some View {
        HStack {
            Text("短信自动导入配置")
                .font(.headline)
            Spacer()
            if page < totalPages - 1 {
                Button("跳过") { finish() }
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 16)
        .padding(.bottom, 8)
    }

    private var footer: some View {
        VStack(spacing: 14) {
            HStack(spacing: 7) {
                ForEach(0..<totalPages, id: \.self) { i in
                    Capsule()
                        .fill(i == page ? AppPalette.accent
                              : AppPalette.accent.opacity(0.25))
                        .frame(width: i == page ? 22 : 7, height: 7)
                }
            }
            .animation(reduceMotion ? nil : .pickupSpring, value: page)

            Button {
                if page < totalPages - 1 {
                    if reduceMotion { page += 1 } else { withAnimation(.pickupSpring) { page += 1 } }
                } else {
                    finish()
                }
            } label: {
                Text(page == steps.count ? (usesLegacyShortcutsGuide ? "查看完整教程" : "查看图片教程")
                     : page == totalPages - 1 ? "开始使用" : "下一步")
                    .font(.body.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .glassButton(prominent: true, tint: AppPalette.accent)

            if page == totalPages - 1 {
                Text("没配好也没关系，之后可在「自动识别」或「关于」页点「配置教程」重新查看。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 10)
        .padding(.bottom, 20)
    }

    private func stepPage(_ step: OnboardStep) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(step.title)
                    .font(.title2.weight(.bold))
                Text(step.detail)
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .lineSpacing(4)
                stepImage(step)
                if step.id == 1 {
                    Text("配置一次即可：以后取件短信一到，取件码会自动出现在取件通里。不想现在配，点右上角「跳过」，之后自行配置。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineSpacing(4)
                }
            }
            .padding(20)
        }
    }

    /// 识别增强页：同步通用识别规则 + AI 兜底提醒，均可跳过不强制。
    /// 老用户不自动弹本引导（已看标记），重开教程时同步也是幂等更新。
    private var enhancePage: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("识别增强（可选）")
                    .font(.title2.weight(.bold))
                Text(usesLegacyShortcutsGuide ? "两项都能让识别更准，不想现在弄直接点「查看完整教程」或右上角「跳过」，之后在「关于」页也能设置。" : "两项都能让识别更准，不想现在弄直接点「查看图片教程」或右上角「跳过」，之后在「关于」页也能设置。")
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .lineSpacing(4)

                VStack(alignment: .leading, spacing: 10) {
                    Label("同步识别规则", systemImage: "list.bullet.rectangle")
                        .font(.headline)
                    Text("一键同步最新通用规则包：\(CustomRules.presetRules.count) 条驿站/平台归类规则 + \(CustomRules.presetBlocklist.count) 个营销屏蔽词，常见驿站和平台自动归类，营销短信不误报。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineSpacing(4)
                    Button {
                        let installed = CustomRules.importPreset()
                        rulesSyncMessage = "已同步 \(installed.rules) 条通用规则和 \(installed.blocked) 个屏蔽词"
                    } label: {
                        Text(rulesSyncMessage.isEmpty ? "一键同步" : "已同步，再点可重新同步")
                            .font(.body.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 4)
                    }
                    .glassButton(prominent: rulesSyncMessage.isEmpty, tint: AppPalette.accent)
                    if !rulesSyncMessage.isEmpty {
                        Label(rulesSyncMessage, systemImage: "checkmark.circle.fill")
                            .font(.callout)
                            .foregroundStyle(.green)
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .glassCard()

                VStack(alignment: .leading, spacing: 10) {
                    Label("AI 兜底", systemImage: "sparkles")
                        .font(.headline)
                    Text("本地规则识别不了的短信，可开 AI 增强解析兜底：设备支持时用本机 AI（数据不出手机）；不支持可配云端 DeepSeek 自备 Key，或开启免费体验（默认关）。当前本机 AI：\(AIParser.onDeviceStatusText)。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineSpacing(4)
                    Toggle("免费体验 AI 解析", isOn: $freeProxyEnabled)
                        .disabled(!AIParser.freeProxyConfigured)
                    if !AIParser.freeProxyConfigured {
                        Text("免费体验即将上线：服务部署中，暂不可开启。")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Text("隐私：云端与免费体验都只发送脱敏后的短信片段（验证码、电话、详细住址会先遮掉）；免费体验经开发者服务器转发第三方 AI 服务，服务器不存短信。Key 只存本机钥匙串，不随备份导出。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineSpacing(4)
                    Button {
                        showingAISettings = true
                    } label: {
                        Text("去设置 AI 兜底")
                            .font(.body.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 4)
                    }
                    .glassButton(tint: AppPalette.accent)
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .glassCard()
            }
            .padding(20)
        }
    }

    /// 最后一页：详细图片教程，5 张图纵向滚动 + 每步说明
    private var tutorialPage: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text(usesLegacyShortcutsGuide ? "完整教程" : "图片教程")
                    .font(.title2.weight(.bold))
                Text(usesLegacyShortcutsGuide
                     ? "照着下面 5 步一步步配，约 1 分钟。记得关掉「运行前询问」（或选「立即运行」）并关掉「运行时通知」；配好后锁屏时也能自动导入。"
                     : "照着下面 5 步一步步配，约 1 分钟。记得选「立即运行」并关掉「运行时通知」；配好后锁屏时也能自动导入。")
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .lineSpacing(4)
                ForEach(steps) { step in
                    VStack(alignment: .leading, spacing: 10) {
                        Text(step.title)
                            .font(.headline)
                        Text(step.detail)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineSpacing(4)
                        stepImage(step)
                    }
                }
            }
            .padding(20)
        }
    }

    /// iOS 16/17 无真实截图时的文字示意卡：图标 + 点按路径，照着点即可。
    private func legacySchematic(_ step: OnboardStep) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Image(systemName: step.symbol)
                .font(.title)
                .foregroundStyle(AppPalette.accent)
            Text(step.tapPath)
                .font(.headline)
                .lineSpacing(4)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .glassCard(cornerRadius: 18)
        .accessibilityLabel(step.tapPath)
    }

    @ViewBuilder
    private func stepImage(_ step: OnboardStep) -> some View {
        if !step.showsImage {
            legacySchematic(step)
        } else if let uiImage = OnboardingStepImages.image(forStep: step.id) {
        // 第 4、5 步为 Chris 2026-12-18 提供的真实截图（内嵌数据，见文件末尾）；
        // 第 1–3 步为资产目录截图。统一圆角 + 细边框，深色模式下不刺眼。
            Image(uiImage: uiImage)
                .resizable()
                .scaledToFit()
                .frame(maxWidth: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                )
                .accessibilityLabel(step.title)
        } else {
            Image(step.image)
                .resizable()
                .scaledToFit()
                .frame(maxWidth: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                )
                .accessibilityLabel(step.title)
        }
    }

    private func finish() {
        Onboarding.markSeen()
        onFinish()
    }
}

/// 第 4、5 步真实截图（Chris 2026-12-18 提供，宽 900px JPEG）。
/// 以 base64 内嵌是因为当前推送通道只能传 UTF-8 文本、传不了二进制资产；
/// 旧的 onboard-step4/5 资产（URL 编码截图）已删除，不再打包。
private enum OnboardingStepImages {
    static func image(forStep id: Int) -> UIImage? {
        switch id {
        case 4: return fourth
        case 5: return fifth
        default: return nil
        }
    }

    // 引导页翻页和长图总览共享解码结果，避免每次 SwiftUI 刷新重复创建图片。
    private static let fourth = decode(step4)
    private static let fifth = decode(step5)

    private static func decode(_ text: String) -> UIImage? {
        guard let data = Data(base64Encoded: text, options: .ignoreUnknownCharacters) else { return nil }
        return UIImage(data: data)
    }

    private static let step4 = """
    /9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAcFBQYFBAcGBgYIBwcICxILCwoKCxYPEA0SGhYbGhkWGRgcICgiHB4mHhgZIzAkJior
    LS4tGyIyNTEsNSgsLSz/2wBDAQcICAsJCxULCxUsHRkdLCwsLCwsLCwsLCwsLCwsLCwsLCwsLCwsLCwsLCwsLCwsLCwsLCwsLCws
    LCwsLCwsLCz/wAARCAGJA4QDASIAAhEBAxEB/8QAHAABAAIDAQEBAAAAAAAAAAAAAAEEAwUGAgcI/8QAVRAAAQMDAQYEAwQFBQ0F
    BgcAAAECAwQFEQYSFCExUpEHE0FRYXGhIjJTgRUzQrHRI2JywfAIFhckNEN0gpKTorLhN1VzddIlJic1NlZXY2SUwsPx/8QAGgEB
    AQADAQEAAAAAAAAAAAAAAAECAwQFBv/EADURAQACAgEDAgIIBgICAwAAAAABAgMRBBIhMUFRBXETMmGBobHR8BQiQpHB4TNisvGC
    otL/2gAMAwEAAhEDEQA/APpFWuauVf56/vMCqZKhc1Mv9Nf3mFVMgyeFcquaxjHSSPXZYxiZc5fZECq5z2RxsWSWR2yxjebl9jsL
    HY2WyPz5lSWtkTD3pyYnS34fH1Aq2jTLYVZU3HZmnTCtiTiyL/1L8eXsdCAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
    AAAAAAAAAAAAAAABUuNM+pp0bH95q5x7mq/RtX+CvdDoCQOe/RtX+CvdP4j9G1f4K90/idDkZA579G1f4K90/iP0bV/gr3T+J0OR
    kDnv0bV/gr3T+I/RtX+CvdP4nQ5GQOe/RtX+CvdP4j9G1f4K90/idDkZA579G1f4K90/iP0bV/gr3T+J0ORkDnv0bV/gr3T+I/Rt
    X+CvdP4nQ5GQOe/RtX+CvdP4mWmttTvDHPZsNaqKq5Q3hAEkAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
    AAAArV9vpblT+TVRI9vNqpwc1fdF9FLIA4O52uos8qec5ZqZy4ZOiYwvs5PRfjyUrIp9DliZNE6KVjXxvTZc1yZRU9lOIvFofZpk
    cxXPoZFwxyrlYl6V+Hsv5KBVRT0imNFPSKBu7S/FG5P56/uQGG2vxTO/p/1IANZMuZn/ANJf3mCR7Y2Oe5URrUyqmSVf5R/zX95c
    sNuS53bakbmmpFR70Xk9/Nrfy5r+QG501Zlpo/0hVsxVSt+wxf8ANMX0/pL69jfkkAAAAAIc5GplVREAkFd1W1PutV3xPC1b15Na
    gFsFLepfdOxG8y9X0AvElDeZer6DeZev6IBfBQ3mXr+iDeZev6IBfBQ3mXr+iDeZev6IBfBQ3mXr+iDeZev6IBfBQ3mXr+iDeZev
    6IBfBQ3mXr+iDeZev6IBfBQ3mXr+iDeZev6IBfBQ3mXr+iDeZev6IBfBQ3mXr+iDeZev6IBfBQ3mXr+iDeZev6IBfBQ3mXr+iDeZ
    ev6IBfBQ3mXr+iDeZev6IBfBQ3mXr+iDeZev6IBfBQ3mXr+iDeZev6IBfBQ3mXr+iDeZev6IBfBQ3mXr+iDeZev6IBfBQ3mXr+iD
    eZev6IBfBQ3mXr+iDeZev6IBfBQ3mXr+iDeZev6IBfBQ3mXr+iDeZev6IBfBQ3mXr+iDeZev6IBfBQ3mXr+iDeZev6IBfBQ3mXr+
    iDeZev6IBfBQ3mXr+iDeZev6IBfBQ3mXr+iDeZev6IBfBQ3mXr+iDeZev6IBfBQ3mXr+iDeZev6IBfBQ3mXr+iDeZev6IBfBQ3mX
    r+iDeZev6IBfBQ3mXr+iDeZev6IBfBQ3mXr+iDeZev6IBfBQ3mXr+iDeZev6IBfBQ3mXr+iDeZev6IBfBQ3mXr+iDeZev6IBfBQ3
    mXr+iDeZev6IBfBQ3mXr+iDeZev6IBfBQ3mXr+iDeZev6IBfBQ3mXr+iDeZev6AXgUd5l6voSlVKnqnYC6Co2scnNqL8uBmZUxvX
    Crsr8QMoAAAAAAAABDnI1MqqInxAkkrPq2p9xM/FTEtVIq8FRPkgF0FHeZer6HttW9PvNRfoBbBjjqGSLjOF9lMgAAADHUU8VVTy
    QTxpJFI3Zc1eSoZAB8/r6GW03B1JI5XsVNuGRf22fH4pyX8l9TEinZ321/pW2ujZhKiNfMgcvo5PT5LyX5nERSeZGjsK1V5tXmi+
    qL8gNpQuxA7+l/UgMNK7ES/MAUp5UiZJI7ijcrhPU7ew29bbZ4YX/rnJ5ky+73cV7cvyOQt1MldfKKmVMsWTzZE/ms+1+/ZPoPMC
    AAAAIe5GMVy8kA8yypE33VeSFF8jpHZcoe9XvVy81PJAAAAAAAAAAAAAAAAAACqiIqquEQADyyRkrdpjkc33Q9AAAAAAAAAAAAAA
    AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAABlindGuObfYutcjmo5Fyimt
    MtPL5b8L91Si8AAABDnIxquXkgHmWVIm5Xiq8kKMkjpHZcv5ewkesj1cp5AAAgAAAWIKlW/ZfxT39iuANmCtSy/5tV+RZKAAAHEa
    ho9xvzntTENYnmt9kenB6fnwX81O3NFq+m82x7yiZfRyJLy/Z+676Ln8gObhdhi/MGJrsIANxo+HzLrW1C/5mJkKfNyq5fojTrjn
    tGRYtVTMv+eqX4+TURv9SnQgAAAKtW/i1ifNS0UJ12p3r8cAYwAQQqo1FVVRERMqqrhEPk168cN4vUln0PYKjUtVGuHTM2vKT4tR
    qZVPiuE9i/493+psfhjJDSOcyW6Tto9tvNGKiucn5o3HyU6bQOkaHRekKO20kTEldG2SpmRMOmkVMqqr7JyRPREA+er40aq05NG/
    W2hKm30Ui43inR6bP5Oyi/LaQ+sWW927UVngulqqmVVHUNyyRv1RU5oqeqLyLNXR01fRTUdXBHUU07VZJFI3LXtXmiofGvCxj9Ge
    MWqNCRSvktuxvdM1y52MI1yfnsPRF99lAPtYAAc1ORq/FXRFDWzUlTqKlinge6ORio/LXIuFTl7ode37yfND846Wi1DNq/Wf6E0f
    ZtRMS6P8x9fs7US7T8I3KpwX+oD6z/hf0D/9z0n+y/8A9JtbBrjTeqauWmsl3grpoWeY9kaORWtzjPFE9VPne569/wDwm0n/AMH/
    AKiNH2666N1ff9Y6wtVBpm2VNPHCiUz0dDG9XtaiI1uVTOOfxA+yGivus7Fpu7W63Xat3We5OVsCuYuxlOp+MN48OP8A1N3FKyeF
    ksT0fHI1HscnJzVTKKn5HOeIVltN80Fdae8tTdYad9QkmPtQuY1VR7fZeH5pwA6UxVP+Sy/0VPm3gVrWXVWiNxrpVkuNoVsD3OXL
    pIlT+TcvZW/6qe59Jqf8ll/oqZU+tCT4YbZ/kf8ArKWypbP8j/1lLZcn1pI8AAMFAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
    AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAD574heMVj0HI6h2HXK7YzusTkakfDh5jv2fkiKpv9f6n/vP0Jc70xEWe
    CPZgReSyuXZb2Vc/kfji1QN1Jqunhut1bRpX1GJ66dFejFcvF7vfj8QPp0390xqh1Sr4bTaY4c8I3NkcuPiu0n9R3WiP7oS0X+si
    t9+pEs9TKqNZOj9qBy+yqvFn55T4ofFtQ+FOpLFrSDTsdK6ukrHf4nPE37E7erP7OE555fLClPX2jI9C3yG0/penuVV5DZKlsLFR
    KeRc5jXjx4cfTgvJCD9rg+Uf3P8ArCfUeiprZWyrLVWd7YmvcuVdC5F2M/LCt+SIfVygAAL9O/bhTPNOCmQq0a8XN/MtFArVb/us
    T5qWSjULmd3w4AYgAQfINeeMN20J4lRWytszHWF0bHeaiL5sqKn2nsdnH2V4bPw+J9TtV1ob5aqe5W2pZVUdS3bjlYvBU/qVOSpz
    RTWay0batcWCS13SPh96Gdqfbgf6Oav705Kh+fbDfdR+A2tJLPeY31VlqXbbms4slbySaLPJyeqfkvooH6hPm3ir4t0mgqZKGhbF
    WXyZEVsL1yyBvU/Hv6N/PlzpeInjbaLBpyFdOVcFyuVwi8yBWrtMgYv7b06vZi+qceHPlfCbwmqb5Wt1nrNslQs7/Pp6eo4uncvH
    zZM+ns3158sZD69oO93PUeiLddrxQpQ1tSxXOiaioiplUa5EXiiOTC4+J0QAEoqtcipzQ2LHbbEd7oa0u0q5gT4LgozAAAY6mnbV
    0k1M9MtmY6NfzTBkHID5jTOctLHt8Xomy7HunBfqigtVEKQXW4QrhEjqX4T4Ku0n0cAOr0ixG6Vo3J/nEfL/ALT3Kbk1mm40i0vb
    GJySmYvdM/1mzAAAAa6X9a75qbEo1Ddmd3x4gYgAQfPvGvStTqrw2qI6KN0tZQSNrIo2837KKjkT3XZcqp8i14YeINu1xpmlRs8b
    LtTxNjqqVVRH7SJjbanq1cZ4cuSnbnzbVngfprUlyfc6SWosdwe5XOlosbDnLzcrF5L8lQDub7fbZpq1S3G8VbKOliTKueuFd8Gp
    zcq+yHyHwcn/AL9PEzVWu5VZFt4poKfaRZGNXGFVPZGMamfVVX2Njbf7nqytrmVN+vlzvqRrlsUq+Wxfgq5V3ZUPn+rtI37wS1dF
    qXTUsklnkfstc77SMRecMyeqL6L6/BUA/ToNDorVdNrXSdJfKWF8DZ8tfE/irHtXDkz6pnkpvgNZqLUVu0rYp7xdZXxUdOrUe9jF
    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
    nc0617Dc0617AVgWdzTrXsNzTrXsBWBa3NOtew3NPxPoBVBa3NOv6Dc0617AVQWtzTrXsNzTrXsBVyC1uada9huada9gKoyWtzTr
    XsNzTrXsBVBa3NOtew3NOtewFUFrc0617Dc0617AVQWtzTrXsRuada9gKwLO5p1r2G5p1r2ArAs7mnWvYbmnWvYCsCzuada9huad
    a9gKwLO5J+IvYJRp+IvYCsC1uada9huada9gKoLW5p1r2G5p1r2AqgtbmnWvYbmnWvYCrkFrc0617Dc0617AVQWtzTrXsNzTrXsB
    VBa3NOtew3NOtewFUFrc0617Dc06/oBVBZ3NOtew3NOtewFYFnc0617Dc0617AVgWdzTrXsNzTrXsBWBZ3NOtexO5p1r2Aqgtbmn
    WvYbmnWvYCqC1uada9huada9gKoLW5p1r2G5p1r2AqgtbmnWvYbmnWvYCqC1uada9huada9gKoLW5p1r2G5p1r2AqgtbmnWvYbmn
    X9AKoLW5p1r2I3NOtewFYFnc0617Dc0617AVgWdzTrXsTuada9gKoLW5t617EpSM9XOAqEoiuXCIqr8C4lNEnoq/NTK1GtTDURPk
    BXhpcLtSdiyAAAAAAAQ5qOaqKmUUqS0zmcWfab9S4ANYDYPhZJ95qZ7GJaNi8nKgFQFrck617HttLG3nl3zAptY564amS5DTpH9p
    eLv3GVERqYRERCcgAMjIADIyAAyMgau5w+bUsd/Mx9VBdnj23ovwAGcAAAAAAAAEACSAMgAMkASCABIIAEggASCABIIAEggnIADI
    AkIQAJAQAACAJBAAnJAyMgAMkASCABIIAEggASCCcgAMjIE5BAAkEEgAEABBkgASMkAABkZAAgASCABIIAEggASSQMgCckZAEggA
    SCCQABAEjJAAAZGQAIAEggASCABIIAEgZGQBOSABPoEIAEggnIAAgCfUZIAADIyABAAkEACQQAJBAAKmVAAHoAAAAoEADIAZICqA
    GSWxvf8AdapkSlevNyITYw5GSxun8/6DdG9SjYrgs7q3qUbq3qcBWyCzurOpw3RnU4CsMlndGdThujOpwFYZLO6M6nDdWdTgKwLO
    6s6nDdW9SgVsgs7q3rXsQtL7P7oBgyDItM9OWFMbmuav2kVBsCcnnJOSiQRknIAEACcjJBGQJGSERXLhEVVMraeRfZvzIMWRkzpS
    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
    DPEHNay1DUWOkpoaGNj66tk8qHzPut4ZVy/JDZjx2y2ilfMteXJXFSb28Q6TJOT4muu7j5qo7VFTzwro6Bit+aZ44O0pbPqqto4q
    mn1ij4pmI9jt0bxRUynod2b4ffBETltEb+f6ODD8Qrn39HWZ18v1duSclpu9XRl/qdPXxYpaqGNJoqiJMJKz4p6KdanI4cuOcVum
    XdiyRlr1QEZMNbWQ0FFLV1L9iGFqve7CrhE+R8/tWtbW7XVymfcHupKlkUdOiterVfyXCY4GzFx75a2tWPDDLyKYrVrafL6NkIuT
    gZdQ33U9mqoaTTqOppVfTpK2uRjkci4ynBFzkmlvuq7Dp9ja7T7J20UX8pOta3KtROaomfQ2fwd/G43vxuP1ao5lN71OvfUu9yMn
    J6j1LJBoSKup8xV1wjY2mjau07beiLhPfBzlZqO+s1Bp9J7NcWzQtejonPai1S7KZXCcOHPiXFwsmSN9o8/hCZebTHOtb8fi+n5G
    TlKvVdxpdLXG5zWSahkpEarI6lyYkyqJ6exi1DWzuvukXMkdGlRUKsjWuVEdliLhfc1V49pnU/b+EbbbcmsRuPs/GdOwRckkISc7
    pFTKGvkbsSK309DYFWrbxa78iwMAIBQVS9AzYiRPVeKlONu1K1PibAkgAQpBDno3mqInxPPnR9bf9pD53rKB1519SWmonmZRtpFm
    2I3q3Lsrx+iGlZozN18l9FKlFtKiTJXLtY9F2cfQ9TFwcdqRa99TMb8f7h5WTnZK3mtKbiJ15/0+wtcjkyioqfAk+eaBbJbdWXi0
    RzyyUcMbJGNkdtK1Vx/E+hnFyMP0N+je/wDbu4+b6anXrQMkKctUyX6z6mbMzzLpaq6RGOia1NulVeCKnu33MKU69xtne/RqdOpy
    MnH6oq7nLqu0Wi23N1BvTJXSObG1+EamUXC/LBWp33y0a6tdtrL7LcYKuKR7muhbGibKcORurxptXfVG9TOu/iP/AE0TydW109t6
    27ojJ4lmjghdLK9rGMTLnOXCInxU+aao1TJqKWO3W2p3K1vl8t9wkRzY5HpxRiOTknxMePx7Z7ajtHrLLkciuGPefZ9OyScLX1Wq
    bJbFqaq72SGnjaiNVYnrn2RPdTcaOrL5cLQtXemRRuldmFrGK1djHNU9M+hb8ea06+qJhKciL36OmduiABzOoKMzNiVU9F4oXitV
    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
    ca2vumon6+tU8thYytZBKkVPvCL5ieq59MGfGram60tG9Tudx51++7Dk2i8xa9Z8xqNfb+bqdK1UFZTS264UsDbrb1SKob5afb9p
    E4cnJxOmjY2NqNY1GtROCImEQ4SptmobzVLdmW5lmu9G1PJf5yPbUt45jfj09vmdfZqqsrbVBPX0a0dS9PtwqudlTg5FY+vE/ON+
    J/T/ANPQ41p+rMfKfeP1XwoByOx5d91fka42D1xG5fZDXFgeiFBBRs28Gp8iTyxdqNq+6HoxA5vWOnp75SU0tFKyOuopPNh2/uu4
    YVq/BTpDgfFe8V1ss1NBRyPhSqkVskjFwuETOzn0z/UdfCpfJnrXHOplx829KYLWyRuHJLoe4JKqu0zLzyrWXBqM/LKZwdjS3jVd
    FSRUtPpKKOKFqMY3e28ETgh8Y86ReKySL6rhyn2OyeHNhqbLS1E8lTUySxtkdI2dzUVVTPBEPo/iWL6GtZ5Fur27T/8Ap898OvOW
    bRgjp++P0bLTdjui36p1BfPKjrJo0higiXabEznz9V/6nWHEadjfYdcVNgpqqWpt60qVDWSu21gdnGM+ynbofN8rfXuZ7ajXy9Oz
    6Pi66NRHrO/n6vMmyrF28bOOOeR85gvdut/iXdU8tapalkEULIGbeV9V4cEx6nfXKgp7pbpqKqa50Ezdl6NcrVx805HH6WttHavE
    G90lFA2GCOnh2Wp6Z59zbxZpFMk23vX+YauVF5yY4jWt/wCJTT2SS5aiZG2gdbbJbJ3StjdlFqZurHT6/EzamstRS3Nt3t1M6siq
    sQXGibxSeNeG0ie6f29T1ddB2ndqyrSevSXZfLwqnYzxXl7ZNTpLRtuvWk6G4Vc9cs87Fc/YqXImcqnBDfFqdP0vX2jtrXv39/xc
    00vv6Lpjc997/wBOlv1qkdbKJtvqqS3JRORWPqIUekaImERM8lOJuqXj++yypLqagmnXzfKnbE1Gw/ZTOUzxydX4gwth8PauFuVY
    xsbU2lyuEc1OJobppexwaq0zTMttPHBVMlWdiN4PwxFTPH0Uz4dorXqt/wBvSJ9N+vzY8yk2vqv/AF9Z92TULbp/eNe3V19pLnH5
    LUa2CNGqxdtOK4L9+/8AnWif/G//AK0NJHY21TdaWmyU8aI7yWRRMVGt9149ze6iY6K/aMjemHMqFaqeypGhe1bRWJ959vNfZI3N
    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
    G3SOtV6tl9ctRvBET05qnFM4wB1dyvvi7aLbPX18WioKWnbtySKqKjU98IqqYrRbvELXl605drpeLDb7JSVCViSWufy3TN4ZTCLl
    comzxxwVTFr7wM0NYfDO66htKVr5YKVJ6eR1VtsdlUwvLiiopn8O/AXReotAWS910detZV07ZpFZU7LdrK8kxw5AfoBD4z453J2o
    brp7w2t/8pVXmqjmq8L+rgavNeznfJnxOt8SvFOzeHdrVZ3pV3aZv+LUMa/bevo53S3Pr68kyc14N6Eu0dwrdfaw2n6ivCfycciY
    WmiX0x+yqoiJj9lqInqoFDwdqn6H15qHwyrpneXDM6ttbpF4yRO4qifHZ2XcPVHn25D5X4zaFuV2goNXaYyzUlgd5sSMTLp40XKs
    +KpxVE9UVyepvPDPxOtXiHZGyROZTXaBqJV0Llw6N3JVai82KvJfTkvEDDr11GzUdldcGbdIiPWVuFXLcp6IUrRLZpvEO3LZIVhp
    0iej02Vb9rDuPH4YM2qLv52s6J1Pb6qodbHqkjEjztquF4Yzw+ZTqrheq7WdFPSWptvrfIc2GKfk5vHLl5fHsUbOuuCaW1ndppE2
    Yq+l86L2WRE4J3ybPSNDV0ehtuHG+VLX1DdpP2nfdz2Tuc7quol1VcI6K207ap1uic+aZnJVwmWovqmU/NTtdM3qlvVlilp0bG6N
    EZJCn+bVE5fL2A4rT9tqbZrSqpqqqxVuoXySTc9h7kRVX44ybfTq6fs1j8ie5W+oqnq58j9pFy5eWFX4HpjGy+LFWx6bTXUWFT3T
    CG2k0bp9sTlS1QJhq45+3zA5zQtxs1LYZWV89JHKtQ5USXGcYT3Omud+paLTFRcaFzJ4402I/K4t2s4TlyRFU5nQun7VdLFLPW0M
    U8jahzEc7OcIicDtqS10VDR7pTU0cdOq7Xl4ymVX4gfJ7bPeqDTdfcqS5vpmx1CNkiRiK5z1xlVVUOnv1VWQazt1e211ddFSU3+a
    jVUV7kX1xj2OZqbnTR6fvdue528zVyyNbsrhUR3Hj+R201Fq90jn0t2o4qZcLG18fFrccEXgBztw1BVpqimv9VY62Gno4lj2HtVv
    Fc8dpUxzU+j0dQlXQwVKNViTRtfsqucZTODg9TreaPStdBerjS1L6hY2wMiTC5R2VXGPZDurbGsVrpY3JhWQsaqfJqAWQAQAAAAA
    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
    cggAf//Z
    """

    private static let step5 = """
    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
    """
}
