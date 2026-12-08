import AppKit
import Foundation
import Observation
import OpenZelKit

@MainActor @Observable
final class AppModel {
    enum Tab { case messages, contacts, diary }
    var tab = Tab.messages
    /// Đang xem Nhật ký của riêng người này.
    var diaryAuthor: User?
    var activity: [Activity] = []
    /// Mốc của mục mới nhất đã báo; `nil` là chưa tải lần nào.
    private var notifiedActivity: String?
    var session: Session?
    var chats: [Chat] = []
    var friends = FriendList()
    var blocked: [User] = []
    var devices: [DeviceInfo] = []
    var atDeviceLimit = false
    /// Máy khác của mình đang xin lịch sử.
    var historyOffer: HistoryOffer?
    var selected: User?
    /// Tin cần cuộn tới khi khung chat mở ra, từ kết quả tìm kiếm.
    var jumpTo: (peerId: String, lineId: String)?
    var error: String?
    var profiles: [String: Profile] = [:]
    var avatars: [String: NSImage] = [:]
    /// Ảnh bìa chỉ tải khi mở hồ sơ.
    var covers: [String: NSImage] = [:]
    private var avatarVersions: [String: String] = [:]
    var busy = false
    var online = false
    var uploads: [Upload] = []
    /// Ảnh, file chờ gửi theo hội thoại; đổi hội thoại rồi quay lại vẫn còn.
    var attachments: [String: [Attachment]] = [:]
    /// Cập nhật theo vòng làm mới, để biết tin nào đến giờ nhắc.
    var now = Date()
    private var reminded: Set<String> = []
    /// Hội thoại đang có người gõ: ai, và thời điểm hết hiển thị.
    var typing: [String: (user: String, until: Date)] = [:]
    var sendsReadReceipts = UserDefaults.standard.object(forKey: "readReceipts") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(sendsReadReceipts, forKey: "readReceipts")
            session?.sendsReadReceipts = sendsReadReceipts
        }
    }
    var sendsLinkPreviews = UserDefaults.standard.object(forKey: "linkPreviews") as? Bool ?? true {
        didSet { UserDefaults.standard.set(sendsLinkPreviews, forKey: "linkPreviews") }
    }
    private var lastTypingSent = Date.distantPast
    private var poller: Task<Void, Never>?
    private let notifications = Notifications()

    private let server = URL(string: ProcessInfo.processInfo.environment["OPENZEL_URL"] ?? "http://127.0.0.1:8080")!
    private var directory: URL {
        // Đặt biến này để chạy thêm một "thiết bị" trên cùng máy khi thử.
        if let path = ProcessInfo.processInfo.environment["OPENZEL_DATA_DIR"] {
            return URL(fileURLWithPath: path)
        }
        #if DEBUG
        // Thư mục `upload/` ở gốc dự án (file này nằm ở apps/apple/Apps/macOS/Services).
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<6 { root.deleteLastPathComponent() }
        return root.appendingPathComponent("upload")
        #else
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("openZel")
        #endif
    }

    private var keys: any KeyProvider {
        #if DEBUG
        FileKeys(directory: directory)
        #else
        KeychainKeys()
        #endif
    }

    /// Chạy một việc và hiện lỗi nếu có.
    func perform(_ work: @escaping () async throws -> Void) {
        Task {
            error = nil
            do { try await work() } catch { self.error = Self.describe(error) }
        }
    }

    static func describe(_ error: Error) -> String {
        guard let code = (error as? APIError)?.code else { return error.localizedDescription }
        return [
            "offline": "Không kết nối được máy chủ",
            "bad_credentials": "Sai số điện thoại hoặc mật khẩu",
            "phone_taken": "Số này đã đăng ký",
            "invalid_phone": "Số điện thoại không hợp lệ",
            "invalid_password": "Mật khẩu cần 8 đến 128 ký tự",
            "invalid_display_name": "Tên cần 1 đến 50 ký tự",
            "not_found": "Không tìm thấy",
            "not_allowed": "Không thực hiện được",
            "cannot_send": "Không gửi được",
            "not_ready": "Người này chưa sẵn sàng nhận tin",
            "pending_limit": "Chờ người nhận chấp nhận rồi mới gửi tiếp được",
            "too_many_requests": "Thao tác quá nhanh. Tin đang chờ sẽ tự gửi, thao tác khác thử lại sau",
            "transfer_gone": "Yêu cầu đã bị huỷ hoặc hết hạn",
            "transfer_state": "Máy khác đã nhận yêu cầu này",
            "key_mismatch": "Khoá không khớp nên đã dừng để an toàn",
            "history_too_large": "Lịch sử quá lớn, chưa chuyển được",
            "device_limit": "Tài khoản đã đủ 5 thiết bị",
            "not_sent": "Chưa gửi được, hãy gửi lại",
            "file_too_large": "File phải nhỏ hơn 25 MB và không rỗng",
            "not_accepted": "Chỉ gửi được file khi người kia đã chấp nhận trò chuyện",
            "quota_exceeded": "Đã hết dung lượng gửi file",
            "bad_file": "File bị hỏng hoặc đã bị sửa",
            "image_metadata": "Không xoá được thông tin trong ảnh nên chưa gửi",
            "invalid_group_name": "Tên nhóm cần 1 đến 50 ký tự",
            "invalid_members": "Nhóm cần từ 2 đến 50 người",
            "admins_only": "Nhóm này chỉ trưởng và phó nhóm được gửi tin",
            "invalid_post": "Bài đăng cần chữ hoặc ảnh, và không quá dài",
            "invalid_image": "Không đọc được ảnh này",
            "invalid_comment": "Bình luận tối đa 500 ký tự",
            "invalid_poll": "Bình chọn cần câu hỏi và 2 đến 10 lựa chọn",
            "wrong_password": "Mật khẩu hiện tại không đúng",
            "bad_code": "Không đọc được mã kết bạn",
            "invalid_bio": "Giới thiệu tối đa 150 ký tự",
            "invalid_birthday": "Ngày sinh không hợp lệ",
            "invalid_avatar": "Không đọc được ảnh này",
            "no_microphone": "Không dùng được micro. Mở app từ OpenZel.app và cho phép trong Cài đặt hệ thống",
            "interrupted": "Chưa tải lên xong khi app đóng",
            "already_open": "Tài khoản này đang mở ở một cửa sổ khác trên máy",
            "invalid_tags": "Chỉ gắn thẻ được bạn bè, tối đa 20 người, và bài không để riêng tư",
            "invalid_report": "Ghi chú báo cáo tối đa 500 ký tự",
            "invalid_reaction": "Cảm xúc này không dùng được",
            "invalid_timer": "Thời hạn này không dùng được",
            "cannot_target_self": "Không làm được với chính mình",
            "no_group": "Hội thoại chưa có tin nào",
            "not_joined": "Máy này chưa vào được hội thoại, thử lại sau",
        ][code] ?? "Lỗi: \(code)"
    }

    /// Đổi quan hệ bạn bè hay hội thoại, rồi tải lại cho khớp server.
    func update(_ work: @escaping (Session) async throws -> Void) {
        perform { [self] in
            guard let session else { return }
            try await work(session)
            try await session.sync()
            try await refresh()
        }
    }

    /// Mở lại phiên lần trước, kể cả khi đang mất mạng.
    func resume() {
        guard session == nil else { return }
        busy = true
        perform { [self] in
            defer { busy = false }
            do {
                if let session = try Session.resume(server: server, directory: directory, keys: keys) {
                    await attach(session)
                }
            } catch let error as APIError where error.code == "already_open" {
                // Cửa sổ thứ hai: để người dùng đăng nhập tài khoản khác.
            }
        }
    }

    private func attach(_ session: Session) async {
        session.onChange = { [weak self] chats in
            Task { @MainActor in
                guard let self else { return }
                // Có tin mới từ người đó thì thôi hiện "đang gõ".
                for chat in chats where chat.lines.count > self.chats.first(where: { $0.id == chat.id })?.lines.count ?? 0 {
                    self.typing[chat.id] = nil
                }
                self.alert(old: self.chats, new: chats)
                self.chats = chats
                self.updateBadge()
            }
        }
        session.onTyping = { [weak self] chat, user in
            Task { @MainActor in self?.showTyping(chat, user) }
        }
        session.sendsReadReceipts = sendsReadReceipts
        session.onSocial = { [weak self] in
            Task { @MainActor in try? await self?.refresh() }
        }
        session.onTransfer = { [weak self] in
            Task { @MainActor in try? await self?.checkHistoryOffer() }
        }
        notifications.onOpen = { [weak self] id in
            guard let self else { return }
            if id == "diary" { return self.tab = .diary }
            self.selected = self.chats.first { $0.id == id }?.peer ?? self.selected
        }
        notifications.start()
        self.session = session
        chats = await session.chats()
        updateBadge()
        startPolling()
    }

    func login(phone: String, password: String, name: String?, replaceOldest: Bool = false) {
        busy = true
        atDeviceLimit = false
        perform { [self] in
            defer { busy = false }
            if let name {
                try await Session.register(server: server, phone: phone, password: password, name: name)
            }
            let session: Session
            do {
                session = try await Session.login(
                    server: server, phone: phone, password: password, directory: directory, keys: keys,
                    deviceName: Host.current().localizedName ?? "Mac", replaceOldest: replaceOldest)
            } catch let error as APIError where error.code == "device_limit" {
                atDeviceLimit = true
                throw error
            }
            await attach(session)
        }
    }

    /// Có tin mới khi đang dùng app khác: kêu và nảy biểu tượng, trừ hội thoại đã tắt thông báo.
    private func alert(old: [Chat], new: [Chat]) {
        guard !NSApp.isActive else { return }
        let mine = [myName, Mentions.everyone]
        let arrived = new.filter { chat in
            let unread = (chat.unread ?? 0) - (old.first { $0.id == chat.id }?.unread ?? 0)
            guard unread > 0 else { return false }
            // Được nhắc tên thì báo cả khi đã tắt thông báo.
            return chat.muted != true || chat.isGroup && chat.lines.suffix(unread).contains {
                !Mentions.ranges(in: $0.text, names: mine).isEmpty
            }
        }
        guard !arrived.isEmpty else { return }
        for chat in arrived { notifications.show(chatId: chat.id, title: chat.peer.display_name) }
        NSSound(named: "Ping")?.play()
        NSApp.requestUserAttention(.informationalRequest)
    }

    private func updateBadge() {
        let unread = chats.filter { $0.muted != true }.reduce(0) { $0 + ($1.unread ?? 0) }
        NSApp.dockTile.badgeLabel = unread > 0 ? "\(unread)" : nil
    }

    /// File phải tải lên lại, vì mỗi file chỉ người trong hội thoại đó lấy được.
    /// Gửi lần lượt để giữ thứ tự; một tin lỗi không chặn các tin sau.
    func forward(_ lines: [ChatLine], to peer: User) {
        perform { [self] in
            guard let session else { return }
            var failure: Error?
            for line in lines {
                do {
                    if line.sticker == true {
                        try await session.sendSticker(line.text, to: peer)
                    } else if let file = line.file {
                        let contents = try await session.fileData(file)
                        try await send(upload(file.name, to: peer.id), contents, name: file.name, to: peer)
                    } else {
                        try await session.send(line.text, to: peer, preview: line.preview)
                    }
                } catch { failure = error }
            }
            if let failure { throw failure }
        }
    }

    private func showTyping(_ chat: String, _ user: String) {
        let until = Date().addingTimeInterval(5)
        typing[chat] = (user, until)
        Task {
            try? await Task.sleep(for: .seconds(5))
            if typing[chat]?.until == until { typing[chat] = nil }
        }
    }

    /// Tên mới nhất của mình; `session.me` giữ tên lúc đăng nhập.
    var myName: String {
        guard let me = session?.me else { return "" }
        return profiles[me.id]?.display_name ?? me.display_name
    }

    /// Hồ sơ của mọi người đang hiện, và tải ảnh nào vừa đổi.
    func loadProfiles() async throws {
        guard let session else { return }
        try await loadGroupAvatars()
        var ids = Set([session.me.id])
        for chat in chats {
            if let members = chat.members { ids.formUnion(members.map(\.id)) } else { ids.insert(chat.id) }
        }
        ids.formUnion((friends.friends + friends.incoming + friends.outgoing).map(\.id))
        if let selected, chats.first(where: { $0.id == selected.id })?.isGroup != true { ids.insert(selected.id) }
        for profile in try await session.profiles(Array(ids)) {
            // Đã đăng xuất hoặc đổi tài khoản trong lúc chờ.
            guard self.session === session else { return }
            profiles[profile.id] = profile
            guard avatarVersions[profile.id] != profile.avatar else { continue }
            if profile.avatar == nil {
                avatars[profile.id] = nil
                avatarVersions[profile.id] = nil
            } else if let data = try? await session.avatar(profile.id), self.session === session {
                avatars[profile.id] = NSImage(data: data)
                avatarVersions[profile.id] = profile.avatar
            }
        }
    }

    /// Ảnh nhóm nào vừa đổi thì tải lại.
    private func loadGroupAvatars() async throws {
        guard let session else { return }
        for chat in chats where chat.isGroup && chat.left != true && avatarVersions[chat.id] != chat.avatar {
            if chat.avatar == nil {
                avatars[chat.id] = nil
                avatarVersions[chat.id] = nil
            } else if let data = try? await session.groupAvatar(chat.id), self.session === session {
                avatars[chat.id] = NSImage(data: data)
                avatarVersions[chat.id] = chat.avatar
            }
        }
    }

    func loadCover(_ userId: String) async throws {
        guard let session else { return }
        let data = profiles[userId]?.cover == nil ? nil : try await session.cover(userId)
        guard self.session === session else { return }
        covers[userId] = data.flatMap(NSImage.init(data:))
    }

    func setAvatar(_ url: URL?) { setPicture(url, cover: false) }
    func setCover(_ url: URL?) { setPicture(url, cover: true) }
    func setGroupAvatar(_ url: URL?, groupId: String) { setPicture(url, cover: false, groupId: groupId) }

    private func setPicture(_ url: URL?, cover: Bool, groupId: String? = nil) {
        perform { [self] in
            var data: Data?
            if let url {
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                guard try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0 <= maxFileSize
                else { throw APIError("file_too_large") }
                data = try Data(contentsOf: url)
            }
            if let groupId {
                try await session?.setGroupAvatar(data, groupId: groupId)
                try await refresh()
            } else if cover {
                try await session?.setCover(data)
            } else {
                try await session?.setAvatar(data)
            }
            try await loadProfiles()
            if cover, let me = session?.me.id { try await loadCover(me) }
        }
    }

    /// Thông báo ngắn sau khi dùng link nhóm.
    var notice: String?

    /// Mã kết bạn thì mở người đó; link nhóm thì xin vào nhóm.
    func open(code text: String) {
        perform { [self] in
            notice = nil
            if let code = FriendCode.groupCode(from: text), let session {
                let joined = try await session.joinGroup(code: code)
                if joined.pending {
                    notice = "Đã xin vào \(joined.name), chờ duyệt"
                } else {
                    selected = User(id: joined.group_id, display_name: joined.name)
                }
                return
            }
            guard let userId = FriendCode.userId(from: text), userId != session?.me.id,
                  let profile = try await session?.profiles([userId]).first
            else { throw APIError("bad_code") }
            profiles[userId] = profile
            selected = User(id: userId, display_name: profile.display_name)
        }
    }

    /// Chỉ ghi ra nơi người dùng chọn, không tự mở.
    func save(_ file: FileRef) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = (file.name as NSString).lastPathComponent
        guard panel.runModal() == .OK, let url = panel.url else { return }
        perform { [self] in
            guard let data = try await session?.fileData(file) else { return }
            try data.write(to: url, options: .atomic)
        }
    }

    func sendVoice(_ data: Data, name: String, to peer: User) {
        let id = upload(name, to: peer.id)
        perform { [self] in try await send(id, data, name: name, to: peer) }
    }

    private func upload(_ name: String, to peerId: String, cancellable: Bool = true) -> UUID {
        let upload = Upload(peerId: peerId, name: name, cancellable: cancellable)
        uploads.append(upload)
        return upload.id
    }

    /// Tải một file đang có dòng chờ; dòng đã bị huỷ thì bỏ qua.
    private func send(_ id: UUID, _ data: Data, name: String, to peer: User) async throws {
        guard let session, uploads.contains(where: { $0.id == id }) else { return }
        try await track(id) { progress in
            try await session.sendFile(data, name: name, to: peer, progress: progress)
        }
    }

    private func track(
        _ id: UUID, _ work: @escaping (@escaping @Sendable (Double) -> Void) async throws -> Void
    ) async throws {
        let report: @Sendable (Double) -> Void = { [weak self] value in
            Task { @MainActor in
                if let i = self?.uploads.firstIndex(where: { $0.id == id }) { self?.uploads[i].progress = value }
            }
        }
        let task = Task { try await work(report) }
        if let i = uploads.firstIndex(where: { $0.id == id }) { uploads[i].task = task }
        defer { uploads.removeAll { $0.id == id } }
        do { try await task.value } catch is CancellationError {}
    }

    func cancelUpload(_ id: UUID) {
        let upload = uploads.first { $0.id == id }
        if let task = upload?.task {
            task.cancel()
        } else if let staged = upload?.staged, let session {
            Task { await session.discardStaged(staged) }
        }
        uploads.removeAll { $0.id == id }
    }

    /// Gửi lại file thì không cho huỷ: huỷ sẽ mất luôn tin lỗi đang giữ file.
    func resend(_ line: ChatLine, to peer: User) {
        guard let session else { return }
        perform { [self] in
            guard let file = line.file else { return try await session.resend(line.id, peer: peer) }
            try await track(upload(file.name, to: peer.id, cancellable: false)) { progress in
                try await session.resend(line.id, peer: peer, progress: progress)
            }
        }
    }

    /// Đưa vào khung chờ gửi, chưa gửi.
    func attach(_ urls: [URL], to peerId: String) {
        let read = urls.map { ($0, Attachment.read($0)) }
        attach(read.compactMap(\.1), to: peerId)
        let bad = read.filter { $0.1 == nil }.map(\.0.lastPathComponent)
        if !bad.isEmpty { error = "Không thêm được (rỗng, lớn hơn 25 MB hoặc là thư mục): \(bad.joined(separator: ", "))" }
    }

    func attach(_ items: [Attachment], to peerId: String) {
        error = nil
        let all = (attachments[peerId] ?? []) + items
        attachments[peerId] = Array(all.prefix(Attachment.limit))
        if all.count > Attachment.limit { error = "Mỗi lần gửi tối đa \(Attachment.limit) file" }
    }

    /// Chữ đi trước, rồi từng file. Cái nào lỗi thì nằm lại trong khung chat, cái sau vẫn đi.
    func send(
        _ text: String, with items: [Attachment], to peer: User, replyingTo line: ChatLine?, preview: LinkPreview?
    ) {
        // Hiện đủ các dòng chờ ngay, rồi gửi lần lượt để giữ đúng thứ tự đã chọn.
        let rows = items.map { (upload($0.name, to: peer.id), $0) }
        perform { [self] in
            guard let session else { return }
            var failure: Error?
            // Ghi hết file xuống máy trước, kể cả file chưa tới lượt, để tắt app không mất.
            var queued: [(UUID, String)] = []
            for (id, item) in rows {
                do {
                    let staged = try await session.stageFile(item.data, name: item.name, to: peer)
                    if let i = uploads.firstIndex(where: { $0.id == id }) {
                        uploads[i].staged = staged
                        queued.append((id, staged))
                    } else {
                        await session.discardStaged(staged)
                    }
                } catch {
                    uploads.removeAll { $0.id == id }
                    failure = error
                }
            }
            if !text.isEmpty {
                do { try await session.send(text, to: peer, replyingTo: line, preview: preview) }
                catch { failure = error }
            }
            for (id, staged) in queued where uploads.contains(where: { $0.id == id }) {
                do {
                    try await track(id) { try await session.sendStaged(staged, progress: $0) }
                } catch { failure = error }
            }
            if let failure { throw failure }
        }
    }

    /// Gửi nhiều nhất 3 giây một lần trong lúc đang gõ.
    func userIsTyping(to peer: String) {
        guard Date().timeIntervalSince(lastTypingSent) > 3 else { return }
        lastTypingSent = Date()
        Task { await session?.sendTyping(to: peer) }
    }

    /// Kết nối lại khi rớt, và làm mới danh sách bạn bè.
    private func startPolling() {
        poller = Task { [weak self] in
            // Thay đổi được server báo ngay; hỏi lại thưa chỉ để bù tín hiệu bị lỡ và trạng thái hoạt động.
            var tick = 0
            while !Task.isCancelled {
                guard let self, let session = self.session else { return }
                do {
                    let reconnected = try await session.keepAlive()
                    if reconnected || tick % 6 == 0 { try await self.refresh() }
                    self.online = true
                } catch let error as APIError where error.code == "unauthorized" {
                    self.signedOut()
                    await session.logout()
                    self.error = "Thiết bị này đã bị gỡ hoặc phiên đã hết hạn"
                    return
                } catch {
                    self.online = false
                }
                tick += 1
                self.checkReminders()
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    /// Mỗi tin đến hạn chỉ kêu một lần; nó còn trong danh sách tới khi người dùng bỏ.
    private func checkReminders() {
        now = Date()
        if chats.contains(where: { $0.lines.contains { $0.expiresAt.map { $0 <= now } ?? false } }) {
            perform { [self] in try await session?.expire() }
        }
        for chat in chats {
            for line in chat.reminders(at: now) where reminded.insert(line.id).inserted {
                notifications.show(chatId: chat.id, title: chat.peer.display_name, body: "Đến giờ bạn hẹn nhắc")
                NSSound(named: "Ping")?.play()
            }
        }
    }

    func refresh() async throws {
        guard let session else { return }
        friends = try await session.friends()
        blocked = try await session.blocked()
        devices = try await session.devices()
        if devices.count > 1 { try await checkHistoryOffer() }
        try await loadProfiles()
        try await loadActivity()
    }

    /// Đang hỏi người dùng rồi thì giữ nguyên, hộp thoại tự lo phần còn lại.
    func checkHistoryOffer() async throws {
        guard let session else { return }
        let offer = try await session.historyOffer()
        if self.session === session, historyOffer == nil { historyOffer = offer }
    }

    private func loadActivity() async throws {
        guard let session else { return }
        let latest = try await session.activity()
        guard self.session === session else { return }
        // Chỉ báo mục đến sau lần tải trước, không báo lại tồn đọng lúc mới mở app.
        if let since = notifiedActivity,
           let new = latest.first(where: { $0.unread && $0.created_at > since }), !NSApp.isActive {
            notifications.show(
                chatId: "diary", title: new.user_name,
                body: new.tag ? "Đã gắn thẻ bạn trong một bài"
                    : new.comment == nil ? "Đã thả \(new.emoji ?? "❤️") vào bài của bạn"
                    : new.reply ? "Đã trả lời bình luận của bạn" : "Đã bình luận bài của bạn")
        }
        notifiedActivity = latest.first?.created_at ?? notifiedActivity ?? ""
        activity = latest
    }

    func markActivitySeen() {
        guard let newest = activity.first, activity.contains(where: \.unread) else { return }
        perform { [self] in
            try await session?.markActivitySeen(until: newest.created_at)
            try await loadActivity()
        }
    }

    private func signedOut() {
        poller?.cancel()
        session = nil
        chats = []
        friends = FriendList()
        blocked = []
        devices = []
        historyOffer = nil
        profiles = [:]
        avatars = [:]
        covers = [:]
        avatarVersions = [:]
        typing = [:]
        reminded = []
        attachments = [:]
        uploads.forEach { $0.task?.cancel() }
        uploads = []
        tab = .messages
        diaryAuthor = nil
        activity = []
        notifiedActivity = nil
        notice = nil
        selected = nil
        updateBadge()
    }

    func deleteAccount(password: String) {
        perform {
            guard let session = self.session else { return }
            try await session.deleteAccount(password: password)
            self.signedOut()
        }
    }

    func logout() {
        let old = session
        signedOut()
        Task { await old?.logout() }
    }
}
