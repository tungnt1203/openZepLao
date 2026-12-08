import AppKit
import OpenZelKit
import SwiftUI

struct ChatView: View {
    @Bindable var model: AppModel
    let peer: User
    @State var draft = ""
    @State var showingNumber = false
    @State var editingId: String?
    /// Chữ đang gõ trước khi bấm sửa, trả lại sau khi sửa xong.
    @State var savedDraft = ""
    @State var searching = false
    @State var search = ""
    @State var match = 0
    @State var shown = 50
    /// Chốt lúc mở hội thoại, vì ngay sau đó tin được đánh dấu đã đọc.
    @State var firstUnread: String?
    /// Chưa đọc nhiều hơn một màn hình thì mở từ chỗ đó thay vì từ cuối.
    @State var opensAtUnread = false
    @State var atBottom = true
    /// Tin mới đến trong lúc đang xem tin cũ.
    @State var missed = 0
    @State var pickingFile = false
    @State var replyingId: String?
    @State var forwarding: Forwarding?
    /// Có giá trị nghĩa là đang chọn nhiều tin.
    @State var selected: Set<String>?
    @State var showingGroup = false
    @State var showingProfile = false
    @State var showingMedia = false
    @AppStorage("showInfo") var showingInfo = false
    @State var pickingEmoji = false
    @State var pickingSticker = false
    @State var viewing: ChatLine?
    @State var creatingPoll = false
    @State var preview: LinkPreview?
    /// Link người dùng đã chọn không kèm xem trước.
    @State var skippedLink: String?
    @State var pasteMonitor: Any?
    @State var recorder = VoiceRecorder()
    @FocusState var typingFocused: Bool
    @Environment(\.controlActiveState) var windowState

    init(model: AppModel, peer: User) {
        self.model = model
        self.peer = peer
        let chat = model.chats.first { $0.id == peer.id }
        let lines = chat?.lines ?? []
        let first = Timeline.firstUnread(lines, unread: chat?.unread ?? 0)
        _firstUnread = State(initialValue: first)
        if let index = lines.firstIndex(where: { $0.id == first }) {
            let after = lines.count - index
            _opensAtUnread = State(initialValue: after > 12)
            // Mốc đáy chưa từng hiện thì không tự báo là đã khuất.
            _atBottom = State(initialValue: after <= 12)
            // Nhiều thì chỉ nạp từ ngay trước tin chưa đọc, nên đầu khung chính là chỗ cần đọc.
            _shown = State(initialValue: after > 12 ? after + 2 : 50)
        }
    }

    var chat: Chat? { model.chats.first { $0.id == peer.id } }
    /// Tin đang trả lời; bị thu hồi hay xoá thì thôi.
    var replying: ChatLine? {
        chat?.lines.first { $0.id == replyingId && $0.kind != .notice && $0.recalled != true }
    }
    /// Tên nhắc được trong nhóm, trừ mình.
    var mentionNames: [String] {
        guard let members = chat?.members else { return [] }
        return [Mentions.everyone] + members.filter { $0.id != model.session?.me.id }.map(\.display_name)
    }
    var suggestions: [String] { Mentions.suggestions(for: draft, names: mentionNames) }
    var readOnly: Bool { chat?.isReadOnly(for: model.session?.me.id ?? "") == true }
    var isBlocked: Bool { model.blocked.contains { $0.id == peer.id } }

