import PhotosUI
import SwiftUI
import UIKit

/// 身份码常驻大图：淘宝、拼多多各一张身份码截图，
/// 相册选图导入后只存本机（Application Support），不上传；
/// 平台取件页点按即全屏提亮出示，省去每次打开对应 App。
/// 身份码会过期，需要用户定期更换（界面小字已提示）。

enum IdentityPlatform: String, CaseIterable, Identifiable {
    case taobao
    case pinduoduo

    var id: String { rawValue }
    var displayName: String { self == .taobao ? "淘宝身份码" : "拼多多身份码" }
    /// 与平台页平铺图标共用的 asset 名。
    var iconAssetName: String { "platform-\(rawValue)" }
    /// 本机固定文件名：identity-taobao.jpg / identity-pinduoduo.jpg
    var fileName: String { "identity-\(rawValue).jpg" }
}

/// 身份码图片的本机存取。目录与取件码数据同在 Application Support
/// 下的 PickupCodes 子目录，文件保护级别与 codes.json 一致。
enum IdentityCodeStore {
    /// 导入压缩上限：最长边 1600px，身份码截图足够清晰又不占内存。
    static let maxPixelSide: CGFloat = 1600

    static var directory: URL {
        let support = FileManager.default.urls(
            for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return support.appendingPathComponent("PickupCodes/IdentityCodes", isDirectory: true)
    }

    static func fileURL(_ platform: IdentityPlatform) -> URL {
        directory.appendingPathComponent(platform.fileName)
    }

    static func exists(_ platform: IdentityPlatform) -> Bool {
        FileManager.default.fileExists(atPath: fileURL(platform).path)
    }

    static func modifiedAt(_ platform: IdentityPlatform) -> Date? {
        let attributes = try? FileManager.default.attributesOfItem(atPath: fileURL(platform).path)
        return attributes?[.modificationDate] as? Date
    }

    static func loadImage(_ platform: IdentityPlatform) -> UIImage? {
        guard let data = try? Data(contentsOf: fileURL(platform)) else { return nil }
        return UIImage(data: data)
    }

    /// 保存导入图片：按最长边压缩、重编码 JPEG（顺带去掉原图元数据），
    /// 原子写落盘。返回是否成功。
    @discardableResult
    static func save(_ image: UIImage, for platform: IdentityPlatform) -> Bool {
        guard let data = compressedJPEGData(image) else { return false }
        let dir = directory
        do {
            try FileManager.default.createDirectory(
                at: dir, withIntermediateDirectories: true)
            try? FileManager.default.setAttributes(
                [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
                ofItemAtPath: dir.path)
            try data.write(to: fileURL(platform), options: .atomic)
            try? FileManager.default.setAttributes(
                [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
                ofItemAtPath: fileURL(platform).path)
            return true
        } catch {
            return false
        }
    }

    @discardableResult
    static func delete(_ platform: IdentityPlatform) -> Bool {
        guard exists(platform) else { return true }
        return (try? FileManager.default.removeItem(at: fileURL(platform))) != nil
    }

    /// 最长边压到 maxPixelSide 以内（小图不放大），白底重绘后编码 JPEG。
    static func compressedJPEGData(_ image: UIImage) -> Data? {
        let size = image.size
        guard size.width > 0, size.height > 0 else { return nil }
        let longest = max(size.width, size.height)
        let scale = min(1, maxPixelSide / longest)
        let target = CGSize(width: (size.width * scale).rounded(),
                            height: (size.height * scale).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let rendered = UIGraphicsImageRenderer(size: target, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: target))
            image.draw(in: CGRect(origin: .zero, size: target))
        }
        return rendered.jpegData(compressionQuality: 0.85)
    }
}

/// 身份码导入 / 管理（sheet）：未导入时是导入引导，
/// 已导入时可预览、更换、删除。变更后经 onChanged 通知平台页刷新状态。
struct IdentityCodeImportView: View {
    let platform: IdentityPlatform
    var onChanged: () -> Void = {}

    @Environment(\.dismiss) private var dismiss
    @State private var picked: PhotosPickerItem?
    @State private var image: UIImage?
    @State private var message = ""
    @State private var importing = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let image {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFit()
                            .frame(maxWidth: .infinity)
                            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        if let modified = IdentityCodeStore.modifiedAt(platform) {
                            Text("导入于 \(modified.formatted(date: .abbreviated, time: .shortened))。身份码会过期，请定期更换。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        Text("先在\(platform == .taobao ? "淘宝" : "拼多多")打开身份码页截图，再回到这里从相册导入。之后在平台取件页点按即可全屏出示，不用再打开对应 App。")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }

                    PhotosPicker(selection: $picked, matching: .images) {
                        Label(image == nil ? "从相册选择截图" : "更换截图",
                              systemImage: "photo.on.rectangle")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity, minHeight: 48)
                            .background(AppPalette.accent,
                                        in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .disabled(importing)

                    if image != nil {
                        Button(role: .destructive) {
                            if IdentityCodeStore.delete(platform) {
                                image = nil
                                message = "已删除"
                                onChanged()
                            } else {
                                message = "删除失败，请稍后再试"
                            }
                        } label: {
                            Label("删除身份码", systemImage: "trash")
                                .frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .glassButton()
                    }

                    if !message.isEmpty {
                        Text(message)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Text("截图只保存在本机，不会上传。身份码会过期，扫码失败时请重新截图更换。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding()
            }
            .background(AppBackground())
            .navigationTitle(platform.displayName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .onAppear { image = IdentityCodeStore.loadImage(platform) }
            .onChangeCompat(of: picked) { item in
                guard let item else { return }
                importing = true
                Task { @MainActor in
                    defer {
                        importing = false
                        picked = nil
                    }
                    guard let data = try? await item.loadTransferable(type: Data.self),
                          let pickedImage = UIImage(data: data) else {
                        message = "读取图片失败，请换一张截图"
                        return
                    }
                    if IdentityCodeStore.save(pickedImage, for: platform) {
                        image = IdentityCodeStore.loadImage(platform)
                        message = "已导入，在平台取件页点按即可出示"
                        onChanged()
                    } else {
                        message = "保存失败，请稍后再试"
                    }
                }
            }
        }
    }
}

/// 身份码全屏出示：图片尽量大、提亮屏幕并保持常亮（退出恢复，
/// 做法与 StationPickupView 的 boost 一致），点按任意处关闭。
struct IdentityCodeViewer: View {
    let platform: IdentityPlatform

    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var image: UIImage?
    @State private var originalBrightness: CGFloat?
    @State private var originalIdle: Bool?

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(12)
                    .accessibilityLabel("\(platform.displayName)大图，点按关闭")
            } else {
                VStack(spacing: 12) {
                    Image(systemName: "photo.badge.exclamationmark")
                        .font(.system(size: 44))
                    Text("身份码图片读取失败，请重新导入")
                        .font(.subheadline)
                }
                .foregroundStyle(.white)
                .padding()
            }
            VStack {
                HStack {
                    Spacer()
                    Button { dismiss() } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 30))
                            .foregroundStyle(.white.opacity(0.85))
                            .frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("关闭")
                }
                Spacer()
                Text("点按关闭 · 身份码会过期，扫码失败请定期更换")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.7))
                    .padding(.bottom, 8)
            }
            .padding(.horizontal, 12)
        }
        .contentShape(Rectangle())
        .onTapGesture { dismiss() }
        .onAppear {
            image = IdentityCodeStore.loadImage(platform)
            setScreen(phase == .active)
        }
        .onChangeCompat(of: phase) { state in setScreen(state == .active) }
        .onDisappear { setScreen(false) }
    }

    private func setScreen(_ active: Bool) {
        if active && originalBrightness == nil {
            originalBrightness = UIScreen.main.brightness
            originalIdle = UIApplication.shared.isIdleTimerDisabled
            UIApplication.shared.isIdleTimerDisabled = true
            UIScreen.main.brightness = 1
        } else if !active, let brightness = originalBrightness {
            UIScreen.main.brightness = brightness
            UIApplication.shared.isIdleTimerDisabled = originalIdle ?? false
            originalBrightness = nil
            originalIdle = nil
        }
    }
}
