#if DEBUG
import AppKit
import CryptoKit
import OpenZelKit
import SwiftUI

/// Chụp cửa sổ app với dữ liệu mẫu để xem giao diện, không cần quyền ghi màn hình.
/// Chỉ chạy khi đặt `OPENZEL_SNAPSHOT=<thư mục>`; nên dùng kèm server thử và `OPENZEL_DATA_DIR` tạm.
@MainActor
enum Snapshot {
    private struct Keys: KeyProvider {
        let value = SymmetricKey(size: .bits256)
        func key(for userId: String) throws -> SymmetricKey { value }
    }

    static func runIfAsked(_ model: AppModel) async {
        let environment = ProcessInfo.processInfo.environment
        guard let output = environment["OPENZEL_SNAPSHOT"], environment["OPENZEL_DATA_DIR"] != nil,
              let address = environment["OPENZEL_URL"], let server = URL(string: address)
        else { return }
        do {
            try await run(model, server: server, output: URL(fileURLWithPath: output))
        } catch {
            print("snapshot: \(error)")
        }
        exit(0)
    }

    private static func run(_ model: AppModel, server: URL, output: URL) async throws {
        try await save("dang-nhap", output)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("snapshot-\(UUID())")
        let password = "mat-khau-thu"
        func phone() -> String { "+1" + String(format: "%010d", Int.random(in: 0..<10_000_000_000)) }
        func friend(_ name: String) async throws -> (String, Session) {
            let number = phone()
            try await Session.register(server: server, phone: number, password: password, name: name)
            let session = try await Session.login(
                server: server, phone: number, password: password,
                directory: root.appendingPathComponent(number), keys: Keys())
            try await session.connect()
            return (number, session)
        }
        let (_, lan) = try await friend("Trần Thị Lan")
        let (_, minh) = try await friend("Lê Quang Minh")
        let mine = phone()
        try await Session.register(server: server, phone: mine, password: password, name: "Nguyễn Văn An")
        model.login(phone: mine, password: password, name: nil)
        while model.session == nil { try await Task.sleep(for: .milliseconds(100)) }
        guard let me = model.session else { return }
        for other in [lan, minh] {
            try await me.addFriend(other.me.id)
            try await other.addFriend(me.me.id)
        }
        let lanUser = User(id: lan.me.id, display_name: lan.me.display_name)
        let minhUser = User(id: minh.me.id, display_name: minh.me.display_name)
        func pause() async throws { try await Task.sleep(for: .milliseconds(400)) }
        try await me.send("Chiều nay rảnh không, đi cà phê nhé?", to: minhUser)
        try await pause()
        try await minh.sync()
        try await minh.send("Ok, 5 giờ nha", to: me.me)
        try await pause()
        try await me.send("Chào Lan, gửi giúp mình tài liệu hôm qua với", to: lanUser)
        try await pause()
        try await lan.sync()
        try await lan.send("Được rồi, đợi mình một chút nhé. Mình đang tổng hợp lại cho đầy đủ rồi gửi luôn một thể 😊", to: me.me)
        try await lan.send("Xong rồi đó", to: me.me)
        try await pause()
        let group = try await me.createGroup(name: "Nhóm cuối tuần", members: [lan.me.id, minh.me.id])
        try await pause()
        try await me.createPoll("Cuối tuần đi đâu?", options: ["Đà Lạt", "Vũng Tàu", "Ở nhà ngủ"], in: group)
        try await me.sync()
        try await model.refresh()
        try await pause()
        // Tin đã sửa, nhắc hẹn đến hạn, nhãn và bản nháp.
        if let sent = await me.chats().first(where: { $0.id == lanUser.id })?.lines.first(where: { $0.kind == .mine }) {
            try await me.edit(sent.id, text: "Chào Lan, gửi giúp mình tài liệu họp hôm qua với", peer: lanUser)
            try await me.setReminder(Date(), lineId: sent.id, peerId: lanUser.id)
        }
        try await me.setLabel("Công việc", peerId: lanUser.id)
        try await me.setDraft("Mai mình qua đón", peerId: minhUser.id)
        model.now = Date()
        model.selected = lanUser
        try await save("chat", output)
        let showInfo = UserDefaults.standard.object(forKey: "showInfo")
        UserDefaults.standard.set(true, forKey: "showInfo")
        // Dựng lại khung chat để cột mới được vẽ từ đầu.
        model.selected = nil
        try await Task.sleep(for: .milliseconds(300))
        model.selected = lanUser
        try await save("thong-tin", output)
        UserDefaults.standard.set(showInfo, forKey: "showInfo")
        try await model.refresh()
        try await render("them-ban", AddFriendSheet(model: model).environment(model), output)
        model.tab = .contacts
        try await save("danh-ba", output)
        model.tab = .messages
        try await render("cai-dat", SettingsSheet(model: model).environment(model), output)
        NSApp.appearance = NSAppearance(named: .darkAqua)
        try await save("toi", output)
        NSApp.appearance = nil
        // Ảnh gộp lưới, sticker và link.
        for color in [NSColor.systemTeal, .systemOrange, .systemPink, .systemGreen] {
            try await me.sendFile(sample(color), name: "anh.png", to: group)
        }
        try await me.sendSticker("🥰", to: group)
        try await me.send(
            "Xem địa điểm ở https://example.com/da-lat nhé", to: group,
            preview: LinkPreview(
                url: "https://example.com/da-lat", title: "Đà Lạt: 10 quán cà phê nên ghé", image: sample(.systemGreen)))
        model.selected = group
        try await save("nhom", output)
        try await me.setGroupAvatar(sample(.systemIndigo), groupId: group.id)
        try await model.refresh()
        try await render("thanh-vien", GroupSheet(model: model, groupId: group.id).environment(model), output)
        try await render("cai-dat-bao-mat", SettingsSheet(model: model, section: .security).environment(model), output)
        try await render("sua-ho-so", EditProfileSheet(model: model).environment(model), output)
        try await render("ho-so", ProfileSheet(model: model, user: lanUser).environment(model), output)
        // Khung chờ gửi, và ⌘V nhận đúng loại nội dung (dùng bảng tạm riêng, không đụng của người dùng).
        let board = NSPasteboard(name: NSPasteboard.Name("openzel-thu-\(UUID())"))
        board.clearContents()
        board.setData(sample(.systemRed), forType: .png)
        print("dan anh: \(Attachment.pasted(board)?.image != nil)")
        board.clearContents()
        board.setString("chu", forType: .string)
        board.setData(sample(.systemRed), forType: .png)
        print("co chu thi dan chu: \(Attachment.pasted(board) == nil)")
        let file = output.appendingPathComponent("tai-lieu.txt")
        try Data("noi dung".utf8).write(to: file)
        board.clearContents()
        board.writeObjects([file as NSURL])
        print("dan file: \(Attachment.pasted(board)?.files.map(\.lastPathComponent) == ["tai-lieu.txt"])")
        board.releaseGlobally()
        model.attach([Attachment(name: "anh-dan.png", data: sample(.systemRed))], to: group.id)
        model.attach([file], to: group.id)
        try await save("cho-gui", output)
        model.attachments = [:]
        model.uploads = [
            Upload(peerId: group.id, name: "video-hop-lop.mp4", cancellable: true, progress: 0.42, task: Task {}),
            Upload(peerId: group.id, name: "bao-cao-thang-12.pdf", cancellable: true),
        ]
        try await save("dang-tai", output)
        model.uploads = []
        // Mở hội thoại có nhiều tin chưa đọc.
        for number in 1...25 { try await lan.send("Tin chưa đọc số \(number)", to: me.me) }
        try await Task.sleep(for: .seconds(2))
        try await model.refresh()
        model.selected = lanUser
        try await save("chua-doc", output)
        // Nhảy tới một tin cũ như khi bấm kết quả tìm kiếm.
        model.selected = nil
        try await me.markRead(lanUser.id)
        try await model.refresh()
        if let old = model.chats.first(where: { $0.id == lanUser.id })?.lines.first(where: { $0.text == "Tin chưa đọc số 3" }) {
            model.jumpTo = (lanUser.id, old.id)
            model.selected = lanUser
            try await save("nhay-toi", output)
        }
        let cloud = try await me.openCloud()
        try await me.send("Mật khẩu wifi nhà: nhớ đổi cuối tháng", to: cloud)
        try await model.refresh()
        model.selected = cloud
        try await save("cloud", output)
        try await lan.createPost("Sáng nay trời đẹp quá!", images: [sample(.systemTeal), sample(.systemOrange)])
        try await minh.createPost("Đang ở quán quen ☕️", images: [], moment: true)
        // Chuyển lịch sử: một "máy" nữa của cùng tài khoản đóng vai máy kia.
        let other = try await Session.login(
            server: server, phone: mine, password: password,
            directory: root.appendingPathComponent("may-hai"), keys: Keys(), deviceName: "MacBook mới")
        try await model.refresh()
        try await render("cai-dat-thiet-bi", SettingsSheet(model: model, section: .devices).environment(model), output)
        _ = try await other.requestHistory()
        if let offer = try await me.historyOffer() {
            try await render("chuyen-may-cu", TransferSheet(model: model, offer: offer).environment(model), output)
        }
        // Máy này xin, máy kia nhận sau một chút để hộp thoại hiện mã.
        let accepting = Task {
            try await Task.sleep(for: .milliseconds(500))
            if let offer = try await other.historyOffer() { _ = try await other.accept(offer) }
        }
        try await render("chuyen-may-moi", TransferSheet(model: model).environment(model), output, wait: 4)
        try await accepting.value
        model.tab = .diary
        try await save("nhat-ky", output)
        try await render(
            "dang-bai", NewPostSheet(model: model, moment: false) {}.environment(model), output)
        if let me = model.session?.me {
            try await model.session?.createPost("Cuối tuần đi cà phê không?", images: [], moment: false)
            if let post = try await minh.posts(author: me.id).first {
                try await minh.like(true, postId: post.id)
                try await minh.comment("Đi luôn!", postId: post.id)
                if let said = try await minh.comments(post.id).first {
                    try await model.session?.comment("5 giờ chiều nhé", postId: post.id, replyTo: said.id)
                }
                try await model.session?.editPost(post.id, text: "Cuối tuần đi cà phê không mọi người?", onlyMe: false)
                if let fresh = try await model.session?.post(post.id) {
                    try await render("binh-luan", PostCard(model: model, post: fresh) {}.frame(width: 520).environment(model), output, wait: 2)
                    try await render("sua-bai", EditPostSheet(model: model, post: fresh) {}.environment(model), output)
                }
            }
            try await model.refresh()
            model.diaryAuthor = me
            try await save("nhat-ky-mot-nguoi", output)
            model.diaryAuthor = nil
        }
        model.tab = .messages
    }

