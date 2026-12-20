import SwiftUI

/// 平台取件码页一键跳转
///
/// 五个平台用各自 App 图标平铺（类似 iOS 主屏幕图标排布），
/// 不用液态玻璃大卡片；页面其余部分（Tab 栏、顶部滚动渐变）
/// 仍保留液态玻璃效果。跳转逻辑见 PlatformJump。
///
/// 入场动画由 Tab 选中状态驱动：每次切到本 Tab，
/// entranceGeneration +1，网格以新 identity 重建，
/// 每个图标从隐藏态错峰弹性入场。离开时不重置，
/// 避免切换过渡中图标先闪没；TabView 预加载时
/// 播掉的动画也不会影响真正点开时的重播。
struct PlatformJumpView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// 当前 Tab 是否选中（由 ContentView 的 selection 驱动）
    var isActive: Bool = false

    @State private var lastJumpMessage = ""
    @State private var jumpFeedback = 0
    @State private var entranceGeneration = 0
    @State private var showingEdit = false
    @State private var visibleTargets = PlatformJump.visibleTargets

    /// 图标网格：每格最小 80pt，iPhone 上自然排成 3–4 列
    private let columns = [
        GridItem(.adaptive(minimum: 80), spacing: 20)
    ]

    var body: some View {
        NavigationStack {
            ZStack {
                AppBackground()
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        if visibleTargets.isEmpty {
                            Button("已隐藏全部入口，点此重新选择") { showingEdit = true }
                        } else {
                            Text("点图标直接跳到对应平台的取件码 / 身份码页，没装 App 时打开网页版。")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)

                            platformGrid
                                .id(entranceGeneration)
                        }

                        if !lastJumpMessage.isEmpty {
                            Text(lastJumpMessage)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .transition(.opacity.combined(with: .move(edge: .bottom)))
                        }

                        Text("说明：拼多多、菜鸟、淘宝为取件码/身份码直达；京东、抖音暂无公开直达 scheme，跳到订单/「我的」页后手动找取件码。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(.top, 4)

                    }
                    .padding()
                    .animation(reduceMotion ? nil : .pickupSpring, value: lastJumpMessage)
                }
                .scrollEdgeFade()
            }
            .navigationTitle("平台取件")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("编辑入口") { showingEdit = true }
                }
            }
            .sheet(isPresented: $showingEdit, onDismiss: {
                lastJumpMessage = ""
                visibleTargets = PlatformJump.visibleTargets
                entranceGeneration += 1
            }) {
                PlatformEditView()
            }
            .sensoryFeedbackCompat(.impactLight, trigger: jumpFeedback)
            .onChangeCompat(of: isActive) { active in
                // 每次点开本 Tab 都重播：换代次让网格重建，
                // 图标从隐藏态重新错峰入场，无闪烁无残留状态。
                if active {
                    entranceGeneration += 1
                }
            }
        }
    }

    /// 平台 App 图标平铺网格（无玻璃卡片背景）
    private var platformGrid: some View {
        LazyVGrid(columns: columns, spacing: 24) {
            ForEach(Array(visibleTargets.enumerated()), id: \.element.id) { index, target in
                PlatformIconCell(target: target, index: index) {
                    jumpFeedback += 1
                    Task {
                        let destination = await PlatformJump.open(target)
                        withAnimation(reduceMotion ? nil : .pickupSpring) {
                            switch destination {
                            case .app: lastJumpMessage = "已打开\(target.name)"
                            case .fallback: lastJumpMessage = "已打开备用入口，请在对应平台查看取件信息"
                            case .web: lastJumpMessage = "已打开\(target.name)网页版"
                            case .failed: lastJumpMessage = "无法打开\(target.name)，请稍后再试"
                            }
                        }
                    }
                }
            }
        }
        .padding(.vertical, 4)
    }
}

/// 单个平台图标格：自带入场状态，网格换代次重建时
/// 从隐藏态开始，延迟 index * 55ms 后弹性入场，
/// 形成流畅的错峰波浪。尊重「减弱动态效果」。
private struct PlatformIconCell: View {
    let target: PlatformJump.Target
    let index: Int
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image("platform-\(target.id)")
                    .resizable()
                    .scaledToFill()
                    .frame(width: 68, height: 68)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    // iOS 16 去图标阴影（离屏渲染）
                    .shadow(color: .black.opacity(isLegacyIOS16 ? 0 : 0.10),
                            radius: 5, y: 2)
                Text(target.name)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .frame(height: 32, alignment: .top)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableScaleButtonStyle())
        .opacity(appeared ? 1 : 0)
        // iOS 16 入场简化：只淡入，无缩放/上浮/模糊错峰
        .scaleEffect(appeared || reduceMotion || isLegacyIOS16 ? 1 : 0.78)
        .offset(y: appeared || reduceMotion || isLegacyIOS16 ? 0 : 22)
        .onAppear {
            guard !appeared else { return }
            if reduceMotion {
                appeared = true
            } else if isLegacyIOS16 {
                withAnimation(.easeOut(duration: 0.2)) {
                    appeared = true
                }
            } else {
                withAnimation(.spring(response: 0.55, dampingFraction: 0.82)
                    .delay(Double(index) * 0.055)) {
                    appeared = true
                }
            }
        }
    }
}


/// 平台入口编辑：开关显示 + 拖动排序。
private struct PlatformEditView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var targets: [PlatformJump.Target] = PlatformJump.orderedTargets
    @State private var hidden: Set<String> = Set(
        PlatformJump.targets.filter { PlatformJump.isHidden($0.id) }.map(\.id))

    var body: some View {
        NavigationStack {
            List {
                ForEach(targets) { target in
                    Toggle(target.name, isOn: Binding(
                        get: { !hidden.contains(target.id) },
                        set: { shown in
                            if shown { hidden.remove(target.id) } else { hidden.insert(target.id) }
                            PlatformJump.setHidden(target.id, !shown)
                        }))
                }
                .onMove { offsets, destination in
                    targets.move(fromOffsets: offsets, toOffset: destination)
                    PlatformJump.saveOrder(targets.map(\.id))
                }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle("编辑入口")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }
}
