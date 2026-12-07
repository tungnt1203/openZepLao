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
    for session in [a, b] { await session.logout() }
}
