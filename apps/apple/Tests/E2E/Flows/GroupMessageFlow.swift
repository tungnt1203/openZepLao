import Foundation
@testable import OpenZelKit

/// Sửa tin, nháp, nhắc hẹn, sticker, link, gộp ảnh.
func groupMessageFlow(_ world: World, group: User) async throws {
    let a = world.a, b = world.b
    try await a.send("hen 3 gio", to: group)
    await eventually("B nhan tin se sua") { await texts(b, group.id).last == "hen 3 gio" }
    let editId = await chat(b, group.id)!.lines.last!.id
    try await b.send("ok", to: group, replyingTo: await line(b, group.id, editId))
    try await a.sync()
    try await a.edit(editId, text: "hen 4 gio", peer: group)
    await eventually("B thay tin da sua") {
        let edited = await line(b, group.id, editId)
        return edited?.text == "hen 4 gio" && edited?.edited == true
    }
    check(await chat(b, group.id)?.lines.last?.reply?.text == "hen 4 gio", "phan trich doi theo")
    try await b.edit(editId, text: "bi sua trom", peer: group)
    try await a.sync()
    check(await line(a, group.id, editId)?.text == "hen 4 gio", "khong sua duoc tin cua nguoi khac")
    check(await line(b, group.id, editId)?.text == "hen 4 gio", "may nguoi sua trom cung khong doi")

    // Nhap, nhan, nhac hen: chi tren may nay.
    try await b.setDraft("dang go do", peerId: group.id)
    check(await chat(b, group.id)?.draft == "dang go do", "luu nhap")
    try await b.setDraft("  ", peerId: group.id)
    check(await chat(b, group.id)?.draft == nil, "nhap trang thi xoa")
    try await b.setLabel("Công việc", peerId: group.id)
    check(await chat(b, group.id)?.label == "Công việc", "gan nhan")
    try await b.setReminder(Date(timeIntervalSinceNow: 60), lineId: editId, peerId: group.id)
    check(await chat(b, group.id)?.reminders(at: Date()).isEmpty == true, "chua den gio thi chua nhac")
    check(await chat(b, group.id)?.reminders(at: Date(timeIntervalSinceNow: 120)).map(\.id) == [editId], "den gio thi nhac")
    try await a.recall(editId, peer: group)
    await eventually("thu hoi thi bo nhac va dau da sua") {
        let gone = await line(b, group.id, editId)
        return gone?.recalled == true && gone?.remindAt == nil && gone?.edited == nil
    }

    // Sticker, link, gop anh.
    try await a.sendSticker("🐶", to: group)
    await eventually("B nhan sticker") {
        let last = await chat(b, group.id)?.lines.last
        return last?.sticker == true && last?.text == "🐶"
    }
    let stickerId = await chat(a, group.id)!.lines.last!.id
    try await a.edit(stickerId, text: "sua sticker", peer: group)
    check(await line(a, group.id, stickerId)?.text == "🐶", "khong sua duoc sticker")
    check(Content(decoding: Data(#"{"v":1,"type":"sticker","sticker":"dai qua"}"#.utf8)) == .unsupported,
          "sticker sai bi bo qua")
    check(Timeline.links(in: "xem https://example.com/a?b=1 va file:///etc/hosts, ssh://may").map(\.url.absoluteString)
        == ["https://example.com/a?b=1"], "chi nhan link web")
    func photo(_ id: String, _ seconds: Double, image: Bool = true) -> ChatLine {
        let file = FileRef(id: id, key: Data(), sha256: Data(), name: image ? "a.jpg" : "a.pdf", size: 1)
        return ChatLine(id: id, kind: .mine, text: "", date: Date(timeIntervalSince1970: 1_000_000 + seconds), file: file)
    }
    check(Timeline.albums([photo("1", 0), photo("2", 5), photo("3", 9, image: false), photo("4", 12), photo("5", 900)])
        .map { $0.map(\.id) } == [["1", "2"], ["3"], ["4"], ["5"]], "gop anh lien nhau")
}
