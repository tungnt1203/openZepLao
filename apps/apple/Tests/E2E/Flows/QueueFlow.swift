import Foundation
@testable import OpenZelKit

/// Chặn các yêu cầu có địa chỉ chứa `blocked`, như thể mạng lỗi riêng chỗ đó.
final class Blocker: URLProtocol {
    nonisolated(unsafe) static var blocked = ""

    override class func canInit(with request: URLRequest) -> Bool {
        !blocked.isEmpty && request.url?.absoluteString.contains(blocked) == true
    }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() { client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet)) }
    override func stopLoading() {}
}

/// Hàng chờ gửi, thu hồi file, và báo thay đổi bạn bè.
/// Dùng lại hai tài khoản của `transferFlow`, để không ăn vào hạn mức gửi của A.
func queueFlow(_ accounts: (String, String)) async throws {
    let a = try await signIn(accounts.0, "transfer-old")
    let b = try await signIn(accounts.1, "transfer-friend")
    let bUser = b.me

    // Một hội thoại chưa vào lại được nhóm không được giữ tin của hội thoại khác.
    let cloud = try await a.openCloud()
    try await a.send("truoc khi ket", to: cloud)
    try await a.queue.run {
        try a.append(.text("tin bi ket"), peerId: cloud.id, id: a.newId())
        let item = a.data.outbox.removeLast()
        a.data.outbox.append(Outgoing(
            peerId: item.peerId, clientMsgId: item.clientMsgId, epoch: 999,
            ciphertext: item.ciphertext, content: item.content))
        a.data.chats[cloud.id]?.joined = false
    }
    URLProtocol.registerClass(Blocker.self)
    Blocker.blocked = "\(cloud.id)/group-info"
    try? await a.send("di duong khac", to: bUser)
    await eventually("tin hoi thoai khac van di") { await texts(b, a.me.id).last == "di duong khac" }
    Blocker.blocked = ""
    URLProtocol.unregisterClass(Blocker.self)
    try await a.connect()
    await eventually("tin bi ket gui duoc sau do") {
        let line = await chat(a, cloud.id)?.lines.last { $0.text == "tin bi ket" }
        return line?.seq != nil
    }

    // Thu hồi tin file thì server bỏ luôn file.
    try await a.sendFile(Data("file se thu hoi".utf8), name: "thu-hoi.txt", to: bUser)
    await eventually("B nhan file se thu hoi") { await lastFile(b, a.me.id)?.name == "thu-hoi.txt" }
    let file = await lastFile(b, a.me.id)!
    let id = await chat(a, bUser.id)!.lines.last { $0.file?.id == file.id }!.id
    try await a.recall(id, peer: bUser)
    check((try? await b.fileData(file)) == nil, "file da thu hoi khong con tren server")

    // Lời mời kết bạn được báo ngay, không phải chờ app hỏi lại.
    final class Told: @unchecked Sendable { var yes = false }
    let told = Told()
    b.onSocial = { told.yes = true }
    try await a.addFriend(b.me.id)
    await eventually("ban be duoc bao ngay") { told.yes }
    b.onSocial = nil
    // Mat mang truoc khi tin kip vao hang cho: khong duoc mat chu vua go.
    let nobody = User(id: UUID().uuidString.lowercased(), display_name: "Chua tung nhan")
    URLProtocol.registerClass(Blocker.self)
    Blocker.blocked = "/v1/conversations"
    try? await a.send("chu vua go", to: nobody)
    let kept = await chat(a, nobody.id)?.lines.last
    check(kept?.text == "chu vua go" && kept?.failed != nil, "tin khong gui duoc van con, co danh dau loi")
    // Tai file len loi: file van nam trong khung chat.
    Blocker.blocked = "/v1/files"
    try? await a.sendFile(Data("file quan trong".utf8), name: "giu.txt", to: bUser)
    let stuck = await chat(a, bUser.id)?.lines.last
    check(stuck?.file?.name == "giu.txt" && stuck?.failed != nil, "file tai len loi van con")
    // Gui lai khi van mat mang: khong mat, khong nhan doi.
    try? await a.resend(stuck!.id, peer: bUser)
    let again = await chat(a, bUser.id)!.lines.filter { $0.file?.name == "giu.txt" }
    check(again.count == 1 && again[0].failed != nil, "gui lai van loi thi file con nguyen")
    Blocker.blocked = ""
    URLProtocol.unregisterClass(Blocker.self)
    try await a.resend(again[0].id, peer: bUser)
    await eventually("gui lai file thanh cong") { await lastFile(b, a.me.id)?.name == "giu.txt" }
    let delivered = await lastFile(b, a.me.id)!
    check(try await b.fileData(delivered) == Data("file quan trong".utf8), "noi dung file dung")
    check(await chat(a, bUser.id)!.lines.allSatisfy { $0.failed == nil }, "het dong loi")
    for session in [a, b] { await session.logout() }
}
