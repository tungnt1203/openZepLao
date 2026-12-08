import Foundation
@testable import OpenZelKit

/// Gửi nhận, mã an toàn, đã xem, đang gõ.
func messagingFlow(_ world: World) async throws {
    let a = world.a, bUser = world.bUser, phoneB = world.phoneB
    let b = world.b
    try await a.send("chao Binh", to: bUser)
    await eventually("B nhan tin realtime") { await texts(b, a.me.id) == ["chao Binh"] }
    check(await b.chats().first?.pending == true, "nguoi la nam o tin nhan cho")
    check(await chat(b, a.me.id)?.unread == 1, "dem tin chua doc")
    check(await chat(b, a.me.id)?.lines.last?.date.map { abs($0.timeIntervalSinceNow) < 60 } == true, "tin co gio gui")
    try await b.markRead(a.me.id)
    check(await chat(b, a.me.id)?.unread == nil, "mo xem thi het chua doc")
    check(Chat.contains("Đi ĂN không", "di an") && !Chat.contains("Đi ăn", "ngu"), "tim khong phan biet hoa thuong va dau")
    try await b.send("chao An", to: a.me)
    await eventually("A nhan tra loi") { await texts(a, bUser.id) == ["chao Binh", "chao An"] }

    let number = await chat(a, bUser.id)?.safetyNumber
    check(number != nil, "co ma an toan")
    check(await chat(b, a.me.id)?.safetyNumber == number, "hai ben cung ma an toan")
    try await a.markVerified(bUser.id, number: number!)

    do {
        _ = try await signIn(phoneB, "b")
        check(false, "mo hai lan phai bi tu choi")
    } catch {
        check((error as? APIError)?.code == "already_open", "khong mo mot tai khoan hai lan")
    }

    // Da nhan: may kia tai tin ve la bao, chua can mo xem.
    try await a.send("da nhan chua", to: bUser)
    await eventually("A thay B da nhan") {
        let mine = await chat(a, bUser.id)?.lines.last { $0.text == "da nhan chua" }?.seq
        let got = await chat(a, bUser.id)?.peerDeliveredSeq
        return mine != nil && got == mine
    }
    let last = await chat(a, bUser.id)!.lines.last { $0.text == "da nhan chua" }!.seq!
    check(await chat(a, bUser.id)!.peerReadSeq ?? 0 < last, "da nhan khong phai da xem")
    check(await chat(b, a.me.id)!.unread != nil, "da nhan khong lam het chua doc")

    // Da xem va dang go.
    func lastMine(_ session: Session, _ peer: String) async -> Int? {
        await chat(session, peer)?.lines.last { $0.kind == .mine }?.seq
    }
    try await a.markRead(bUser.id)
    await eventually("B biet A da xem") { await chat(b, a.me.id)?.peerReadSeq != nil }
    check(await chat(b, a.me.id)?.lines.allSatisfy { $0.kind != .notice } == true, "da xem khong hien thanh tin")
    b.sendsReadReceipts = false
    try await a.send("xem nhung khong bao", to: bUser)
    await eventually("B nhan tin") { await chat(b, a.me.id)?.unread != nil }
    let readBefore = await chat(a, bUser.id)?.peerReadSeq
    try await b.markRead(a.me.id)
    try await a.sync()
    check(await chat(a, bUser.id)?.peerReadSeq == readBefore, "tat da xem thi khong gui")
    b.sendsReadReceipts = true
    try await a.send("xem va bao", to: bUser)
    await eventually("B nhan tin tiep") { await chat(b, a.me.id)?.unread != nil }
    try await b.markRead(a.me.id)
    await eventually("A thay da xem dung moc") {
        let seen = await chat(a, bUser.id)?.peerReadSeq
        let mine = await lastMine(a, bUser.id)
        return seen != nil && seen == mine
    }
    check(await chat(a, bUser.id)?.unread == nil, "da xem khong tinh la tin chua doc")

    final class Flag: @unchecked Sendable { var from: String? }
    let flag = Flag()
    a.onTyping = { _, user in flag.from = user }
    await b.sendTyping(to: a.me.id)
    await eventually("A thay B dang go") { flag.from == bUser.id }
}
