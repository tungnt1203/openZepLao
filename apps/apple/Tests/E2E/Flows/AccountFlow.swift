import Foundation
@testable import OpenZelKit

/// Báo cáo và xoá tài khoản. Chạy cuối cùng vì xoá tài khoản A.
func accountFlow(_ world: World, group: User) async throws {
    let a = world.a, b = world.b
    try await a.unblock(b.me.id)
    try await b.unblock(a.me.id)
    try await a.addFriend(b.me.id)
    try await b.addFriend(a.me.id)
    try await a.createPost("bai cua a", images: [])
    let post = try await b.posts(author: a.me.id)[0]
    try await b.report(postId: post.id, reason: .spam)
    try await b.report(userId: a.me.id, reason: .harassment)
    check((try? await a.report(postId: post.id, reason: .spam)) == nil, "khong tu bao cao minh")

    try await b.sync()
    check((try? await a.deleteAccount(password: "sai-mat-khau")) == nil, "sai mat khau thi khong xoa")
    check(try await b.posts(author: a.me.id).count == 1, "tai khoan con nguyen")

    try await a.deleteAccount(password: "mat-khau-moi")
    check(try await !b.friends().friends.contains { $0.id == a.me.id }, "het la ban")
    check((try? await b.post(post.id)) == nil, "bai dang bi xoa")
    check((try? await a.friends()) == nil, "phien bi dang xuat")
    check((try? await b.addFriend(a.me.id)) == nil, "khong moi duoc tai khoan da xoa")
    try await b.sync()
    let chat = await b.chats().first { $0.id == group.id }
    check(chat?.members?.map(\.id) == [b.me.id] && chat?.member(b.me.id)?.admin == true, "nguoi con lai len truong nhom")
    try await b.send("con lai minh", to: group)
    check(await b.chats().first { $0.id == group.id }?.lines.last?.failed == nil, "nhom van gui duoc")

    // Nho dang nhap: mo lai khong can mat khau, tin cu con do.
    let folder = b.store.directory
    let before = await b.chats().count
    await b.close()
    let elsewhere = URL(string: "http://127.0.0.1:1")!
    check(try Session.resume(server: elsewhere, directory: folder, keys: keys) == nil, "server khac thi khong dung phien cu")
    guard let again = try Session.resume(server: server, directory: folder, keys: keys) else {
        return check(false, "mo lai phien da nho")
    }
    check(await again.chats().count == before && again.me.id == b.me.id, "mo lai thay tin cu ngay")
    try await again.connect()
    check(try await again.friends().friends.contains { $0.id == a.me.id } == false, "phien cu van goi duoc server")
    await again.logout()
    check(try Session.resume(server: server, directory: folder, keys: keys) == nil, "dang xuat thi quen phien")
}
