import CryptoKit
import Foundation
import OpenZelCore

/// Phiên được nhớ để mở lại app không phải đăng nhập. File được mã hoá bằng khoá của `KeyProvider`
/// (Keychain ở bản phát hành). Không lưu mật khẩu.
struct SavedSession: Codable {
    let server: String
    let token: String
    let user: User

    private static func file(_ directory: URL) -> URL { directory.appendingPathComponent("session.bin") }

    static func read(_ directory: URL, _ keys: KeyProvider) -> SavedSession? {
        guard let sealed = try? Data(contentsOf: file(directory)),
              let box = try? AES.GCM.SealedBox(combined: sealed),
              let key = try? keys.key(for: "session"),
              let plain = try? AES.GCM.open(box, using: key)
        else { return nil }
        return try? JSONDecoder().decode(SavedSession.self, from: plain)
    }

    func write(_ directory: URL, _ keys: KeyProvider) throws {
        let sealed = try AES.GCM.seal(JSONEncoder().encode(self), using: keys.key(for: "session")).combined!
        let url = Self.file(directory)
        try sealed.write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    /// Chỉ xoá nếu đúng là phiên này: cửa sổ khác có thể đã đăng nhập tài khoản khác vào cùng thư mục.
    static func forget(token: String?, _ directory: URL, _ keys: KeyProvider) {
        guard read(directory, keys)?.token == token else { return }
        try? FileManager.default.removeItem(at: file(directory))
    }
}

extension Session {
    /// Mở lại phiên đã nhớ, không cần mạng: tin cũ đọc được ngay, `connect()` sau.
    /// `nil` khi chưa từng đăng nhập, đã đăng xuất, hoặc server khác.
    public static func resume(server: URL, directory: URL, keys: KeyProvider = KeychainKeys()) throws -> Session? {
        guard let saved = SavedSession.read(directory, keys), saved.server == server.absoluteString else { return nil }
        var api = API(base: server)
        api.token = saved.token
        let store = try Store(directory: directory, userId: saved.user.id, keys: keys)
        guard let data = try store.load(), !data.device.isEmpty, let deviceId = data.deviceId else { return nil }
        let session = Session(
            me: saved.user, api: api, store: store, device: try Device.restore(state: data.device), data: data)
        session.deviceId = deviceId
        session.keys = keys
        try session.recoverUploads()
        return session
    }

    func forgetSaved() {
        if let keys { SavedSession.forget(token: api.token, store.directory, keys) }
    }

    /// Nhả file mà không đăng xuất, như khi thoát app.
    func close() async {
        listener?.cancel()
        socket?.cancel()
        await pending.failAll()
        try? await queue.run { [self] in store.lock.release() }
    }
}