    /// Chụp một khung không nằm trong cửa sổ chính, ví dụ hộp thoại.
    private static func render(_ name: String, _ content: some View, _ output: URL, wait: Int = 1) async throws {
        let host = NSHostingView(rootView: content)
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: host.fittingSize), styleMask: [.borderless],
            backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderFront(nil)
        defer { window.close() }
        try await Task.sleep(for: .seconds(wait))
        guard let image = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: image)
        try image.representation(using: .png, properties: [:])?.write(to: output.appendingPathComponent("\(name).png"))
    }

    private static func sample(_ color: NSColor) -> Data {
        let image = NSImage(size: NSSize(width: 200, height: 150), flipped: false) { rect in
            color.setFill()
            rect.fill()
            return true
        }
        return image.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:))?
            .representation(using: .png, properties: [:]) ?? Data()
    }

    private static func save(_ name: String, _ output: URL) async throws {
        try await Task.sleep(for: .seconds(2))
        guard let view = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil })?.contentView,
              let image = view.bitmapImageRepForCachingDisplay(in: view.bounds)
        else { return print("snapshot: không có cửa sổ") }
        view.cacheDisplay(in: view.bounds, to: image)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        try image.representation(using: .png, properties: [:])?.write(to: output.appendingPathComponent("\(name).png"))
    }
}
#endif
