import CryptoKit
import Foundation
import OpenZelCore

extension Session {
    // MARK: - File

    /// Bản mã của file được giữ lại trên máy; khoá nằm trong database đã mã hoá.
    func cachePath(_ id: String) throws -> URL {
        // `id` đến từ người gửi: chỉ nhận đúng dạng UUID để không thoát khỏi thư mục.
        guard let uuid = UUID(uuidString: id) else { throw APIError("bad_file") }
        let folder = store.directory.appendingPathComponent("files")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent(uuid.uuidString.lowercased())
    }

    /// Huỷ task trong lúc tải lên thì bỏ hẳn file, ném `CancellationError`.
    public func sendFile(
        _ contents: Data, name: String, to peer: User, progress: (@Sendable (Double) -> Void)? = nil
    ) async throws {
        try await sendStaged(try await stageFile(contents, name: name, to: peer), progress: progress)
    }

    /// Mã hoá và ghi file xuống máy trước khi tải lên, để tắt app giữa chừng không mất.
    public func stageFile(_ contents: Data, name: String, to peer: User) async throws -> String {
        guard !contents.isEmpty, contents.count <= maxFileSize else { throw APIError("file_too_large") }
        let clean = try Files.stripMetadata(contents)
        guard clean.count <= maxFileSize else { throw APIError("file_too_large") }
        let sealed = try Files.seal(clean)
        let local = newId()
        try sealed.ciphertext.write(to: cachePath(local), options: .atomic)
        let file = FileRef(
            id: local, key: sealed.key, sha256: Data(SHA256.hash(data: sealed.ciphertext)),
            name: String((name as NSString).lastPathComponent.prefix(200)), size: clean.count)
        try await queue.run { [self] in
            data.staged.append(StagedFile(peer: peer, file: file))
            try save()
        }
        return local
    }

    /// Bỏ một file đã ghi nhưng không gửi nữa.
    public func discardStaged(_ id: String) async {
        // Task riêng: người gọi có thể đang bị huỷ.
        await Task { [self] in
            try? await queue.run { [self] in
                data.staged.removeAll { $0.file.id == id }
                try? FileManager.default.removeItem(at: cachePath(id))
                try save()
            }
        }.value
    }

    public func sendStaged(_ id: String, progress: (@Sendable (Double) -> Void)? = nil) async throws {
        let found = try await queue.run { [self] in data.staged.first { $0.file.id == id } }
        guard let staged = found else { return }
        let peer = staged.peer
        let file: FileRef
        do {
            // Có nhóm trước thì server mới có hội thoại để gắn file vào.
            try await queue.run { [self] in
                if data.chats[peer.id] == nil { data.chats[peer.id] = Chat(peer: peer) }
                try await ensureGroup(peer.id)
            }
            // Tải lên ngoài hàng đợi để không chặn tin đến.
            struct Uploaded: Decodable { let id: String }
            try Task.checkCancellation()
            let reply = try await api.raw(
                "POST", "/v1/files?to=\(peer.id)", body: Data(contentsOf: cachePath(id)), progress: progress)
            let remote = try JSONDecoder().decode(Uploaded.self, from: reply).id
            try Task.checkCancellation()
            // Chép chứ không đổi tên: tới khi tin vào hàng chờ, bản ghi cũ vẫn phải dùng được.
            try FileManager.default.copyItem(at: cachePath(id), to: cachePath(remote))
            file = FileRef(
                id: remote, key: staged.file.key, sha256: staged.file.sha256,
                name: staged.file.name, size: staged.file.size)
        } catch {
            if Task.isCancelled {
                await discardStaged(id)
                throw CancellationError()
            }
            // Giữ file trong khung chat để gửi lại, không bắt người dùng chọn lại.
            try await queue.run { [self] in
                data.staged.removeAll { $0.file.id == id }
                try keepFailed(.file(staged.file), peer: peer, error)
            }
            throw error
        }
        // Tải xong là đã gửi: bấm huỷ muộn không được làm dở dang bước này.
        try await Task { [self] in
            try await queue.run { [self] in
                do {
                    try await ensureGroupOrKeep(.file(file), peer: peer)
                } catch {
                    data.staged.removeAll { $0.file.id == id }
                    try save()
                    throw error
                }
                data.staged.removeAll { $0.file.id == id }
                try enqueue(.file(file), peerId: peer.id, id: newId())
                try? FileManager.default.removeItem(at: cachePath(id))
                try await flush()
            }
        }.value
    }

