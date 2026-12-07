import Foundation
@testable import OpenZelKit

/// Gửi file và ảnh.
func fileFlow(_ world: World, newB: Session) async throws {
    let a = world.a, bUser = world.bUser
    let b = world.b
    try await a.addFriend(bUser.id)
    try await newB.addFriend(a.me.id)
    let secret = Data(String(repeating: "noi dung file bi mat ", count: 50_000).utf8)
    try await a.sendFile(secret, name: "ghi chu.txt", to: bUser)
    await eventually("ca hai may cua B nhan file") {
        let one = await lastFile(b, a.me.id)
        let two = await lastFile(newB, a.me.id)
        return one?.name == "ghi chu.txt" && two == one
    }
    let received = await lastFile(b, a.me.id)!
    check(try await b.fileData(received) == secret, "tai va giai ma dung noi dung")
    let cached = root.appendingPathComponent("b/files/\(received.id)")
    check(try Data(contentsOf: cached).range(of: Data("noi dung file".utf8)) == nil, "ban luu tren may da ma hoa")
    try Data("bi sua".utf8).write(to: cached)
    check(try await b.fileData(received) == secret, "ban luu bi sua thi tai lai")
    let forged = FileRef(id: received.id, key: received.key, sha256: Data(count: 32), name: "x", size: 1)
    do {
        _ = try await b.fileData(forged)
        check(false, "file sai ma bam phai bi tu choi")
    } catch { check((error as? APIError)?.code == "bad_file", "file sai ma bam bi tu choi") }
    let escape = FileRef(id: "../../x", key: received.key, sha256: received.sha256, name: "x", size: 1)
    check((try? await b.fileData(escape)) == nil, "id file khong hop le bi tu choi")

    let photo = jpegWithLocation()
    check(hasLocation(photo), "anh mau co vi tri")
    try await b.sendFile(photo, name: "anh.jpg", to: a.me)
    await eventually("A nhan anh") { await lastFile(a, bUser.id)?.name == "anh.jpg" }
    check(!hasLocation(try await a.fileData(await lastFile(a, bUser.id)!)), "anh gui di khong con vi tri")
}
