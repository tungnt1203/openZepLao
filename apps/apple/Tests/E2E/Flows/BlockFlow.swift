import Foundation
@testable import OpenZelKit

/// Chặn. Chạy cuối vì sau đó A và B không nhắn được nữa.
func blockFlow(_ world: World) async throws {
    let a = world.a, bUser = world.bUser
    let b = world.b
    try await b.block(a.me.id)
    try await a.send("bi chan", to: bUser)
    check(await chat(a, bUser.id)?.lines.last?.failed == "cannot_send", "bi chan thi tin bao loi")
}