    /// Lúc mở app: file còn dở từ lần trước thành tin lỗi để người dùng gửi lại.
    func recoverUploads() throws {
        let left = data.staged
        data.staged = []
        for item in left {
            try keepFailed(.file(item.file), peer: item.peer, APIError("interrupted"))
        }
    }

    /// Gửi lại một tin lỗi. Vẫn lỗi thì tin lại nằm trong khung chat.
    public func resend(
        _ lineId: String, peer: User, progress: (@Sendable (Double) -> Void)? = nil
    ) async throws {
        let found = try await queue.run { [self] in
            data.chats[peer.id]?.lines.first { $0.id == lineId && $0.failed != nil }
        }
        guard let line = found, line.poll == nil else { return }
        if let file = line.file {
            // Đọc được nội dung rồi mới bỏ dòng cũ.
            let contents = try await fileData(file)
            let staged = try await stageFile(contents, name: file.name, to: peer)
            try await deleteLine(lineId, peerId: peer.id)
            try await sendStaged(staged, progress: progress)
            return
        }
        let quoted = try await queue.run { [self] in
            line.reply.flatMap { quote in data.chats[peer.id]?.lines.first { $0.id == quote.id } }
        }
        try await deleteLine(lineId, peerId: peer.id)
        if line.sticker == true {
            try await sendSticker(line.text, to: peer)
        } else {
            try await send(line.text, to: peer, replyingTo: quoted, preview: line.preview)
        }
    }

    /// Lấy nội dung file, từ máy nếu đã có, nếu không thì tải về.
    public func fileData(_ file: FileRef) async throws -> Data {
        let path = try cachePath(file.id)
        if let cached = try? Data(contentsOf: path), let data = try? Files.open(cached, file) { return data }
        let ciphertext = try await api.raw("GET", "/v1/files/\(path.lastPathComponent)")
        let data = try Files.open(ciphertext, file)
        try ciphertext.write(to: path, options: .atomic)
        return data
    }

    // MARK: - Gửi

    func newId() -> String { UUID().uuidString.lowercased() }

    func transmit(_ frame: Frame) async throws -> Pending.Reply {
        guard let socket else { throw APIError("offline") }
        let text = String(decoding: try JSONEncoder().encode(frame), as: UTF8.self)
        return try await pending.wait(frame.client_msg_id) { try await socket.send(.string(text)) }
    }

    public func send(
        _ text: String, to peer: User, replyingTo line: ChatLine? = nil, preview: LinkPreview? = nil
    ) async throws {
        let quote = line.map {
            Quote(id: $0.id, from: $0.kind == .mine ? me.id : $0.sender ?? peer.id, text: String($0.text.prefix(100)))
        }
        if let preview, preview.fits(text) { return try await send(.linked(text, preview, quote), to: peer) }
        try await send(quote.map { .reply(text, $0) } ?? .text(text), to: peer)
    }

    /// `emoji` rỗng là bỏ cảm xúc đã thả.
    public func react(_ emoji: String, to lineId: String, peer: User) async throws {
        try await send(.react(target: lineId, emoji: emoji), to: peer)
    }

    /// Thu hồi ở cả hai bên. Bản app cũ và file đã lưu ra ngoài thì không thu hồi được.
    public func recall(_ lineId: String, peer: User) async throws {
        try await send(.recall(target: lineId), to: peer)
    }

    /// Ghim cho cả hội thoại, tối đa `maxPins` tin.
    public func pin(_ lineId: String, on: Bool, peer: User) async throws {
        try await send(.pin(target: lineId, on: on), to: peer)
    }

    public func sendSticker(_ sticker: String, to peer: User) async throws {
        guard sticker.count == 1 else { throw APIError("unsupported_content") }
        try await send(.sticker(sticker), to: peer)
    }

    public func edit(_ lineId: String, text: String, peer: User) async throws {
        try await send(.edit(target: lineId, text: text), to: peer)
    }

    public func createPoll(_ question: String, options: [String], in group: User) async throws {
        guard Poll.valid(question, options) else { throw APIError("invalid_poll") }
        try await send(.poll(question: question, options: options), to: group)
    }

