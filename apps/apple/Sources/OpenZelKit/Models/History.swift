import Foundation

/// Dòng báo thiết bị này không giải mã được một số tin.
let unreadableNotice = "Có tin không đọc được trên thiết bị này"

/// Lịch sử chuyển từ máy cũ sang máy mới (docs/07). Không chứa khoá hay trạng thái MLS.
struct History: Codable, Equatable {
    struct Entry: Codable, Equatable {
        /// Id người kia hoặc id nhóm.
        let id: String
        var lines: [ChatLine]
        var pins: [String]?
        var pinned: Bool?
        var muted: Bool?
        var label: String?
    }

    var v = 1
    var chats: [Entry]

    /// Chỉ lấy tin server đã nhận; bỏ thông báo hệ thống và nhắc hẹn.
    init(of all: [String: Chat]) {
        chats = all.values.sorted { $0.id < $1.id }.map { chat in
            let lines = chat.lines.filter { $0.kind != .notice && $0.seq != nil }.map { line in
                var line = line
                line.remindAt = nil
                line.failed = nil
                return line
            }
            return Entry(
                id: chat.id, lines: lines, pins: chat.pins, pinned: chat.pinned, muted: chat.muted, label: chat.label)
        }
    }

    /// Chỉ gộp vào hội thoại máy này đã thấy trên server. Không đổi mốc đồng bộ và số chưa đọc.
    func merge(into all: inout [String: Chat]) {
        for entry in chats {
            guard var chat = all[entry.id] else { continue }
            for line in entry.lines {
                guard line.kind != .notice, let seq = line.seq else { continue }
                if let index = chat.lines.firstIndex(where: { $0.kind != .notice && $0.id == line.id }) {
                    // Máy này đã có thì giữ, trừ khi bản kia đã thu hồi.
                    if line.recalled == true && chat.lines[index].recalled != true { chat.lines[index] = line }
                    continue
                }
                let after = chat.lines.lastIndex { ($0.seq ?? .max) <= seq }
                chat.lines.insert(line, at: after.map { $0 + 1 } ?? 0)
            }
            // Máy cũ có gì tới mốc này thì đã gộp, nên thôi báo không đọc được.
            if let newest = entry.lines.compactMap(\.seq).max() {
                chat.lines.removeAll { $0.kind == .notice && $0.text == unreadableNotice && ($0.seq ?? .max) <= newest }
            }
            chat.pins = chat.pins ?? entry.pins
            chat.pinned = chat.pinned ?? entry.pinned
            chat.muted = chat.muted ?? entry.muted
            chat.label = chat.label ?? entry.label
            all[entry.id] = chat
        }
    }
}
