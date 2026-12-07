import Foundation
@testable import OpenZelKit

/// Tạo nhóm, thêm người, file, đã xem, bình chọn. Trả về nhóm và một tin của A.
func groupFlow(_ world: World) async throws -> (group: User, fromA: ChatLine) {
    let a = world.a, bUser = world.bUser
    let b = world.b
    var c: Session = world.c
    let phoneC = world.phoneC
    defer { world.c = c }
    try await a.addFriend(c.me.id)
    try await c.addFriend(a.me.id)
    let group = try await a.createGroup(name: "Nhom thu", members: [bUser.id])
    try await a.send("chao nhom", to: group)
    await eventually("B nhan tin nhom") {
        try? await b.sync()
        return await texts(b, group.id) == ["chao nhom"]
    }
    check(await chat(b, group.id)?.lines.last?.sender == a.me.id, "tin nhom co nguoi gui")
    check(await chat(b, group.id)?.members?.count == 2, "danh sach thanh vien")
    try await b.send("chao lai", to: group)
    await eventually("A nhan trong nhom") { await texts(a, group.id).last == "chao lai" }

    // C dang offline luc duoc them.
    await c.logout()
    try await a.addMember(c.me.id, to: group.id)
    try await a.send("gui luc C offline", to: group)
    c = try await signIn(phoneC, "c")
    await eventually("C vao nhom") {
        try? await c.sync()
        return await chat(c, group.id)?.members?.count == 3
    }
    try await a.send("co C roi", to: group)
    await eventually("C doc duoc tin moi, khong thay tin cu") {
        try? await c.sync()
        return await texts(c, group.id) == ["gui luc C offline", "co C roi"]
    }
    await eventually("B cung nhan") { await texts(b, group.id).last == "co C roi" }
    let fromA = await chat(c, group.id)!.lines.last!
    try await c.recall(fromA.id, peer: group)
    try await c.react("👍", to: fromA.id, peer: group)
    await eventually("khong thu hoi duoc tin nguoi khac trong nhom") {
        let target = await line(b, group.id, fromA.id)
        return target?.reactions == [c.me.id: "👍"] && target?.recalled != true
    }
    try await c.sendFile(secret, name: "nhom.txt", to: group)
    await eventually("B nhan file nhom") { await lastFile(b, group.id)?.name == "nhom.txt" }
    check(try await b.fileData(await lastFile(b, group.id)!) == secret, "B tai duoc file nhom")

    // Da xem va dang go trong nhom.
    try await b.markRead(group.id)
    try await a.send("ai xem roi", to: group)
    await eventually("B nhan tin de xem") { await texts(b, group.id).last == "ai xem roi" }
    try await b.markRead(group.id)
    await eventually("A biet B da xem tin trong nhom") {
        guard let mine = await chat(a, group.id), let seq = mine.lines.last(where: { $0.kind == .mine })?.seq
        else { return false }
        return mine.readers(of: seq) == ["Binh"]
    }
    final class Typed: @unchecked Sendable { var chat: String?; var user: String? }
    let typed = Typed()
    a.onTyping = { typed.chat = $0; typed.user = $1 }
    await b.sendTyping(to: group.id)
    await eventually("A thay B dang go trong nhom") { typed.chat == group.id && typed.user == bUser.id }

    // Binh chon.
    try await a.createPoll("An gi?", options: ["Pho", "Bun"], in: group)
    await eventually("B nhan binh chon") { await chat(b, group.id)?.lines.last?.poll?.options == ["Pho", "Bun"] }
    let pollId = await chat(b, group.id)!.lines.last!.id
    func poll(_ session: Session) async -> Poll? { await line(session, group.id, pollId)?.poll }
    try await b.vote([1, 0, 1], on: pollId, in: group)
    try await c.sync()
    try await c.vote([1], on: pollId, in: group)
    await eventually("moi nguoi thay phieu") {
        let result = await poll(a)
        return result?.count(0) == 1 && result?.count(1) == 2 && result?.votes[bUser.id] == [0, 1]
    }
    try await b.vote([5], on: pollId, in: group)
    try await b.vote([], on: pollId, in: group)
    await eventually("bo phieu") {
        let result = await poll(a)
        return result?.count(1) == 1 && result?.votes[bUser.id] == nil
    }
    do {
        try await a.createPoll("x", options: ["mot"], in: group)
        check(false, "binh chon thieu lua chon phai bi tu choi")
    } catch { check((error as? APIError)?.code == "invalid_poll", "binh chon thieu lua chon bi tu choi") }
    check(Content(decoding: Data(#"{"v":1,"type":"poll","question":"q","options":["1"]}"#.utf8)) == .unsupported,
          "binh chon sai tu app khac bi bo qua")
    return (group, fromA)
}
