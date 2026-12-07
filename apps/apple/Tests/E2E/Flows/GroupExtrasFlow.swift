import Foundation
@testable import OpenZelKit

/// Ảnh nhóm, ghim tin, nhắc tên, đổi tên, xoá và thêm lại người.
func groupExtrasFlow(_ world: World, group: User, fromA: ChatLine, stranger: Session) async throws {
    let a = world.a, b = world.b
    let c: Session = world.c
    // Anh nhom: truong, pho doi duoc; chi thanh vien xem.
    let groupPhoto = Data(base64Encoded:
        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==")!
    try await b.setGroupAvatar(groupPhoto, groupId: group.id)
    await eventually("A thay anh nhom") { await chat(a, group.id)?.avatar != nil }
    let groupPicture = try await a.groupAvatar(group.id)
    check(groupPicture.starts(with: [0xFF, 0xD8, 0xFF]), "anh nhom la jpeg")
    check((try? await stranger.groupAvatar(group.id)) == nil, "nguoi ngoai khong xem duoc anh nhom")
    check((try? await stranger.setGroupAvatar(nil, groupId: group.id)) == nil, "nguoi ngoai khong doi duoc anh nhom")
    try await a.setGroupAvatar(nil, groupId: group.id)
    await eventually("xoa anh nhom") { await chat(b, group.id)?.avatar == nil }

    // Ghim tin chung trong nhom, toi da 3.
    func pins(_ session: Session) async -> [String] { await chat(session, group.id)?.pinnedLines.map(\.text) ?? [] }
    try await b.pin(fromA.id, on: true, peer: group)
    check(await pins(b) == [fromA.text], "may ghim thay tin ghim")
    await eventually("nguoi khac thay tin ghim") {
        let one = await pins(a)
        let two = await pins(c)
        return one == [fromA.text] && two == [fromA.text]
    }
    check(await chat(a, group.id)?.lines.last?.text == "Binh đã ghim một tin nhắn", "co thong bao ghim")
    try await b.pin(fromA.id, on: false, peer: group)
    await eventually("bo ghim") { await pins(a) == [] }
    for text in ["g1", "g2", "g3", "g4"] {
        try await a.send(text, to: group)
        try await a.pin(await chat(a, group.id)!.lines.last { $0.text == text }!.id, on: true, peer: group)
    }
    check(await pins(a) == ["g2", "g3", "g4"], "chi giu 3 tin ghim moi nhat")
    try await a.recall(await chat(a, group.id)!.lines.last { $0.text == "g4" }!.id, peer: group)
    await eventually("thu hoi thi het ghim") { await pins(b) == ["g2", "g3"] }

    // Nhac ten.
    let names = ["An", "An Nhien", "Binh"]
    check(Mentions.ranges(in: "@An Nhien oi @An, @Andy a@b", names: names).map(\.name).sorted() == ["An", "An Nhien"],
          "nhan dung ten duoc nhac")
    check(Mentions.suggestions(for: "chao @bi", names: names) == ["Binh"], "goi y theo chu dang go")
    check(Mentions.suggestions(for: "mail@b", names: names).isEmpty, "email khong phai nhac ten")
    check(Mentions.complete("chao @bi", with: "Binh") == "chao @Binh ", "dien ten")
    check(Mentions.suggestions(for: "chao @Binh ", names: names).isEmpty, "chon xong thi thoi goi y")
    check(Content(decoding: try Content.pin(target: "1", on: false).encoded()) == .pin(target: "1", on: false), "doc lai tin ghim")

    try await a.renameGroup(group.id, to: "Ten moi")
    await eventually("B thay ten moi") { await chat(b, group.id)?.peer.display_name == "Ten moi" }
    try await a.removeMember(c.me.id, from: group.id)
    try await a.send("khong co C", to: group)
    check(await chat(a, group.id)?.lines.last?.seq != nil, "gui duoc ngay sau khi xoa nguoi")
    await eventually("B nhan sau khi xoa C") { await texts(b, group.id).last == "khong co C" }
    try await c.sync()
    check(await chat(c, group.id)?.left == true, "C biet minh khong con trong nhom")
    check(await !texts(c, group.id).contains("khong co C"), "C khong nhan tin moi")
    do {
        try await c.send("van gui", to: group)
        check(false, "nguoi bi xoa khong gui duoc")
    } catch { check((error as? APIError)?.code == "cannot_send", "nguoi bi xoa khong gui duoc") }

    try await a.addMember(c.me.id, to: group.id)
    try await c.sync()
    try await a.send("C quay lai", to: group)
    await eventually("C vao lai doc duoc tin moi") {
        try? await c.sync()
        let all = await texts(c, group.id)
        return all.last == "C quay lai" && !all.contains("khong co C")
    }
}
