import Foundation
@testable import OpenZelKit

/// Tin tự xoá. Chạy trước khi xoá tài khoản A; trả nhóm để flow sau dùng lại.
func timerFlow(_ world: World) async throws -> User {
    let a = world.a, b = world.b
    // Flow chan nguoi dung chay truoc: ket ban lai.
    try await a.unblock(b.me.id)
    try await b.unblock(a.me.id)
    try await a.addFriend(b.me.id)
    try await b.addFriend(a.me.id)
    let group = try await a.createGroup(name: "tu xoa", members: [b.me.id])
    try await a.send("giu lai", to: group)
    try await b.sync()
    check((try? await b.setTimer(86_400, peerId: group.id)) == nil, "thanh vien thuong khong dat duoc")
    check((try? await a.setTimer(5, peerId: group.id)) == nil, "chi nhan cac muc co san")
    try await a.setTimer(86_400, peerId: group.id)
    try await b.sync()
    check(await chat(b, group.id)?.timer == 86_400, "ben kia biet thoi han")
    check(await chat(b, group.id)?.lines.last?.kind == .notice, "bao ai vua bat")

    try await a.send("se bien mat", to: group)
    try await b.sync()
    let mine = await chat(a, group.id)?.lines.last
    let theirs = await chat(b, group.id)?.lines.last
    check(mine?.expiresAt != nil && theirs?.expiresAt != nil, "ca hai may co han")
    try await b.send("tra loi", to: group, replyingTo: theirs)
    let later = Date().addingTimeInterval(2 * 86_400)
    try await a.expire(now: later)
    try await b.expire(now: later)
    for session in [a, b] {
        let lines = await chat(session, group.id)?.lines ?? []
        check(lines.contains { $0.text == "giu lai" }, "tin cu truoc khi bat van con")
        check(!lines.contains { $0.text.contains("se bien mat") || $0.reply?.text.contains("se bien mat") == true },
              "tin het han va doan trich deu mat")
    }
    try await a.setTimer(nil, peerId: group.id)
    try await a.send("lai giu", to: group)
    check(await chat(a, group.id)?.lines.last?.expiresAt == nil, "tat roi thi tin khong co han")
    return group
}
