import Foundation
@testable import OpenZelKit

/// Tài khoản dùng chung giữa các flow. Flow chạy lần lượt và flow sau dùng lại dữ liệu của flow trước.
final class World {
    let phoneB: String
    let a: Session
    /// Đổi mỗi khi B đăng nhập lại.
    var b: Session
    let bUser: User
    /// Có từ flow gỡ thiết bị.
    var c: Session!
    var phoneC = ""

    init() async throws {
        let phoneA = newPhone()
        phoneB = newPhone()
        try await Session.register(server: server, phone: phoneA, password: "mat-khau-thu", name: "An")
        try await Session.register(server: server, phone: phoneB, password: "mat-khau-thu", name: "Binh")
        a = try await signIn(phoneA, "a")
        b = try await signIn(phoneB, "b")
        bUser = try await a.find(phone: phoneB)
    }
}
