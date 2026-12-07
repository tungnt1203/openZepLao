import Foundation
@testable import OpenZelKit

/// Phó nhóm, link mời, duyệt, chỉ trưởng phó gửi. Trả về người ngoài nhóm.
func groupAdminFlow(_ world: World, group: User) async throws -> Session {
    let a = world.a, bUser = world.bUser
    let b = world.b
    try await a.setDeputy(true, userId: bUser.id, in: group.id)
    await eventually("B thanh pho nhom") { await chat(b, group.id)?.member(bUser.id)?.deputy == true }
    try await a.setGroupSettings(group.id, link: true)
    let linkCode = await chat(a, group.id)!.linkCode!
    check(FriendCode.groupCode(from: FriendCode.groupText(for: linkCode)) == linkCode
        && FriendCode.userId(from: FriendCode.groupText(for: linkCode)) == nil, "link nhom khac ma ket ban")
    let phoneStranger = newPhone()
    try await Session.register(server: server, phone: phoneStranger, password: "mat-khau-thu", name: "La")
    let stranger = try await signIn(phoneStranger, "stranger")
    let asked = try await stranger.joinGroup(code: linkCode)
    check(asked.pending, "xin vao thi cho duyet")
    check(await chat(stranger, group.id) == nil, "chua duyet thi chua thay nhom")
    await eventually("pho nhom thay yeu cau") { await chat(b, group.id)?.requests?.map(\.id) == [stranger.me.id] }
    try await b.approve(stranger.me.id, in: group.id)
    await eventually("duoc duyet thi thay nhom") { await chat(stranger, group.id)?.members?.count ?? 0 > 1 }
    try await a.send("chao nguoi moi", to: group)
    await eventually("nguoi moi doc duoc tin") { await texts(stranger, group.id).last == "chao nguoi moi" }
    try await a.setGroupSettings(group.id, adminsOnly: true)
    await eventually("nguoi moi biet khong duoc gui") {
        await chat(stranger, group.id)?.isReadOnly(for: stranger.me.id) == true
    }
    try await stranger.send("khong duoc gui", to: group)
    check(await chat(stranger, group.id)?.lines.last?.failed == "admins_only", "thanh vien thuong bi chan gui")
    try await b.send("pho nhom gui duoc", to: group)
    await eventually("pho nhom van gui duoc") { await texts(stranger, group.id).last == "pho nhom gui duoc" }
    try await a.setGroupSettings(group.id, adminsOnly: false, link: false)
    try await b.removeMember(stranger.me.id, from: group.id)
    await eventually("pho nhom xoa duoc thanh vien thuong") { await chat(stranger, group.id)?.left == true }
    try await a.sync()
    try await a.send("sau khi xoa nguoi la", to: group)
    await eventually("nhom van gui nhan binh thuong") { await texts(b, group.id).last == "sau khi xoa nguoi la" }
    return stranger
}
