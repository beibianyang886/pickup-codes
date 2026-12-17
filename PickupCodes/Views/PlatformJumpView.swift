import SwiftUI

/// 平台取件码页一键跳转
struct PlatformJumpView: View {
    @State private var lastJumpMessage = ""

    private let columns = [
        GridItem(.flexible(), spacing: 16),
        GridItem(.flexible(), spacing: 16)
    ]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("点按钮直接跳到对应平台的取件码 / 身份码页，没装 App 时打开网页版。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)

                    LazyVGrid(columns: columns, spacing: 16) {
                        ForEach(PlatformJump.targets) { target in
                            Button {
                                let openedApp = PlatformJump.open(target)
                                lastJumpMessage = openedApp
                                    ? "已打开\(target.name)"
                                    : "没检测到对应 App，已打开网页版"
                            } label: {
                                VStack(spacing: 10) {
                                    Image(systemName: target.iconName)
                                        .font(.system(size: 34))
                                    Text(target.name)
                                        .font(.headline)
                                        .multilineTextAlignment(.center)
                                    Text(target.subtitle)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .multilineTextAlignment(.center)
                                    if !target.verified {
                                        Text("直达页未验证")
                                            .font(.caption2)
                                            .foregroundStyle(.orange)
                                    }
                                }
                                .frame(maxWidth: .infinity, minHeight: 150)
                                .padding()
                                .background(Color.secondary.opacity(0.08))
                                .clipShape(RoundedRectangle(cornerRadius: 16))
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    if !lastJumpMessage.isEmpty {
                        Text(lastJumpMessage)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Text("说明：拼多多、菜鸟、淘宝为取件码/身份码直达；京东、抖音暂无公开的取件码直达 scheme，跳到订单/「我的」页后手动找取件码。平台改版可能导致跳转失效。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.top, 8)
                }
                .padding()
            }
            .navigationTitle("平台取件")
        }
    }
}