    /// Thay toàn bộ lựa chọn của mình; rỗng là bỏ phiếu.
    public func vote(_ choices: [Int], on lineId: String, in group: User) async throws {
        try await send(.vote(target: lineId, choices: choices), to: group)
    }

    func send(_ content: Content, to peer: User) async throws {
        try await queue.run { [self] in
            if data.chats[peer.id] == nil { data.chats[peer.id] = Chat(peer: peer) }
            try await ensureGroupOrKeep(content, peer: peer)
            try enqueue(content, peerId: peer.id, id: newId())
            try await flush()
        }
    }

    /// Chưa vào được nhóm thì chưa mã hoá được: giữ nội dung thành tin lỗi rồi mới báo lỗi.
    func ensureGroupOrKeep(_ content: Content, peer: User) async throws {
        do {
            try await ensureGroup(peer.id)
        } catch {
            try keepFailed(content, peer: peer, error)
            throw error
        }
    }

    /// Cảm xúc, thu hồi… không có dòng riêng nên không giữ.
    func keepFailed(_ content: Content, peer: User, _ error: Error) throws {
        if content.isControl { return }
        if data.chats[peer.id] == nil { data.chats[peer.id] = Chat(peer: peer) }
        var line = ownLine(content, peerId: peer.id, id: newId())
        line.failed = (error as? APIError)?.code ?? "not_sent"
        data.chats[peer.id]?.lines.append(line)
        try save()
    }

    private func ownLine(_ content: Content, peerId: String, id: String) -> ChatLine {
        ChatLine(
            id: id, kind: .mine, text: content.display, date: Date(), file: content.file,
            reply: content.quote, poll: content.poll, sticker: content.isSticker, preview: content.preview,
            sender: isGroup(peerId) ? me.id : nil)
    }

    func ensureGroup(_ peerId: String) async throws {
        if data.chats[peerId]?.joined == true { return }
        try await syncLocked()
        if data.chats[peerId]?.joined == true { return }
        if data.chats[peerId]?.left == true { throw APIError("cannot_send") }
        let members = data.chats[peerId]?.members
        // Đã có hội thoại mà chưa vào được thì không tạo nhóm thứ hai.
        if members == nil && data.chats[peerId]?.conversationId != nil { throw APIError("not_joined") }

        var packages = try await claimKeyPackages(me.id)
        if let members {
            // Ai chưa lấy được khoá thì tự vào nhóm sau.
            for member in members where member.id != me.id {
                packages += (try? await claimKeyPackages(member.id)) ?? []
            }
            // Chỉ có mình trong nhóm ("Cloud của tôi") thì không cần mời ai.
            if packages.isEmpty && members.count > 1 { throw APIError("not_ready") }
        } else {
            packages += try await claimKeyPackages(peerId)
        }
        let group = groupId(peerId)
        let before = try device.exportState()
        do {
            try? device.discardGroup(conversationId: group)
            let hello = try device.createGroup(conversationId: group, keyPackages: packages)
            let reply = try await transmit(Frame(
                to: peerId, client_msg_id: newId(), kind: "welcome",
                epoch: try device.epoch(conversationId: group),
                ciphertext: hello.message, group_info: hello.groupInfo))
            data.chats[peerId]?.conversationId = reply.conversationId
            data.chats[peerId]?.joined = true
            try save()
        } catch {
            device = try Device.restore(state: before)
            guard (error as? APIError)?.code == "group_exists" else { throw error }
            // Người kia tạo nhóm trước: đồng bộ để dùng nhóm đó.
            try await syncLocked()
            if data.chats[peerId]?.joined != true { throw APIError("not_joined") }
        }
    }

    /// Mã hoá và lưu vào máy trước khi gửi: máy gửi không giải mã lại được tin của mình.
    func enqueue(_ content: Content, peerId: String, id: String) throws {
        try append(content, peerId: peerId, id: id)
        try save()
    }

    func append(_ content: Content, peerId: String, id: String) throws {
        let group = groupId(peerId)
        let ciphertext = try device.encrypt(conversationId: group, plaintext: try content.encoded())
        data.outbox.append(Outgoing(
            peerId: peerId, clientMsgId: id,
            epoch: try device.epoch(conversationId: group), ciphertext: ciphertext,
            content: try content.encoded()))
        // Cảm xúc và thu hồi chỉ áp dụng khi server đã nhận.
        if content.isControl { return }
        // Dựng dòng trước: `ownLine` đọc `data` nên không gọi trong lúc đang sửa nó.
        let line = ownLine(content, peerId: peerId, id: id)
        data.chats[peerId]?.lines.append(line)
    }

