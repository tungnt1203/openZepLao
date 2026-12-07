import Foundation
@testable import OpenZelKit

/// "Cloud của tôi".
func cloudFlow(_ world: World) async throws {
    let bUser = world.bUser
    // Cloud cua toi: mot may van gui duoc, may thu hai vao sau doc duoc tin moi.
    let phoneCloud = newPhone()
    try await Session.register(server: server, phone: phoneCloud, password: "mat-khau-thu", name: "Mot Minh")
    let cloudOne = try await signIn(phoneCloud, "cloud-1")
    let cloud = try await cloudOne.openCloud()
    let cloudAgain = try await cloudOne.openCloud()
    check(cloudAgain.id == cloud.id, "moi nguoi mot cloud")
    try await cloudOne.send("ghi chu dau tien", to: cloud)
    check(await chat(cloudOne, cloud.id)?.lines.last?.seq != nil, "mot may gui duoc vao cloud")
    check(await chat(cloudOne, cloud.id)?.cloud == true, "danh dau la cloud")
    let cloudTwo = try await signIn(phoneCloud, "cloud-2")
    await eventually("may hai thay cloud") { await chat(cloudTwo, cloud.id)?.joined == true }
    try await cloudOne.send("gui sang may hai", to: cloud)
    await eventually("may hai doc duoc") { await texts(cloudTwo, cloud.id).last == "gui sang may hai" }
    try await cloudTwo.send("may hai tra loi", to: cloud)
    await eventually("may mot doc duoc") { await texts(cloudOne, cloud.id).last == "may hai tra loi" }
    check((try? await cloudOne.addMember(bUser.id, to: cloud.id)) == nil, "khong them nguoi vao cloud")
    check((try? await cloudOne.removeMember(cloudOne.me.id, from: cloud.id)) == nil, "khong roi duoc cloud")
    check((try? await cloudOne.setGroupSettings(cloud.id, link: true)) == nil, "cloud khong co link")
}
