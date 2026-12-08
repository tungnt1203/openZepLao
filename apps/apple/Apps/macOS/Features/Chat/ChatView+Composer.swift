import AppKit
import OpenZelKit
import SwiftUI

/// Ô nhập, trả lời và sửa tin.
extension ChatView {
    /// Một hàng: nút đính kèm, ô nhập, nút gửi.
    var composer: some View {
        VStack(spacing: 0) {
            Divider()
            if let preview, preview.url == draftLink {
                HStack {
                    LinkCard(preview: preview)
                    Spacer()
                    IconButton(icon: "xmark", title: "Gửi không kèm xem trước") { skippedLink = preview.url }
                }
                .padding(.horizontal, 12).padding(.top, 8)
            }
            if !attached.isEmpty {
                AttachmentTray(items: attached) { item in
                    model.attachments[peer.id]?.removeAll { $0.id == item.id }
                }
            }
            HStack(alignment: .bottom, spacing: 8) {
                HStack(spacing: 0) {
                    IconButton(icon: "paperclip", title: "Gửi ảnh hoặc file") { pickingFile = true }
                    IconButton(icon: "face.dashed", title: "Sticker", active: pickingSticker) { pickingSticker.toggle() }
                        .popover(isPresented: $pickingSticker, arrowEdge: .top) {
                            StickerPicker { sticker in
                                pickingSticker = false
                                model.perform { try await model.session?.sendSticker(sticker, to: peer) }
                            }
                        }
                    IconButton(icon: "mic", title: "Ghi tin nhắn thoại") { model.perform { try await recorder.start() } }
                        .disabled(recorder.started != nil)
                    if chat?.isGroup == true, chat?.cloud != true {
                        IconButton(icon: "chart.bar", title: "Tạo bình chọn") { creatingPoll = true }
                    }
                }
                .padding(.bottom, 2)
                HStack(alignment: .bottom, spacing: 4) {
                    TextField("Nhắn tin tới \(peer.display_name)", text: $draft, axis: .vertical)
                        .textFieldStyle(.plain)
                        .font(.system(size: 14))
                        .lineLimit(1...5)
                        .focused($typingFocused)
                        // Enter gửi, Shift+Enter xuống dòng.
                        .onKeyPress(keys: [.return]) { press in
                            guard !press.modifiers.contains(.shift) else { return .ignored }
                            send()
                            return .handled
                        }
                        .onChange(of: draft) {
                            if !draft.isEmpty, chat?.pending == false { model.userIsTyping(to: peer.id) }
                        }
                        .padding(.vertical, 8)
                    IconButton(icon: "face.smiling", title: "Biểu tượng cảm xúc", active: pickingEmoji) { pickingEmoji.toggle() }
                        .popover(isPresented: $pickingEmoji, arrowEdge: .top) {
                            EmojiPicker { draft += $0 }
                        }
                        .padding(.bottom, 2)
                }
                .padding(.leading, 14).padding(.trailing, 4)
                .background(Theme.field, in: RoundedRectangle(cornerRadius: 18))
                if draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && attached.isEmpty {
                    Button {
                        model.perform { try await model.session?.send("👍", to: peer) }
                    } label: { Text("👍").font(.system(size: 22)).frame(width: 36, height: 34) }
                        .buttonStyle(.plain)
                        .help("Gửi nhanh 👍")
                        .accessibilityLabel("Gửi nhanh 👍")
                } else {
                    Button(action: send) {
                        Image(systemName: "paperplane.fill")
                            .foregroundStyle(.white)
                            .frame(width: 34, height: 34)
                            .background(Theme.accent, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .help("Gửi (Enter)")
                    .accessibilityLabel("Gửi")
                    .padding(.horizontal, 1)
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 8)
        }
        .background(Theme.panel)
        // Chờ ngừng gõ rồi mới tải, để không truy cập link còn gõ dở.
        .task(id: draftLink) {
            guard let link = draftLink, preview?.url != link else { return }
            try? await Task.sleep(for: .milliseconds(800))
            guard !Task.isCancelled else { return }
            let found = await LinkFetcher.preview(of: link)
            if !Task.isCancelled { preview = found }
        }
        .disabled(chat?.left == true || readOnly)
        .onAppear {
            typingFocused = true
            watchPaste()
        }
        .onDisappear { pasteMonitor.map(NSEvent.removeMonitor) }
    }

    /// File chờ gửi; đang sửa tin thì không gửi kèm.
    var attached: [Attachment] { editingId == nil ? model.attachments[peer.id] ?? [] : [] }

    var canAttach: Bool { editingId == nil && chat?.left != true && !readOnly && !isBlocked }

    /// Ô nhập chữ nuốt ⌘V, nên phải bắt phím trước nó.
    func watchPaste() {
        pasteMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            // `keyCode` 9 là phím V, đúng cả khi đang bật bộ gõ khác.
            guard event.modifierFlags.intersection([.command, .option, .control, .shift]) == .command,
                  event.keyCode == 9 || event.charactersIgnoringModifiers == "v",
                  typingFocused, canAttach, event.window?.isKeyWindow == true,
                  let pasted = Attachment.pasted(.general)
            else { return event }
            if let image = pasted.image {
                if image.count <= maxFileSize {
                    model.attach([Attachment(name: "anh-dan.png", data: image)], to: peer.id)
                } else {
                    model.error = AppModel.describe(APIError("file_too_large"))
                }
            } else {
                model.attach(pasted.files, to: peer.id)
            }
            return nil
        }
    }

    /// Link đầu tiên đang gõ, nếu cần xem trước.
    var draftLink: String? {
        guard model.sendsLinkPreviews, editingId == nil,
              let link = Timeline.links(in: draft).first?.url.absoluteString, link != skippedLink
        else { return nil }
        return link
    }

    func startEditing(_ line: ChatLine) {
        if editingId == nil { savedDraft = draft }
        replyingId = nil
        editingId = line.id
        draft = line.text
        typingFocused = true
    }

    func stopEditing() {
        editingId = nil
        draft = savedDraft
    }

    func send() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        let files = attached
        guard !text.isEmpty || !files.isEmpty else { return }
        guard text.count <= 4000 else { model.error = "Tin dài quá 4000 ký tự"; return }
        if let editing = editingId {
            stopEditing()
            model.perform { try await model.session?.edit(editing, text: text, peer: peer) }
            return
        }
        let linked = preview?.url == draftLink ? preview : nil
        draft = ""
        preview = nil
        skippedLink = nil
        let quoted = replying
        replyingId = nil
        model.attachments[peer.id] = nil
        model.send(text, with: files, to: peer, replyingTo: quoted, preview: linked)
    }
}
