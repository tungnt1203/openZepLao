import OpenZelKit
import SwiftUI

/// Các tin chờ chọn người nhận.
struct Forwarding: Identifiable {
    let id = UUID()
    let lines: [ChatLine]
}

/// Chọn nhiều tin để chuyển tiếp hoặc xoá.
extension ChatView {
    /// Đang chọn thì bấm cả hàng để đánh dấu; album chọn hay bỏ cả cụm.
    @ViewBuilder func selectable(_ row: [ChatLine], @ViewBuilder content: () -> some View) -> some View {
        let ids = row.filter { $0.kind != .notice && ($0.seq != nil || $0.failed != nil) }.map(\.id)
        if let chosen = selected, !ids.isEmpty {
            let on = ids.allSatisfy(chosen.contains)
            HStack(spacing: 8) {
                Image(systemName: on ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(on ? Theme.accent : .secondary)
                content().allowsHitTesting(false)
            }
            .contentShape(Rectangle())
            .onTapGesture {
                if on { selected?.subtract(ids) } else { selected?.formUnion(ids) }
            }
            .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
        } else {
            content()
        }
    }

    /// Theo thứ tự trong hội thoại, không theo thứ tự bấm.
    var selectedLines: [ChatLine] { (chat?.lines ?? []).filter { selected?.contains($0.id) == true } }

    var selectionBar: some View {
        let lines = selectedLines
        let sendable = lines.filter { $0.seq != nil && $0.recalled != true && $0.poll == nil }
        return VStack(spacing: 0) {
            Divider()
            HStack {
                Text("Đã chọn \(lines.count) tin").bold()
                if sendable.count < lines.count {
                    Text("\(lines.count - sendable.count) tin không chuyển tiếp được")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Chuyển tiếp…") { forwarding = Forwarding(lines: sendable) }
                    .disabled(sendable.isEmpty || chat?.left == true)
                Button("Xoá ở máy này", role: .destructive) {
                    guard confirmed("Xoá \(lines.count) tin ở máy này?", "Người khác vẫn còn các tin này.", action: "Xoá")
                    else { return }
                    selected = nil
                    model.perform {
                        for line in lines { try await model.session?.deleteLine(line.id, peerId: peer.id) }
                    }
                }
                .disabled(lines.isEmpty)
                Button("Huỷ") { selected = nil }.keyboardShortcut(.cancelAction)
            }
            .padding(12)
        }
        .background(Theme.panel)
    }
}
