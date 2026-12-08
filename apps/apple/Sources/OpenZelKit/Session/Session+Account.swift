import CryptoKit
import Foundation
import OpenZelCore

extension Session {
    public func devices() async throws -> [DeviceInfo] { try await api.get("/v1/devices") }

    /// Gỡ một thiết bị của mình, rồi xoá nó khỏi các nhóm mã hoá.
    public func removeDevice(_ id: String) async throws {
        _ = try await api.request("DELETE", "/v1/devices/\(id)")
        try await sync()
    }

    func uploadKeyPackages(count: Int, withLastResort: Bool) async throws {
        struct Upload: Encodable { let packages: [Data]; let last_resort: Data? }
        let upload = Upload(
            packages: try (0..<count).map { _ in try device.keyPackage() },
            last_resort: withLastResort ? try device.lastResortKeyPackage() : nil)
        // Lưu khoá riêng trước, rồi mới công bố khoá công khai.
        try save()
        _ = try await api.request("POST", "/v1/key-packages", body: upload)
    }

    func replenishKeyPackages() async throws {
        struct Count: Decodable { let unused: Int }
        let count: Count = try await api.get("/v1/key-packages")
        if count.unused < 5 {
            try await uploadKeyPackages(count: 20 - count.unused, withLastResort: false)
        }
    }

    public func unusedKeyPackages() async throws -> Int {
        struct Count: Decodable { let unused: Int }
        let count: Count = try await api.get("/v1/key-packages")
        return count.unused
    }

    /// Lấy KeyPackage cho mọi thiết bị của một người. Kiểm thử cũng dùng để làm cạn khoá.
    @discardableResult
    public func claimKeyPackages(_ userId: String) async throws -> [Data] {
        let response: KeyPackagesResponse = try await api.post("/v1/users/\(userId)/key-packages/claim")
        return response.packages
    }

    /// Người dùng xác nhận đã so khớp mã đang hiển thị.
    public func markVerified(_ peerId: String, number: String) async throws {
        try await queue.run { [self] in
            guard data.chats[peerId]?.safetyNumber == number else { return }
            data.chats[peerId]?.verifiedNumber = number
            try save()
        }
    }

    public func logout() async {
        listener?.cancel()
        socket?.cancel()
        await pending.failAll()
        forgetSaved()
        _ = try? await api.request("POST", "/v1/logout")
        // Chờ việc đang chạy xong rồi mới nhả file.
        try? await queue.run { [self] in store.lock.release() }
    }

    /// Xoá tài khoản trên server rồi xoá dữ liệu của nó trên máy này. Sai mật khẩu thì không đổi gì.
    public func deleteAccount(password: String) async throws {
        _ = try await api.request("POST", "/v1/account/delete", body: ["password": password])
        listener?.cancel()
        socket?.cancel()
        await pending.failAll()
        forgetSaved()
        try? await queue.run { [self] in
            for file in data.chats.values.flatMap(\.lines).compactMap(\.file) {
                if let path = try? cachePath(file.id) { try? FileManager.default.removeItem(at: path) }
            }
            store.erase(userId: me.id)
        }
    }

    // MARK: - Báo cáo

    public func report(userId: String, reason: ReportReason) async throws {
        _ = try await api.request("POST", "/v1/reports", body: ["user_id": userId, "reason": reason.rawValue])
    }

    public func report(postId: String, commentId: String? = nil, reason: ReportReason) async throws {
        var body = ["post_id": postId, "reason": reason.rawValue]
        body["comment_id"] = commentId
        _ = try await api.request("POST", "/v1/reports", body: body)
    }

    // MARK: - Bạn bè, chặn

    public func find(phone: String) async throws -> User {
        let query = phone.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
        return try await api.get("/v1/users?phone=\(query)")
    }

    public func friends() async throws -> FriendList { try await api.get("/v1/friends") }
    public func addFriend(_ id: String) async throws { _ = try await api.request("POST", "/v1/friends/\(id)") }

    public func removeFriend(_ id: String) async throws {
        _ = try await api.request("DELETE", "/v1/friends/\(id)")
    }

    public func block(_ id: String) async throws { _ = try await api.request("PUT", "/v1/blocks/\(id)") }
    public func unblock(_ id: String) async throws { _ = try await api.request("DELETE", "/v1/blocks/\(id)") }
    public func blocked() async throws -> [User] { try await api.get("/v1/blocks") }

    public func accept(_ peerId: String) async throws {
        try await queue.run { [self] in
            guard let id = data.chats[peerId]?.conversationId else { return }
            _ = try await api.request("POST", "/v1/conversations/\(id)/accept")
            data.chats[peerId]?.pending = false
            try save()
        }
    }

