import SwiftUI
import UIKit

/// 独立「关于」页，样式参考 Facet 关于页：
/// 大标题「关于」、白色大圆角分组卡、卡内图标 + 名称 + 副标题、
/// 分隔线行、蓝色链接行、底部居中灰色 Version / Developed / ©。
/// 仓库跳转与更新检测从平台取件页底部迁到这里。
/// 仓库为 Private，未登录请求 GitHub API 会 404，
/// 此时如实提示并引导打开 Releases 页登录查看。
struct AboutView: View {
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared = false
    @State private var checking = false
    @State private var statusMessage = ""
    @State private var hasUpdate = false

    private static let repoURL = URL(string: "https://github.com/beibianyang886/pickup-codes")!
    private static let releasesURL = URL(string: "https://github.com/beibianyang886/pickup-codes/releases/latest")!
    private static let apiURL = URL(string: "https://api.github.com/repos/beibianyang886/pickup-codes/releases/latest")!

    private var version: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
    }

    private var build: String {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
    }

    private var currentBuild: Int { Int(build) ?? 0 }

    var body: some View {
        NavigationStack {
            ZStack {
                AppBackground()
                ScrollView {
                    VStack(spacing: 20) {
                        headerCard
                            .entrance(appeared, index: 0, reduceMotion: reduceMotion)
                        systemCard
                            .entrance(appeared, index: 1, reduceMotion: reduceMotion)
                        noteCard
                            .entrance(appeared, index: 2, reduceMotion: reduceMotion)
                        footer
                            .entrance(appeared, index: 3, reduceMotion: reduceMotion)
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 16)
                    .animation(.pickupSpring, value: statusMessage)
                    .animation(.pickupSpring, value: hasUpdate)
                }
                .scrollEdgeFade()
            }
            .navigationTitle("关于")
            .onAppear {
                if reduceMotion {
                    appeared = true
                } else {
                    withAnimation(.spring(response: 0.55, dampingFraction: 0.82)) {
                        appeared = true
                    }
                }
            }
            .onDisappear { appeared = false }
        }
    }

    // MARK: - 顶部卡：图标 + 名称 + 副标题 / GitHub / 检查更新

    private var headerCard: some View {
        VStack(spacing: 0) {
            HStack(spacing: 16) {
                // 玻璃圆徽：与开屏、空状态同一视觉语言
                ZStack {
                    Image(systemName: "shippingbox.fill")
                        .font(.system(size: 34, weight: .medium))
                        .foregroundStyle(AppPalette.accent.opacity(0.78))
                    Image(systemName: "qrcode")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(AppPalette.accent)
                        .padding(4)
                        .glassCard(cornerRadius: 8)
                        .offset(x: 28, y: 22)
                }
                .frame(width: 64, height: 64)
                .background(AppPalette.badge,
                            in: RoundedRectangle(cornerRadius: 16, style: .continuous))

                VStack(alignment: .leading, spacing: 4) {
                    Text("取件通")
                        .font(.title3.weight(.bold))
                    Text("各平台取件码，一处集合")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(.bottom, 16)

            Divider()

            // GitHub 仓库：蓝色链接行
            Button {
                openURL(Self.repoURL)
            } label: {
                HStack(spacing: 14) {
                    Image(systemName: "chevron.left.forwardslash.chevron.right")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(.primary)
                        .frame(width: 28)
                    Text("GitHub 仓库")
                        .font(.body.weight(.medium))
                        .foregroundStyle(Color.blue)
                    Spacer()
                    Image(systemName: "arrow.up.forward")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
                .padding(.vertical, 14)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressableScaleButtonStyle())

            Divider()

            // 检查更新行
            Button {
                Task { await checkUpdate() }
            } label: {
                HStack(spacing: 14) {
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(AppPalette.accent)
                        .frame(width: 28)
                    Text("检查更新")
                        .font(.body.weight(.medium))
                        .foregroundStyle(Color.blue)
                    Spacer()
                    if checking {
                        ProgressView()
                    } else {
                        Text("build-\(build)")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 14)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressableScaleButtonStyle())
            .disabled(checking)

            if !statusMessage.isEmpty {
                Text(statusMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.bottom, hasUpdate ? 10 : 14)
                    .transition(.opacity)
            }

            if hasUpdate {
                Button {
                    openURL(Self.releasesURL)
                } label: {
                    Label("去下载新版", systemImage: "arrow.down.circle")
                        .frame(maxWidth: .infinity)
                }
                .glassButton(prominent: true)
                .padding(.bottom, 14)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 20)
        .glassCard(cornerRadius: 28)
    }

    // MARK: - 系统卡

    private var systemCard: some View {
        VStack(spacing: 0) {
            infoRow(title: "支持的系统", value: "iOS 17.0+")
            Divider()
            infoRow(title: "iOS", value: UIDevice.current.systemVersion)
        }
        .padding(.horizontal, 20)
        .glassCard(cornerRadius: 28)
    }

    private func infoRow(title: String, value: String) -> some View {
        HStack {
            Text(title)
                .font(.body)
            Spacer()
            Text(value)
                .font(.body)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 16)
    }

    // MARK: - 说明卡

    private var noteCard: some View {
        Text("个人自用。取件码数据只保存在本机，不上传服务器；平台取件通过各平台 App 的公开 scheme 跳转，京东、抖音暂无取件码直达页，跳到订单 /「我的」页后手动查找。免费签名 7 天到期后需重新签名安装，数据保留。")
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .lineSpacing(4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)
            .glassCard(cornerRadius: 28)
    }

    // MARK: - 底部居中灰字

    private var footer: some View {
        VStack(spacing: 6) {
            Text("Version: \(version) (build-\(build))")
            Text("Developed by Chris")
            Text("© 2026 Chris. All rights reserved.")
        }
        .font(.footnote)
        .foregroundStyle(.tertiary)
        .multilineTextAlignment(.center)
        .padding(.top, 8)
        .padding(.bottom, 24)
    }

    // MARK: - 更新检测

    private func checkUpdate() async {
        checking = true
        hasUpdate = false
        defer { checking = false }

        var request = URLRequest(url: Self.apiURL)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 15

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard status == 200,
                  let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let tag = json["tag_name"] as? String else {
                // 私有仓库未登录返回 404，属预期情况
                statusMessage = "仓库是私有的，未登录检测不到最新版。点「GitHub 仓库」登录后到 Releases 页查看。"
                return
            }
            let latestBuild = Int(tag.replacingOccurrences(of: "build-", with: "")) ?? 0
            if latestBuild > currentBuild {
                hasUpdate = true
                statusMessage = "有新版 \(tag)（当前 build-\(currentBuild)），下载后重新签名安装。"
            } else {
                statusMessage = "已是最新版（\(tag)）。"
            }
        } catch {
            statusMessage = "检测失败（网络问题）。仓库是私有的，也可点「GitHub 仓库」登录后到 Releases 页查看。"
        }
    }
}

/// 关于页卡片错峰入场：缩放 + 上浮 + 淡入，尊重减弱动态效果。
private extension View {
    func entrance(_ appeared: Bool, index: Int, reduceMotion: Bool) -> some View {
        self
            .opacity(appeared ? 1 : 0)
            .scaleEffect(appeared || reduceMotion ? 1 : 0.96)
            .offset(y: appeared || reduceMotion ? 0 : 18)
            .animation(reduceMotion ? nil
                       : .spring(response: 0.55, dampingFraction: 0.82)
                           .delay(Double(index) * 0.07),
                       value: appeared)
    }
}
