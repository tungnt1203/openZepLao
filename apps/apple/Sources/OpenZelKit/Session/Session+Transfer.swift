import CryptoKit
import Foundation

/// Chuyển lịch sử sang máy mới (docs/07). Server chỉ chuyển khoá tạm và bản mã.
/// Cả hai máy chỉ gửi hoặc nhận sau khi người dùng thấy mã 6 số giống nhau.

struct RemoteTransfer: Codable {
    let id: String
    let new_device: String
    let new_device_name: String
    let old_device: String?
    let commitment: Data
    let old_key: Data?
    let new_key: Data?
    let total: Int?
    let uploaded: Int
}

/// Máy mới đang xin lịch sử.
public final class HistoryReceiver: @unchecked Sendable {
    public let id: String
    let key: Curve25519.KeyAgreement.PrivateKey
    /// Khoá máy cũ thấy lần đầu; sau đó không được đổi.
    var oldKey: Data?
    init(id: String, key: Curve25519.KeyAgreement.PrivateKey) {
        self.id = id
        self.key = key
    }
}

/// Máy cũ đã nhận yêu cầu.
public final class HistorySender: @unchecked Sendable {
    public let id: String
    /// Mã băm thấy lúc nhận; server đổi sau đó cũng không có tác dụng.
    let commitment: Data
    let key = Curve25519.KeyAgreement.PrivateKey()
    var newKey: Data?
    init(id: String, commitment: Data) {
        self.id = id
        self.commitment = commitment
    }
}

/// Yêu cầu từ một máy khác của mình.
public struct HistoryOffer: Identifiable, Sendable {
    public let id: String
    public let deviceName: String
    let commitment: Data
}

enum TransferCrypto {
    static func code(old: Data, new: Data) -> String {
        let digest = SHA256.hash(data: Data("openzel-transfer-code".utf8) + old + new)
        let number = digest.prefix(8).reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
        return String(format: "%06d", Int(number % 1_000_000))
    }

    static func key(
        _ mine: Curve25519.KeyAgreement.PrivateKey, _ theirs: Data, id: String, old: Data, new: Data
    ) throws -> SymmetricKey {
        let shared = try mine.sharedSecretFromKeyAgreement(with: .init(rawRepresentation: theirs))
        return shared.hkdfDerivedSymmetricKey(
            using: SHA256.self, salt: Data(id.utf8), sharedInfo: old + new, outputByteCount: 32)
    }

    /// Gắn mỗi phần với vị trí của nó, để không tráo hay cắt bớt được.
    static func label(_ id: String, _ part: Int, _ total: Int) -> Data { Data("\(id)/\(part)/\(total)".utf8) }
}

extension Session {
    private func transfer(_ id: String) async throws -> RemoteTransfer {
        let current: RemoteTransfer? = try await api.get("/v1/transfers")
        guard let current, current.id == id else { throw APIError("transfer_gone") }
        return current
    }

    public func cancelTransfer(_ id: String) async throws {
        _ = try await api.request("DELETE", "/v1/transfers/\(id)")
    }

    // MARK: - Máy mới

    public func requestHistory() async throws -> HistoryReceiver {
        struct Created: Decodable { let id: String }
        let key = Curve25519.KeyAgreement.PrivateKey()
        let created: Created = try await api.post(
            "/v1/transfers", body: ["commitment": Data(SHA256.hash(data: key.publicKey.rawRepresentation))])
        return HistoryReceiver(id: created.id, key: key)
    }

    /// `nil` khi chưa máy nào nhận.
    public func code(for receiver: HistoryReceiver) async throws -> String? {
        let remote = try await transfer(receiver.id)
        guard let old = remote.old_key else { return nil }
        let mine = receiver.key.publicKey.rawRepresentation
        if let seen = receiver.oldKey {
            guard seen == old else { throw APIError("key_mismatch") }
        } else {
            _ = try await api.request("PUT", "/v1/transfers/\(receiver.id)/new-key", body: ["key": mine])
            receiver.oldKey = old
        }
        return TransferCrypto.code(old: old, new: mine)
    }

    /// Gọi sau khi người dùng xác nhận mã. `false` khi máy cũ chưa gửi xong.
    public func receiveHistory(_ receiver: HistoryReceiver) async throws -> Bool {
        guard let old = receiver.oldKey else { return false }
        let remote = try await transfer(receiver.id)
        guard let total = remote.total, remote.uploaded == total else { return false }
        let mine = receiver.key.publicKey.rawRepresentation
        let key = try TransferCrypto.key(receiver.key, old, id: receiver.id, old: old, new: mine)
        var packed = Data()
        for part in 0..<total {
            let sealed = try await api.raw("GET", "/v1/transfers/\(receiver.id)/parts/\(part)")
            packed += try AES.GCM.open(
                AES.GCM.SealedBox(combined: sealed), using: key,
                authenticating: TransferCrypto.label(receiver.id, part, total))
        }
        let history = try JSONDecoder().decode(History.self, from: packed)
        guard history.v == 1 else { throw APIError("unsupported") }
        try await queue.run { [self] in
            try await syncLocked()
            history.merge(into: &data.chats)
            try save()
        }
        try await cancelTransfer(receiver.id)
        return true
    }

    // MARK: - Máy cũ

    public func historyOffer() async throws -> HistoryOffer? {
        let current: RemoteTransfer? = try await api.get("/v1/transfers")
        guard let current, current.new_device != deviceId, current.old_key == nil else { return nil }
        return HistoryOffer(id: current.id, deviceName: current.new_device_name, commitment: current.commitment)
    }

    public func accept(_ offer: HistoryOffer) async throws -> HistorySender {
        let sender = HistorySender(id: offer.id, commitment: offer.commitment)
        _ = try await api.request(
            "PUT", "/v1/transfers/\(offer.id)/old-key", body: ["key": sender.key.publicKey.rawRepresentation])
        return sender
    }

    /// `nil` khi máy mới chưa mở khoá. Khoá không khớp mã băm thì huỷ yêu cầu.
    public func code(for sender: HistorySender) async throws -> String? {
        let remote = try await transfer(sender.id)
        guard let new = remote.new_key else { return nil }
        guard Data(SHA256.hash(data: new)) == sender.commitment, sender.newKey ?? new == new else {
            try await cancelTransfer(sender.id)
            throw APIError("key_mismatch")
        }
        sender.newKey = new
        return TransferCrypto.code(old: sender.key.publicKey.rawRepresentation, new: new)
    }

    /// Gọi sau khi người dùng xác nhận mã.
    public func sendHistory(_ sender: HistorySender, partSize: Int = 20 << 20) async throws {
        guard let new = sender.newKey else { throw APIError("transfer_state") }
        let old = sender.key.publicKey.rawRepresentation
        let key = try TransferCrypto.key(sender.key, new, id: sender.id, old: old, new: new)
        let packed = try await queue.run { [self] in
            try await syncLocked()
            return try JSONEncoder().encode(History(of: data.chats))
        }
        let total = (packed.count + partSize - 1) / partSize
        guard total <= 20 else { throw APIError("history_too_large") }
        for part in 0..<total {
            let slice = packed.dropFirst(part * partSize).prefix(partSize)
            let sealed = try AES.GCM.seal(
                slice, using: key, authenticating: TransferCrypto.label(sender.id, part, total)).combined!
            _ = try await api.raw("PUT", "/v1/transfers/\(sender.id)/parts/\(part)?total=\(total)", body: sealed)
        }
    }
}
