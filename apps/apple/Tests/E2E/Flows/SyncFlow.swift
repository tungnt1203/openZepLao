import Foundation
@testable import OpenZelKit

/// Ghi lại địa chỉ mọi yêu cầu HTTP, không can thiệp vào chúng.
final class RequestLog: URLProtocol {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var seen: [String] = []

    static func clear() { lock.withLock { seen = [] } }
    static func contains(_ part: String) -> Bool { lock.withLock { seen.contains { $0.contains(part) } } }

    override class func canInit(with request: URLRequest) -> Bool {
        lock.withLock { seen.append(request.url?.absoluteString ?? "") }
        return false
    }
}

/// Đồng bộ không tải lại tin của hội thoại không đổi.
func syncFlow() async throws {
    let phone = newPhone()
    try await Session.register(server: server, phone: phone, password: "mat-khau-thu", name: "Dong Bo")
    let one = try await signIn(phone, "sync-1")
    let cloud = try await one.openCloud()
    try await one.send("mot tin", to: cloud)
    try await one.sync()
    URLProtocol.registerClass(RequestLog.self)
    defer { URLProtocol.unregisterClass(RequestLog.self) }
    RequestLog.clear()
    try await one.sync()
    check(RequestLog.contains("/v1/conversations"), "co ghi lai yeu cau")
    check(!RequestLog.contains("\(cloud.id)/messages"), "khong tai lai hoi thoai khong doi")
    let two = try await signIn(phone, "sync-2")
    try await two.send("tin moi", to: cloud)
    await eventually("co tin moi thi van tai") { await texts(one, cloud.id).last == "tin moi" }
    // Chen giua, sua, xoa roi nap lai tu dia: dung noi dung va thu tu.
    try await one.queue.run {
        func line(_ text: String) -> ChatLine { ChatLine(id: one.newId(), kind: .mine, text: text, date: Date()) }
        func stored() throws -> [String] { try one.store.load()!.chats[cloud.id]!.lines.map(\.text) }
        func expect(_ what: String) throws {
            try one.save()
            check(try stored() == one.data.chats[cloud.id]!.lines.map(\.text), what)
        }
        one.data.chats[cloud.id]!.lines += ["a", "b", "c", "d"].map(line)
        try expect("luu them cuoi")
        one.data.chats[cloud.id]!.lines.insert(line("chen"), at: one.data.chats[cloud.id]!.lines.count - 2)
        try expect("luu chen giua")
        one.data.chats[cloud.id]!.lines[1].text = "da sua"
        try expect("luu sua dong cu")
        one.data.chats[cloud.id]!.lines.remove(at: 2)
        try expect("luu xoa giua")
        one.data.chats[cloud.id]!.lines.insert(line("dau"), at: 0)
        try expect("luu chen dau")
        one.data.chats[cloud.id]!.lines.removeLast(2)
        try expect("luu xoa cuoi")
    }
    for session in [one, two] { await session.logout() }
}
