import CryptoKit
import Foundation
@testable import OpenZelKit

struct FixedKey: KeyProvider {
    let value = SymmetricKey(size: .bits256)
    func key(for userId: String) throws -> SymmetricKey { value }
}

func check(_ ok: Bool, _ what: String) {
    print("\(ok ? "ok" : "FAIL"): \(what)")
    if !ok { exit(1) }
}

let server = URL(string: ProcessInfo.processInfo.environment["OPENZEL_URL"] ?? "http://127.0.0.1:8080")!
let root = FileManager.default.temporaryDirectory.appendingPathComponent("openzel-e2e-\(UUID())")
let keys = FixedKey()

func newPhone() -> String { "+1" + String(format: "%010d", Int.random(in: 0..<10_000_000_000)) }

func signIn(_ phone: String, _ folder: String) async throws -> Session {
    let session = try await Session.login(
        server: server, phone: phone, password: "mat-khau-thu",
        directory: root.appendingPathComponent(folder), keys: keys)
    try await session.connect()
    return session
}

func texts(_ session: Session, _ peer: String) async -> [String] {
    await session.chats().first { $0.id == peer }?.lines.filter { $0.kind != .notice }.map(\.text) ?? []
}

func chat(_ session: Session, _ peer: String) async -> Chat? {
    await session.chats().first { $0.id == peer }
}

/// Chờ tin đẩy tới, tối đa 5 giây.
func eventually(_ what: String, _ condition: () async -> Bool) async {
    for _ in 0..<50 {
        if await condition() { return check(true, what) }
        try? await Task.sleep(for: .milliseconds(100))
    }
    check(false, what)
}
