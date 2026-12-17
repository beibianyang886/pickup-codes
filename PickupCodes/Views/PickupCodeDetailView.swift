import SwiftUI
import UIKit

/// 取件码详情：大字展示，方便在驿站出示
struct PickupCodeDetailView: View {
    @Bindable var item: PickupCode
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @State private var copied = false

    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                // 大字取件码
                VStack(spacing: 8) {
                    Text(item.platform.rawValue)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Text(item.code)
                        .font(.system(size: 56, weight: .bold, design: .monospaced))
                        .minimumScaleFactor(0.4)
                        .lineLimit(1)
                        .foregroundStyle(item.isPickedUp ? .gray : .primary)
                        .strikethrough(item.isPickedUp)
                    if !item.station.isEmpty {
                        Text(item.station)
                            .font(.title3)
                    }
                    if !item.carrier.isEmpty {
                        Text(item.carrier)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 32)
                .background(Color.secondary.opacity(0.08))
                .clipShape(RoundedRectangle(cornerRadius: 16))

                // 操作按钮
                HStack(spacing: 12) {
                    Button {
                        UIPasteboard.general.string = item.code
                        copied = true
                    } label: {
                        Label(copied ? "已复制" : "复制取件码",
                              systemImage: copied ? "checkmark" : "doc.on.doc")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)

                    Button {
                        item.isPickedUp.toggle()
                        item.pickedUpAt = item.isPickedUp ? Date() : nil
                    } label: {
                        Label(item.isPickedUp ? "恢复待取" : "标记已取",
                              systemImage: item.isPickedUp ? "arrow.uturn.backward" : "checkmark.circle")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                }

                // 详情信息
                VStack(alignment: .leading, spacing: 10) {
                    infoRow("添加时间", item.createdAt.formatted(date: .abbreviated, time: .shortened))
                    if let pickedUpAt = item.pickedUpAt {
                        infoRow("取件时间", pickedUpAt.formatted(date: .abbreviated, time: .shortened))
                    }
                    if !item.note.isEmpty {
                        infoRow("备注", item.note)
                    }
                    if !item.rawText.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("原始短信")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text(item.rawText)
                                .font(.footnote)
                                .textSelection(.enabled)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Button(role: .destructive) {
                    modelContext.delete(item)
                    dismiss()
                } label: {
                    Label("删除这条取件码", systemImage: "trash")
                }
                .padding(.top, 8)
            }
            .padding()
        }
        .navigationTitle("取件码详情")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func infoRow(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 70, alignment: .leading)
            Text(value)
                .font(.subheadline)
            Spacer()
        }
    }
}
