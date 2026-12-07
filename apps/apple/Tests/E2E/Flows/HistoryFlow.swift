import Foundation
@testable import OpenZelKit

/// Đóng gói và gộp lịch sử sang máy mới. Không cần server.
func historyFlow() throws {
    func line(_ id: String, _ seq: Int?, _ kind: ChatLine.Kind = .theirs) -> ChatLine {
        ChatLine(id: id, kind: kind, text: id, seq: seq)
    }
    var old = Chat(peer: User(id: "p", display_name: "P"))
    old.lines = [line("1", 1), line("bao", 1, .notice), line("2", 2, .mine), line("3", 3), line("chua gui", nil, .mine)]
    old.lines[0].remindAt = Date()
    old.lines[3].recalled = true
    old.pinned = true
    old.draft = "nhap"
    let stranger = Chat(peer: User(id: "la", display_name: "La"))

    let bundle = History(of: ["p": old, "la": stranger])
    let entry = bundle.chats.first { $0.id == "p" }!
    check(entry.lines.map(\.id) == ["1", "2", "3"], "goi bo thong bao va tin chua gui")
    check(entry.lines[0].remindAt == nil, "goi khong co nhac hen")
    check(try JSONDecoder().decode(History.self, from: JSONEncoder().encode(bundle)) == bundle, "ma hoa goi roi doc lai")

    var unread = Chat(peer: old.peer)
    unread.lines = [ChatLine(id: "n", kind: .notice, text: unreadableNotice, seq: 1),
                    ChatLine(id: "m", kind: .notice, text: unreadableNotice, seq: 9)]
    var after = ["p": unread]
    bundle.merge(into: &after)
    check(after["p"]!.lines.map(\.id) == ["1", "2", "3", "m"], "bo dong khong doc duoc da co lich su")
    var fresh = Chat(peer: old.peer)
    fresh.lines = [line("vao may moi", 3, .notice), line("3", 3), line("4", 4), line("dang gui", nil, .mine)]
    fresh.unread = 1
    fresh.lastSeq = 4
    let folder = root.appendingPathComponent("history")
    var snapshot = Snapshot()
    snapshot.chats = ["p": fresh]
    var store: Store? = try Store(directory: folder, userId: "u", keys: keys)
    try store!.save(snapshot)

    bundle.merge(into: &snapshot.chats)
    let merged = snapshot.chats["p"]!
    check(merged.lines.map(\.id) == ["1", "2", "vao may moi", "3", "4", "dang gui"], "tin cu chen dung cho")
    check(merged.lines[3].recalled == true, "thu hoi o may cu duoc giu")
    check(merged.unread == 1 && merged.lastSeq == 4, "khong doi moc dong bo va chua doc")
    check(merged.pinned == true && merged.draft == nil, "lay ghim, khong lay nhap")
    check(snapshot.chats["la"] == nil, "khong tao hoi thoai may moi khong thay")
    let once = snapshot.chats
    bundle.merge(into: &snapshot.chats)
    check(snapshot.chats == once, "gop hai lan khong trung")

    try store!.save(snapshot)
    store = nil
    let reopened = try Store(directory: folder, userId: "u", keys: keys).load()!
    check(reopened.chats["p"]?.lines == merged.lines, "mo lai van dung thu tu")
}
