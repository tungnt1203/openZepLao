import Foundation
@testable import OpenZelKit

/// Offline rồi đăng nhập máy thứ hai. Trả về máy thứ hai của B.
func multiDeviceFlow(_ world: World) async throws -> Session {
    let a = world.a, bUser = world.bUser, phoneB = world.phoneB
    var b = world.b
    defer { world.b = b }
    // B tat app, A gui, B mo lai tren cung may.
    await b.logout()
    for i in 1...3 { try await a.send("offline \(i)", to: bUser) }
    b = try await signIn(phoneB, "b")
    await eventually("nhan bu dung thu tu sau khi mo lai") {
        await texts(b, a.me.id) == ["chao Binh", "chao An", "da nhan chua", "xem nhung khong bao", "xem va bao", "offline 1", "offline 2", "offline 3"]
    }

    // B dang nhap may thu hai: ca hai may cung dung duoc.
    let newB = try await signIn(phoneB, "b2")
    check(try await newB.devices().count == 2, "co hai thiet bi")
    try await a.sync()
    try await a.send("gui ca hai may", to: bUser)
    await eventually("may thu nhat nhan duoc") { await texts(b, a.me.id).last == "gui ca hai may" }
    await eventually("may thu hai nhan duoc") { await texts(newB, a.me.id) == ["gui ca hai may"] }
    try await newB.send("tu may hai", to: a.me)
    await eventually("A nhan tu may hai") { await texts(a, bUser.id).last == "tu may hai" }
    await eventually("may mot thay tin may hai gui") {
        let line = await chat(b, a.me.id)?.lines.last
        return line?.text == "tu may hai" && line?.kind == .mine
    }
    await eventually("them may thi canh bao") { await chat(a, bUser.id)?.keyChanged == true }

    // Doc tren may nay thi may kia cung het chua doc.
    try await a.send("doc mot noi", to: bUser)
    await eventually("ca hai may bao chua doc") {
        let one = await chat(b, a.me.id)?.unread
        let two = await chat(newB, a.me.id)?.unread
        return one != nil && two != nil
    }
    try await b.markRead(a.me.id)
    await eventually("may kia cung het chua doc") { await chat(newB, a.me.id)?.unread == nil }
    return newB
}

/// Gỡ thiết bị, đổi khoá khi đang chờ gửi, bổ sung key package.
func deviceRemovalFlow(_ world: World, newB: Session) async throws {
    let a = world.a, bUser = world.bUser, phoneB = world.phoneB
    var b = world.b
    defer { world.b = b }
    func notices(_ session: Session, _ peer: String) async -> [String] {
        await chat(session, peer)?.lines.filter { $0.kind == .notice }.map(\.text) ?? []
    }
    check(await notices(a, bUser.id).contains("Binh vừa đăng nhập trên một thiết bị mới"), "A duoc bao Binh co thiet bi moi")
    check(await notices(b, a.me.id).contains("Bạn vừa đăng nhập trên một thiết bị khác"), "may cu cua B duoc bao")
    check(await chat(a, bUser.id)?.lastMessage?.kind != .notice, "xem truoc khong lay thong bao")

    // Go may thu nhat.
    try await newB.removeDevice(b.deviceId)
    do {
        try await b.sync()
        check(false, "may da go phai mat quyen")
    } catch {
        check((error as? APIError)?.code == "unauthorized", "may da go mat quyen")
    }
    await b.logout()
    await eventually("may da go bi xoa khoi nhom") {
        try? await a.sync()
        return await chat(a, bUser.id)?.safetyNumber == chat(newB, a.me.id)?.safetyNumber
    }
    try await a.send("sau khi go", to: bUser)
    await eventually("may con lai van nhan") { await texts(newB, a.me.id).last == "sau khi go" }

    // Dang nhap lai may da go: la thiet bi moi, giu lich su.
    b = try await signIn(phoneB, "b")
    try await a.sync()
    try await a.send("ve may cu", to: bUser)
    await eventually("may cu vao lai, giu lich su") {
        let lines = await texts(b, a.me.id)
        return lines.first == "chao Binh" && lines.last == "ve may cu" && !lines.contains("sau khi go")
    }

    // A mat mang, go 6 tin; trong luc do B doi may. Co mang lai phai gui du, dung thu tu.
    a.dropConnection()
    let queued = (1...6).map { "cho gui \($0)" }
    for text in queued { try? await a.send(text, to: bUser) }
    await b.logout()
    let thirdB = try await signIn(phoneB, "b3")
    try await a.connect()
    await eventually("gui du tin da cho, dung thu tu") { await texts(thirdB, a.me.id) == queued }
    check(await chat(a, bUser.id)?.lines.allSatisfy { $0.failed == nil } == true, "khong tin nao bao loi")
    await thirdB.logout()
    b = try await signIn(phoneB, "b")
    try await a.sync()

    // Dung het khoa thi app tai them khi ket noi lai.
    let phoneC = newPhone()
    try await Session.register(server: server, phone: phoneC, password: "mat-khau-thu", name: "C")
    let c = try await signIn(phoneC, "c")
    for _ in 0..<17 { try await c.claimKeyPackages(b.me.id) }
    check(try await b.unusedKeyPackages() < 5, "khoa sap het")
    try await b.connect()
    check(try await b.unusedKeyPackages() == 20, "tu bo sung khoa")
    world.c = c
    world.phoneC = phoneC
}