    var body: some View {
        HStack(spacing: 0) {
        VStack(spacing: 0) {
            header
            Divider()
            if chat?.pending == true {
                HStack {
                    Text("Người này đang ở mục tin nhắn chờ")
                    Spacer()
                    Button("Chấp nhận") { act { try await $0.accept(peer.id) } }
                    Button("Chặn", role: .destructive) {
                        if confirmed(
                            "Chặn \(peer.display_name)?",
                            "Hai bên không nhắn tin được cho nhau cho tới khi bạn bỏ chặn.", action: "Chặn")
                        {
                            act { try await $0.block(peer.id) }
                        }
                    }
                }
                .padding(8)
                .background(.quaternary)
            }
            if chat?.keyChanged == true {
                HStack {
                    Label("Thiết bị hoặc khoá bảo mật đã thay đổi từ lần bạn so khớp", systemImage: "exclamationmark.shield")
                    Spacer()
                    Button("Xem mã an toàn") { showingNumber = true }
                }
                .padding(8)
                .background(Color.orange.opacity(0.25))
            }
            ScrollViewReader { proxy in
            if searching { searchBar(proxy) }
            if let chat, !chat.pinnedLines.isEmpty { pinBar(chat, proxy) }
            ScrollView {
                LazyVStack(spacing: 2) {
                    if (chat?.lines.count ?? 0) > shown {
                        Button("Xem tin cũ hơn") { shown += 50 }.buttonStyle(.link)
                    } else {
                        intro
                    }
                    let rows = Timeline.albums(Array((chat?.lines ?? []).suffix(shown)))
                    let lines = rows.flatMap { $0 }
                    ForEach(Array(rows.enumerated()), id: \.element.first?.id) { position, row in
                        let line = row[0]
                        let before = rows[..<position].flatMap { $0 }
                        // Thông báo không có giờ: so với tin có giờ gần nhất.
                        let newDay = Timeline.startsDay(line, after: before.last { $0.date != nil }?.date)
                        if newDay, let date = line.date {
                            Text(Timeline.dayLabel(date))
                                .font(.caption2).foregroundStyle(.secondary)
                                .padding(.horizontal, 10).padding(.vertical, 3)
                                .background(.quaternary, in: Capsule())
                                .padding(.vertical, 8)
                        }
                        let first = newDay || !(before.last.map { Timeline.sameRun($0, line) } ?? false)
                        let next = before.count + row.count
                        let last = next >= lines.count || !Timeline.sameRun(row[row.count - 1], lines[next])
                        if row.contains(where: { $0.id == firstUnread }) { unreadDivider }
                        // Giờ, "Đã xem" và trạng thái gửi tính theo ảnh cuối của hàng.
                        selectable(row) { bubble(row[row.count - 1], album: row, first: first, last: last) }
                            .padding(.top, first ? 6 : 0)
                    }
                    // Mốc đáy: còn thấy nó nghĩa là đang xem tin mới nhất.
                    Color.clear.frame(height: 1).id(Self.bottom)
                        .onAppear { atBottom = true; missed = 0 }
                        .onDisappear { atBottom = false }
                }
                .padding()
            }
            .overlay(alignment: .bottomTrailing) {
                if !atBottom { jumpDown(proxy) }
            }
            .onChange(of: chat?.lines.count ?? 0) { old, new in
                guard new > old else { return }
                let added = chat?.lines.suffix(new - old) ?? []
                if atBottom || added.contains(where: { $0.kind == .mine }) {
                    // Đang ở cuối, hoặc mình vừa gửi, thì theo tin mới.
                    DispatchQueue.main.async { proxy.scrollTo(Self.bottom, anchor: .bottom) }
                } else {
                    // Giữ nguyên các tin đang đọc, không đẩy chúng ra khỏi khung đã nạp.
                    shown += new - old
                    missed += added.filter { $0.kind == .theirs }.count
                }
            }
            .defaultScrollAnchor(opensAtUnread ? .top : .bottom)
            .background(Theme.canvas)
            .task(id: model.jumpTo?.lineId) {
                guard let target = model.jumpTo, target.peerId == peer.id else { return }
                // Chờ khung dựng xong, kẻo bị neo đáy ghi đè.
                try? await Task.sleep(for: .milliseconds(150))
                if let line = chat?.lines.first(where: { $0.id == target.lineId }) { jump(to: line, proxy) }
                model.jumpTo = nil
            }
            }
            if !suggestions.isEmpty {
                ScrollView(.horizontal) {
                    HStack {
                        ForEach(suggestions, id: \.self) { name in
                            Button("@\(name)") {
                                draft = Mentions.complete(draft, with: name)
                                typingFocused = true
                            }
                        }
                    }
                    .padding(.horizontal, 12).padding(.top, 6)
                }
            }
            if let typing = model.typing[peer.id] {
                Text("\(chat?.name(of: typing.user) ?? peer.display_name) đang gõ…")
                    .font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12)
            }
            UploadList(uploads: model.uploads.filter { $0.peerId == peer.id }, cancel: model.cancelUpload)
            if editingId != nil {
                HStack {
                    Label("Đang sửa tin", systemImage: "pencil").font(.caption.bold())
                    Spacer()
                    Button { stopEditing() } label: { Image(systemName: "xmark") }
                        .buttonStyle(.plain)
                        .keyboardShortcut(.cancelAction)
                }
                .padding(.horizontal, 12).padding(.top, 6)
            }
            if let replying {
                HStack {
                    Image(systemName: "arrowshape.turn.up.left")
                    VStack(alignment: .leading) {
                        Text("Trả lời \(replying.kind == .mine ? "chính bạn" : replying.sender.flatMap { chat?.name(of: $0) } ?? peer.display_name)").font(.caption.bold())
                        Text(replying.text).font(.caption).lineLimit(1)
                    }
                    Spacer()
                    Button { replyingId = nil } label: { Image(systemName: "xmark") }
                        .buttonStyle(.plain)
                        .keyboardShortcut(.cancelAction)
                }
                .padding(.horizontal, 12).padding(.top, 6)
            }
            if chat?.left == true {
                Text("Bạn không còn trong nhóm này").foregroundStyle(.secondary).padding(8)
            } else if readOnly {
                Text("Chỉ trưởng và phó nhóm được gửi tin").foregroundStyle(.secondary).padding(8)
            }
            if let started = recorder.started {
                HStack {
                    Image(systemName: "record.circle").foregroundStyle(.red)
                    Text("Đang ghi âm")
                    Text(started, style: .timer).monospacedDigit()
                    Spacer()
                    Button("Huỷ") { _ = recorder.stop(keep: false) }
                    Button("Gửi") {
                        if let voice = recorder.stop(keep: true) {
                            model.sendVoice(voice.data, name: voice.name, to: peer)
                        }
                    }
                }
                .padding(.horizontal, 12).padding(.top, 6)
            }
            // Lỗi của thao tác hiện ngay trên ô nhập.
            if let error = model.error {
                HStack {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption).foregroundStyle(.red)
                    Spacer()
                    Button { model.error = nil } label: { Image(systemName: "xmark") }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Đóng thông báo lỗi")
                }
                .padding(.horizontal, 12).padding(.top, 6)
            }
            if selected == nil { composer } else { selectionBar }
        }
        if showingInfo {
            Divider()
            InfoPanel(
                model: model, peer: peer,
                openMedia: { showingMedia = true }, openMembers: { showingGroup = true },
                openProfile: openProfile, openNumber: { showingNumber = true })
        }
        }
        .background(Theme.panel)
        // Đổi hội thoại thì bỏ bản đang ghi.
        .onAppear { draft = chat?.draft ?? "" }
        .onDisappear {
            _ = recorder.stop(keep: false)
            let (text, id, session) = (editingId == nil ? draft : savedDraft, peer.id, model.session)
            model.perform { try await session?.setDraft(text, peerId: id) }
        }
        .fileImporter(isPresented: $pickingFile, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { model.attach(urls, to: peer.id) }
        }
        .sheet(item: $viewing) { ImageViewer(model: model, chatId: peer.id, lineId: $0.id) }
        // Chỉ tính là đã đọc khi cửa sổ đang được dùng.
        .onChange(of: chat?.unread, initial: true) { markRead() }
        .onChange(of: windowState) { markRead() }
        .sheet(isPresented: $showingNumber) { safetySheet }
        .sheet(isPresented: $showingGroup) { GroupSheet(model: model, groupId: peer.id) }
        .sheet(isPresented: $showingProfile) { ProfileSheet(model: model, user: peer) }
        .sheet(isPresented: $showingMedia) { MediaSheet(model: model, chatId: peer.id) }
        .sheet(isPresented: $creatingPoll) { NewPollSheet(model: model, group: peer) }
        // Kéo file từ Finder vào khung chat để chờ gửi.
        .dropDestination(for: URL.self) { urls, _ in
            let files = urls.filter(\.isFileURL)
            guard canAttach, !files.isEmpty else { return false }
            model.attach(files, to: peer.id)
            return true
        }
        .sheet(item: $forwarding) { item in
            ForwardSheet(model: model, lines: item.lines) { selected = nil }
        }
    }

    static let bottom = "cuoi-hoi-thoai"

    var unreadDivider: some View {
        HStack(spacing: 8) {
            VStack { Divider() }
            Text("Tin chưa đọc").font(.caption2.bold()).foregroundStyle(Theme.accent).fixedSize()
            VStack { Divider() }
        }
        .padding(.vertical, 6)
    }

    func jumpDown(_ proxy: ScrollViewProxy) -> some View {
        Button {
            missed = 0
            withAnimation { proxy.scrollTo(Self.bottom, anchor: .bottom) }
        } label: {
            HStack(spacing: 6) {
                if missed > 0 { Text("\(missed) tin mới").font(.caption.bold()) }
                Image(systemName: "chevron.down")
            }
            .padding(.horizontal, 12).frame(height: 34)
            .background(Theme.panel, in: Capsule())
            .shadow(radius: 3, y: 1)
        }
        .buttonStyle(.plain)
        .padding(12)
        .help("Xuống tin mới nhất")
        .accessibilityLabel("Xuống tin mới nhất")
    }

    func markRead() {
        guard windowState != .inactive, chat?.unread != nil else { return }
        model.perform { try await model.session?.markRead(peer.id) }
    }

    func act(_ work: @escaping (Session) async throws -> Void) { model.update(work) }

}
