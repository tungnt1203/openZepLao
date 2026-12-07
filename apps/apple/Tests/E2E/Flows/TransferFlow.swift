import CryptoKit
import Foundation
@testable import OpenZelKit

/// Chuyển lịch sử sang máy mới qua server thật.
/// Trả về số điện thoại hai tài khoản, đã trò chuyện với nhau.
func transferFlow() async throws -> (String, String) {
    let (phone, friendPhone) = (newPhone(), newPhone())
    try await Session.register(server: server, phone: phone, password: "mat-khau-thu", name: "Chuyen")
    try await Session.register(server: server, phone: friendPhone, password: "mat-khau-thu", name: "Ban")
    let old = try await signIn(phone, "transfer-old")
    let friend = try await signIn(friendPhone, "transfer-friend")
    let friendUser = try await old.find(phone: friendPhone)
    try await old.send("tin truoc khi co may moi", to: friendUser)
    await eventually("ban nhan duoc") { await texts(friend, old.me.id).count == 1 }
    try await friend.send("tra loi truoc do", to: old.me)
    await eventually("may cu nhan tra loi") { await texts(old, friendUser.id).count == 2 }
    let cloud = try await old.openCloud()
    try await old.send("ghi chu cu", to: cloud)

    let new = try await signIn(phone, "transfer-new")
    check(await texts(new, friendUser.id).isEmpty, "may moi chua co lich su")
    check(try await new.historyOffer() == nil, "khong co yeu cau thi khong moi")

    let receiver = try await new.requestHistory()
    check(try await new.historyOffer() == nil, "may moi khong tu nhan")
    check(try await new.code(for: receiver) == nil, "chua co may nhan thi chua co ma")
    guard let offer = try await old.historyOffer() else { fatalError("may cu thay yeu cau") }
    let sender = try await old.accept(offer)
    check(try await old.code(for: sender) == nil, "chua mo khoa thi chua co ma")
    let shown = try await new.code(for: receiver)
    let matching = try await old.code(for: sender)
    check(shown?.count == 6 && shown == matching, "hai may cung ma 6 so")
    check(try await new.receiveHistory(receiver) == false, "chua gui thi chua nhan")
    // Phần nhỏ để thử gói nhiều phần.
    try await old.sendHistory(sender, partSize: 200)
    check(try await new.receiveHistory(receiver), "may moi nhan goi")
    check(await texts(new, friendUser.id) == ["tin truoc khi co may moi", "tra loi truoc do"], "co lich su chat")
    check(await texts(new, cloud.id) == ["ghi chu cu"], "co ghi chu trong cloud")
    check(try await old.historyOffer() == nil, "xong thi het yeu cau")
    try await friend.send("tin sau khi chuyen", to: old.me)
    await eventually("tin moi noi tiep lich su") {
        let all = await texts(new, friendUser.id)
        return all.count == 3 && all.last == "tin sau khi chuyen"
    }

    // Server tráo khoá máy mới: mã băm không khớp thì máy cũ dừng và huỷ.
    let forged = try await new.requestHistory()
    guard let second = try await old.historyOffer() else { fatalError("may cu thay yeu cau moi") }
    let careful = try await old.accept(second)
    let fake = Curve25519.KeyAgreement.PrivateKey().publicKey.rawRepresentation
    _ = try await new.api.request("PUT", "/v1/transfers/\(forged.id)/new-key", body: ["key": fake])
    do {
        _ = try await old.code(for: careful)
        check(false, "khoa khong khop phai dung")
    } catch { check((error as? APIError)?.code == "key_mismatch", "khoa khong khop thi dung") }
    check((try? await new.code(for: forged)) == nil, "yeu cau da bi huy")
    for session in [old, new, friend] { await session.logout() }
    return (phone, friendPhone)
}
