import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(UIKit) && canImport(SwiftUI)
import SwiftUI
#endif

/// 一次检测到的新版信息（来自 GitHub Release）。
struct UpdateInfo: Identifiable {
    /// Release tag，如 "build-32"
    let tag: String
    /// tag 解析出的 build 号，如 32
    let build: Int
    /// Release 标题，如 "取件通 build-32"
    let title: String
    /// Release 正文（更新内容），已做基础 Markdown 清理
    let notes: String
    /// Release 页地址（下载入口）
    let releaseURL: URL
    /// 发布时间（原始 ISO8601 字符串），可能为空
    let publishedAt: String?

    var id: String { tag }
}

enum UpdateCheckResult {
    case updateAvailable(UpdateInfo)
    case upToDate(tag: String)
    /// 私有仓库未登录时 GitHub API 返回 404，属预期情况
    case privateOrNotFound
    case rateLimited
    case failed
}

/// 更新检测共享服务：冷启动自动检查（ContentView）与
/// 关于页手动检查共用同一套逻辑。
/// 自动检查时静默不打扰，手动检查时由调用方如实提示。
enum UpdateChecker {
    static let repoURL = URL(string: "https://github.com/beibianyang886/pickup-codes")!
    static let releasesURL = URL(string: "https://github.com/beibianyang886/pickup-codes/releases/latest")!
    private static let apiURL = URL(string: "https://api.github.com/repos/beibianyang886/pickup-codes/releases/latest")!

    /// 同一版本只弹一次：记录已提示过的 build 号
    private static let lastPromptedBuildKey = "updateChecker.lastPromptedBuild"

    static var currentVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
    }

    static var currentBuildString: String {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
    }

    static var currentBuild: Int { Int(currentBuildString) ?? 0 }

    static var lastPromptedBuild: Int {
        UserDefaults.standard.integer(forKey: lastPromptedBuildKey)
    }

    static func markPrompted(build: Int) {
        UserDefaults.standard.set(build, forKey: lastPromptedBuildKey)
    }

    /// 请求 GitHub API 最新 Release 并与当前 build 比较。
    static func check() async -> UpdateCheckResult {
        var request = URLRequest(url: apiURL)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 15

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            return result(data: data, status: status, installed: currentBuild)
        } catch {
            return .failed
        }
    }

    static func result(data: Data, status: Int, installed: Int) -> UpdateCheckResult {
        do {
            if status == 404 { return .privateOrNotFound }
            if status == 403 || status == 429 { return .rateLimited }
            guard status == 200,
                  let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let tag = json["tag_name"] as? String,
                  tag.hasPrefix("build-"),
                  let latestBuild = Int(tag.dropFirst(6)), latestBuild > 0 else {
                return .failed
            }
            guard latestBuild > installed else {
                return .upToDate(tag: tag)
            }
            let title = (json["name"] as? String) ?? "取件通 \(tag)"
            let body = (json["body"] as? String) ?? ""
            let htmlURL = repoURL.appendingPathComponent("releases/tag").appendingPathComponent(tag)
            return .updateAvailable(UpdateInfo(
                tag: tag,
                build: latestBuild,
                title: title,
                notes: cleanNotes(body),
                releaseURL: htmlURL,
                publishedAt: json["published_at"] as? String
            ))
        } catch {
            return .failed
        }
    }

    /// Release 正文基础清理：去掉 Markdown 标题/加粗/链接语法，
    /// 保留纯文本逐行展示；正文为空时给默认说明。
    static func cleanNotes(_ body: String) -> String {
        var text = body
        // [文字](链接) -> 文字
        text = text.replacingOccurrences(
            of: #"\[([^\]]+)\]\([^)]*\)"#,
            with: "$1",
            options: .regularExpression)
        let lines = text.components(separatedBy: .newlines).map { line -> String in
            var line = line.trimmingCharacters(in: .whitespaces)
            while line.hasPrefix("#") { line.removeFirst() }
            line = line.trimmingCharacters(in: .whitespaces)
            line = line.replacingOccurrences(of: "**", with: "")
            line = line.replacingOccurrences(of: "`", with: "")
            return line
        }
        let cleaned = lines
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "本次更新未附说明，点「去下载」到 Releases 页查看。" : cleaned
    }
}

#if canImport(UIKit) && canImport(SwiftUI)
/// 发现新版时的弹窗（sheet）：新版本号 + 更新内容 + 当前版本，
/// 「去下载」跳 Releases 页，「稍后再说」关闭。
struct UpdatePromptView: View {
    let info: UpdateInfo
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(spacing: 18) {
            // 玻璃圆徽：与开屏、关于页同一视觉语言
            ZStack {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.system(size: 40, weight: .medium))
                    .foregroundStyle(AppPalette.accent)
            }
            .frame(width: 76, height: 76)
            .background(AppPalette.badge,
                        in: RoundedRectangle(cornerRadius: 20, style: .continuous))

            VStack(spacing: 6) {
                Text("发现新版 \(info.tag)")
                    .font(.title3.weight(.bold))
                Text("当前版本 \(UpdateChecker.currentVersion)（build-\(UpdateChecker.currentBuild)）→ 新版 build-\(info.build)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            // 更新内容（Release 正文）
            ScrollView {
                Text(info.notes)
                    .font(.subheadline)
                    .lineSpacing(4)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 220)
            .padding(16)
            .glassCard(cornerRadius: 20)

            VStack(spacing: 10) {
                Button {
                    openURL(info.releaseURL)
                    dismiss()
                } label: {
                    Label("去下载", systemImage: "arrow.down.circle")
                        .frame(maxWidth: .infinity)
                }
                .glassButton(prominent: true)

                Button("稍后再说") { dismiss() }
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
                    .buttonStyle(PressableScaleButtonStyle())
            }
        }
        .padding(24)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}
#endif
