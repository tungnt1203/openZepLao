import Foundation
@testable import OpenZelKit

/// Trả lời, cảm xúc, thu hồi, xoá, ghim hội thoại.
func messageActionFlow(_ world: World) async throws {
    let a = world.a, bUser = world.bUser, phoneB = world.phoneB
    var b = world.b
    defer { world.b = b }
    let c: Session = world.c
    try await b.sync()
    try await a.send("tin goc", to: bUser)
    await eventually("B nhan tin goc") { await texts(b, a.me.id).last == "tin goc" }
    let original = await chat(b, a.me.id)!.lines.last!
    try await b.send("tra loi tin goc", to: a.me, replyingTo: original)
    await eventually("A nhan tra loi co trich dan") {
        let last = await chat(a, bUser.id)?.lines.last
        return last?.reply == Quote(id: original.id, from: a.me.id, text: "tin goc")
    }
    let unreadBefore = await chat(a, bUser.id)?.unread
    let countBefore = await chat(a, bUser.id)?.lines.count
    try await b.react("❤️", to: original.id, peer: a.me)
    check(await line(b, a.me.id, original.id)?.reactions == [bUser.id: "❤️"], "may gui thay cam xuc")
    await eventually("A thay cam xuc") { await line(a, bUser.id, original.id)?.reactions == [bUser.id: "❤️"] }
    check(await chat(a, bUser.id)?.lines.count == countBefore, "cam xuc khong thanh dong moi")
    check(await chat(a, bUser.id)?.unread == unreadBefore, "cam xuc khong tinh chua doc")
    try await b.react("", to: original.id, peer: a.me)
    await eventually("bo cam xuc") { await line(a, bUser.id, original.id)?.reactions == nil }

    // Nguoi nhan khong thu hoi duoc tin cua nguoi gui.
    try await b.recall(original.id, peer: a.me)
    try await a.sync()
    check(await line(a, bUser.id, original.id)?.text == "tin goc", "khong thu hoi duoc tin cua nguoi khac")
    check(await line(b, a.me.id, original.id)?.text == "tin goc", "may goi cung giu nguyen")
    try await a.recall(original.id, peer: bUser)
    check(await line(a, bUser.id, original.id)?.recalled == true, "thu hoi o may gui")
    await eventually("thu hoi o may nhan") {
        let target = await line(b, a.me.id, original.id)
        let quote = await chat(b, a.me.id)?.lines.compactMap(\.reply).last
        return target?.recalled == true && target?.text != "tin goc" && quote?.text == target?.text
    }

    // Khoa nhom doi trong luc cam xuc va tra loi con cho gui: van giu nguyen loai.
    try await a.send("de tha cam xuc", to: bUser)
    await eventually("B nhan") { await texts(b, a.me.id).last == "de tha cam xuc" }
    let kept = await chat(a, bUser.id)!.lines.last!
    a.dropConnection()
    try? await a.react("👍", to: kept.id, peer: bUser)
    try? await a.send("tra loi luc mat mang", to: bUser, replyingTo: kept)
    await b.logout()
    let fourthB = try await signIn(phoneB, "b4")
    try await a.connect()
    await eventually("gui lai tra loi sau khi doi khoa") {
        await chat(fourthB, a.me.id)?.lines.last?.reply?.id == kept.id
    }
    check(await line(a, bUser.id, kept.id)?.reactions == [a.me.id: "👍"], "cam xuc cho gui van den")
    await fourthB.logout()
    b = try await signIn(phoneB, "b")
    try await a.sync()

    try await a.deleteLine(kept.id, peerId: bUser.id)
    check(await line(a, bUser.id, kept.id) == nil, "xoa o may nay")
    try await a.sync()
    check(await line(a, bUser.id, kept.id) == nil, "dong bo khong keo tin da xoa ve")
    check(await line(b, a.me.id, kept.id) != nil, "nguoi kia van con")

    try await a.send("cho C", to: c.me)
    try await a.send("moi hon", to: bUser)
    try await a.setPinned(true, peerId: c.me.id)
    try await a.setMuted(true, peerId: c.me.id)
    check(await a.chats().first?.id == c.me.id, "hoi thoai ghim dung dau")
    try await a.sync()
    let mutedFlag = await chat(a, c.me.id)?.muted
    let pinnedFlag = await chat(a, c.me.id)?.pinned
    let ok = mutedFlag == true && pinnedFlag == true
    check(ok, "dong bo giu ghim va tat thong bao")
    try await a.setPinned(false, peerId: c.me.id)
    check(await a.chats().first?.id == bUser.id, "bo ghim thi xep theo thoi gian")

    // Tim trong moi hoi thoai.
    let hits = Chat.search(await a.chats(), "MOI HON")
    check(hits.map(\.chat.id) == [bUser.id] && hits[0].line.text == "moi hon", "tim tin o moi hoi thoai")
    check(Chat.search(await a.chats(), "").isEmpty, "chua go gi thi khong co ket qua")

    // Luu tru: co tin moi thi quay lai, tru khi da tat thong bao.
    try await a.setArchived(true, peerId: bUser.id)
    try await a.sync()
    check(await chat(a, bUser.id)?.archived == true, "dong bo giu luu tru")
    try await b.sync()
    try await b.send("goi lai", to: a.me)
    try await a.sync()
    check(await chat(a, bUser.id)?.archived == nil, "tin moi dua hoi thoai ve")
    try await a.setArchived(true, peerId: bUser.id)
    try await a.setMuted(true, peerId: bUser.id)
    try await b.send("lan nua", to: a.me)
    try await a.sync()
    check(await chat(a, bUser.id)?.archived == true, "tat thong bao thi van nam trong luu tru")
    try await a.setArchived(false, peerId: bUser.id)
    try await a.setMuted(false, peerId: bUser.id)

    for content in [Content.reply("x", Quote(id: "1", from: "2", text: "y")), .react(target: "1", emoji: "👍"), .recall(target: "1")] {
        check(Content(decoding: try content.encoded()) == content, "doc lai noi dung moi: \(content)")
    }
}