    public func markRead(_ peerId: String) async throws {
        try await queue.run { [self] in
            guard data.chats[peerId]?.unread != nil else { return }
            data.chats[peerId]?.unread = nil
            try save()
            // Không gửi được "đã xem" thì bỏ qua, lần đọc sau sẽ gửi mốc mới.
            try? await sendReceipt(peerId)
        }
    }

    func sendReceipt(_ peerId: String) async throws {
        guard sendsReadReceipts, let chat = data.chats[peerId], let seq = receivable(chat),
              seq > (chat.sentReadSeq ?? 0)
        else { return }
        try await signal(.read(seq), to: peerId)
        data.chats[peerId]?.sentReadSeq = seq
        try save()
    }

    /// Báo "đã nhận" cho các hội thoại 1-1 vừa có tin mới. Lỗi thì lượt đồng bộ sau gửi lại.
    func sendDelivered() async {
        for (peerId, chat) in data.chats where !chat.isGroup && chat.cloud != true {
            guard let seq = receivable(chat), seq > max(chat.sentDeliveredSeq ?? 0, chat.sentReadSeq ?? 0)
            else { continue }
            do {
                try await signal(.delivered(seq), to: peerId)
                data.chats[peerId]?.sentDeliveredSeq = seq
                try save()
            } catch { return }
        }
    }

    /// Tin mới nhất của người kia, nếu được phép báo lại cho họ.
    private func receivable(_ chat: Chat) -> Int? {
        guard chat.left != true, chat.joined, !chat.pending else { return nil }
        return chat.lines.compactMap { $0.kind == .theirs ? $0.seq : nil }.max()
    }

    private func signal(_ content: Content, to peerId: String) async throws {
        let group = groupId(peerId)
        let ciphertext = try device.encrypt(conversationId: group, plaintext: try content.encoded())
        // Lưu trạng thái khoá trước khi gửi, để không bao giờ dùng lại một khoá.
        try save()
        _ = try await transmit(Frame(
            to: peerId, client_msg_id: newId(), kind: "receipt",
            epoch: try device.epoch(conversationId: group), ciphertext: ciphertext))
    }

    /// Tín hiệu tạm, mất cũng không sao.
    public func sendTyping(to peerId: String) async {
        let text = String(
            decoding: (try? JSONEncoder().encode(["type": "typing", "to": peerId])) ?? Data(), as: UTF8.self)
        try? await socket?.send(.string(text))
    }

    // MARK: - Hồ sơ

    public func profiles(_ ids: [String]) async throws -> [Profile] {
        var result: [Profile] = []
        for start in stride(from: 0, to: ids.count, by: 200) {
            let batch = Array(ids[start..<min(start + 200, ids.count)])
            let page: [Profile] = try await api.post("/v1/profiles", body: ["ids": batch])
            result += page
        }
        return result
    }

    public func updateProfile(name: String, bio: String, gender: String?, birthday: String?) async throws {
        struct Update: Encodable {
            let display_name: String
            let bio: String
            let gender: String?
            let birthday: String?
        }
        _ = try await api.request(
            "PUT", "/v1/profile", body: Update(display_name: name, bio: bio, gender: gender, birthday: birthday))
    }

    /// Ảnh được cắt vuông, thu nhỏ và ghi lại (bỏ vị trí, thông tin máy). `nil` là xoá ảnh.
    public func setAvatar(_ contents: Data?) async throws {
        if let contents {
            _ = try await api.raw("PUT", "/v1/profile/avatar", body: try Files.avatar(contents))
        } else {
            _ = try await api.request("DELETE", "/v1/profile/avatar")
        }
    }

    public func avatar(_ userId: String) async throws -> Data {
        // Id đến từ server, vẫn chỉ nhận đúng dạng UUID trước khi ghép vào đường dẫn.
        guard UUID(uuidString: userId) != nil else { throw APIError("not_found") }
        return try await api.raw("GET", "/v1/users/\(userId)/avatar")
    }

    /// `nil` là xoá ảnh bìa.
    public func setCover(_ contents: Data?) async throws {
        if let contents {
            _ = try await api.raw("PUT", "/v1/profile/cover", body: try Files.cover(contents))
        } else {
            _ = try await api.request("DELETE", "/v1/profile/cover")
        }
    }

    public func cover(_ userId: String) async throws -> Data {
        guard UUID(uuidString: userId) != nil else { throw APIError("not_found") }
        return try await api.raw("GET", "/v1/users/\(userId)/cover")
    }

    public func setShowOnline(_ on: Bool) async throws {
        _ = try await api.request("PUT", "/v1/privacy", body: ["show_online": on])
    }

    /// Các thiết bị khác bị đăng xuất.
    public func changePassword(old: String, new: String) async throws {
        _ = try await api.request("PUT", "/v1/password", body: ["old_password": old, "new_password": new])
    }
}