    func flush() async throws {
        var retries = 0
        // Cảm xúc, thu hồi không có dòng riêng để ghi lỗi: báo cho người gọi.
        var rejected: APIError?
        // Hội thoại chưa vào lại được nhóm: tin của nó nằm chờ, tin nơi khác vẫn đi.
        var held: Set<String> = []
        while let index = data.outbox.firstIndex(where: { !held.contains($0.peerId) }) {
            let item = data.outbox[index]
            let line = data.chats[item.peerId]?.lines.firstIndex { $0.id == item.clientMsgId }
            do {
                let reply = try await transmit(Frame(
                    to: item.peerId, client_msg_id: item.clientMsgId, kind: "application",
                    epoch: item.epoch, ciphertext: item.ciphertext))
                if let line {
                    data.chats[item.peerId]?.lines[line].seq = reply.seq
                    if let ttl = reply.ttl {
                        let sent = data.chats[item.peerId]?.lines[line].date ?? Date()
                        data.chats[item.peerId]?.lines[line].expiresAt = sent.addingTimeInterval(Double(ttl))
                    }
                } else if let content = item.content {
                    let decoded = Content(decoding: content)
                    let file = recalledFile(decoded, peerId: item.peerId)
                    applyControl(decoded, from: me.id, peerId: item.peerId)
                    // Không xoá được lúc này thì file còn trên server, nhưng không ai thấy tin nữa.
                    if let file { _ = try? await api.request("DELETE", "/v1/files/\(file.id)") }
                }
                data.outbox.remove(at: index)
            } catch let error as APIError {
                // Mất mạng hoặc quá nhanh: giữ nguyên bản mã, gửi lại sau.
                if error.code == "offline" || error.code == "too_many_requests" { throw error }
                if error.code == "stale_epoch", retries < 3 {
                    retries += 1
                    // Tin cũ vẫn nằm trong hàng đợi nếu đồng bộ lỗi.
                    try await syncLocked()
                    do {
                        try reencrypt(item.peerId)
                    } catch let error as APIError where error.code == "not_joined" {
                        held.insert(item.peerId)
                        retries = 0
                    }
                    continue
                }
                data.outbox.remove(at: index)
                if let line { data.chats[item.peerId]?.lines[line].failed = error.code } else { rejected = error }
            }
            retries = 0
            try save()
        }
        if let rejected { throw rejected }
    }

    /// File của tin sắp bị thu hồi, nếu là tin của mình.
    private func recalledFile(_ content: Content, peerId: String) -> FileRef? {
        guard case .recall(let target) = content else { return nil }
        return data.chats[peerId]?.lines.first { $0.id == target && $0.kind == .mine }?.file
    }

    /// Khoá nhóm đã đổi: mọi tin đang chờ của người này đều cũ. Mã hoá lại cả loạt
    /// với id mới, giữ nguyên thứ tự. Server chưa nhận tin nào trong số này.
    func reencrypt(_ peerId: String) throws {
        // Chưa vào được nhóm thì để nguyên hàng đợi, lần kết nối sau thử lại.
        guard data.chats[peerId]?.joined == true else { throw APIError("not_joined") }
        let stale = data.outbox.filter { $0.peerId == peerId }
        data.outbox.removeAll { $0.peerId == peerId }
        let contents: [Content] = stale.compactMap { item in
            if let content = item.content { return Content(decoding: content) }
            guard let line = data.chats[peerId]?.lines.first(where: { $0.kind == .mine && $0.id == item.clientMsgId })
            else { return nil }
            return line.file.map(Content.file) ?? .text(line.text)
        }
        let ids = Set(stale.map(\.clientMsgId))
        // Đưa xuống cuối, sau các thông báo vừa đồng bộ về.
        data.chats[peerId]?.lines.removeAll { $0.kind == .mine && ids.contains($0.id) }
        for content in contents { try append(content, peerId: peerId, id: newId()) }
        // Ghi một lần, để tắt app giữa chừng không mất tin nào.
        try save()
    }
}
