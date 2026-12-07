import AppKit
import OpenZelKit
import SwiftUI

/// Soạn bài hoặc khoảnh khắc: xem trước ảnh, bỏ từng ảnh, kéo thả ảnh vào.
struct NewPostSheet: View {
    let model: AppModel
    let moment: Bool
    let posted: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var onlyMe = false
    @State private var tagged: Set<String> = []
    @State private var photos: [Photo] = []
    @State private var picking = false
    @State private var sending = false
    @State private var problem: String?

    private struct Photo: Identifiable {
        let id = UUID()
        let data: Data
        let preview: NSImage
    }

    private var limit: Int { moment ? 1 : 4 }
    private var empty: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && photos.isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(moment ? "Khoảnh khắc 24 giờ" : "Đăng bài").font(.headline)
            AudiencePicker(onlyMe: $onlyMe)
            if !onlyMe && !model.friends.friends.isEmpty { tagMenu }
            Text("Không mã hoá đầu cuối.").font(.caption).foregroundStyle(.secondary)
            TextField(moment ? "Vài chữ…" : "Bạn đang nghĩ gì?", text: $text, axis: .vertical)
                .textFieldStyle(.plain)
                .lineLimit(4...10)
                .padding(10)
                .background(Theme.field, in: RoundedRectangle(cornerRadius: 8))
            HStack(spacing: 8) {
                ForEach(photos) { photo in thumbnail(photo) }
                if photos.count < limit {
                    Button { picking = true } label: {
                        VStack(spacing: 4) {
                            Image(systemName: "photo.badge.plus").font(.title2)
                            Text("Thêm ảnh").font(.caption)
                        }
                        .frame(width: 88, height: 88)
                        .background(Theme.field, in: RoundedRectangle(cornerRadius: 8))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            Text(moment ? "Một ảnh. Có thể kéo ảnh vào đây." : "Tối đa 4 ảnh. Có thể kéo ảnh vào đây.")
                .font(.caption).foregroundStyle(.secondary)
            if let error = problem ?? model.error { Text(error).font(.caption).foregroundStyle(.red) }
            HStack {
                if sending { ProgressView().controlSize(.small) }
                Spacer()
                Button("Huỷ") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Đăng", action: send)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(sending || empty)
            }
        }
        .padding(20)
        .frame(width: 420)
        .fileImporter(isPresented: $picking, allowedContentTypes: [.image], allowsMultipleSelection: !moment) { result in
            if case .success(let urls) = result { add(urls) }
        }
        .dropDestination(for: URL.self) { urls, _ in
            add(urls)
            return true
        }
    }

    private var tagMenu: some View {
        Menu(tagged.isEmpty ? "Gắn thẻ bạn bè" : "Đã gắn thẻ \(tagged.count) người") {
            ForEach(model.friends.friends) { friend in
                Toggle(friend.display_name, isOn: Binding(
                    get: { tagged.contains(friend.id) },
                    set: { on in
                        if !on { tagged.remove(friend.id) } else if tagged.count < 20 { tagged.insert(friend.id) }
                    }))
            }
        }
        .fixedSize()
    }

    private func thumbnail(_ photo: Photo) -> some View {
        Image(nsImage: photo.preview).resizable().scaledToFill()
            .frame(width: 88, height: 88)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(alignment: .topTrailing) {
                Button { photos.removeAll { $0.id == photo.id } } label: {
                    Image(systemName: "xmark.circle.fill")
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, .black.opacity(0.6))
                        .font(.title3)
                }
                .buttonStyle(.plain)
                .padding(3)
                .accessibilityLabel("Bỏ ảnh")
            }
    }

    /// Đọc ngay lúc chọn để xem trước; tệp lỗi hoặc quá lớn thì báo và bỏ qua.
    private func add(_ urls: [URL]) {
        problem = nil
        for url in urls {
            guard photos.count < limit else {
                problem = "Chỉ được \(limit) ảnh"
                return
            }
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= maxFileSize else {
                problem = "Không đọc được hoặc ảnh quá lớn: \(url.lastPathComponent)"
                continue
            }
            guard let data = try? Data(contentsOf: url), let preview = NSImage(data: data) else {
                problem = "Không phải ảnh: \(url.lastPathComponent)"
                continue
            }
            photos.append(Photo(data: data, preview: preview))
        }
    }

    private func send() {
        sending = true
        problem = nil
        model.perform {
            defer { sending = false }
            try await model.session?.createPost(text, images: photos.map(\.data), moment: moment, onlyMe: onlyMe,
                tags: onlyMe ? [] : Array(tagged))
            posted()
            dismiss()
        }
    }
}

struct AudiencePicker: View {
    @Binding var onlyMe: Bool

    var body: some View {
        Picker("Ai được xem", selection: $onlyMe) {
            Text("Bạn bè").tag(false)
            Text("Chỉ mình tôi").tag(true)
        }
        .fixedSize()
    }
}

/// Sửa chữ và người xem của bài đã đăng.
struct EditPostSheet: View {
    let model: AppModel
    let post: Post
    let saved: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var text: String
    @State private var onlyMe: Bool
    @State private var sending = false

    init(model: AppModel, post: Post, saved: @escaping () -> Void) {
        self.model = model
        self.post = post
        self.saved = saved
        _text = State(initialValue: post.text)
        _onlyMe = State(initialValue: post.private)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Sửa bài").font(.headline)
            AudiencePicker(onlyMe: $onlyMe)
            TextField("Nội dung", text: $text, axis: .vertical)
                .textFieldStyle(.plain)
                .lineLimit(4...10)
                .padding(10)
                .background(Theme.field, in: RoundedRectangle(cornerRadius: 8))
            if let error = model.error { Text(error).font(.caption).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Huỷ") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Lưu") {
                    sending = true
                    model.perform {
                        defer { sending = false }
                        try await model.session?.editPost(post.id, text: text, onlyMe: onlyMe)
                        saved()
                        dismiss()
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(sending || (post.image_count == 0 && !post.shared && text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
            }
        }
        .padding(20)
        .frame(width: 420)
    }
}

/// Chia sẻ lại một bài, kèm vài chữ nếu muốn.
struct SharePostSheet: View {
    let model: AppModel
    let post: Post
    let shared: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var onlyMe = false
    @State private var sending = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Chia sẻ bài").font(.headline)
            AudiencePicker(onlyMe: $onlyMe)
            TextField("Viết gì đó (không bắt buộc)", text: $text, axis: .vertical)
                .textFieldStyle(.plain)
                .lineLimit(3...8)
                .padding(10)
                .background(Theme.field, in: RoundedRectangle(cornerRadius: 8))
            Text("Chỉ người vốn xem được bài gốc mới thấy nội dung của nó.")
                .font(.caption).foregroundStyle(.secondary)
            if let error = model.error { Text(error).font(.caption).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Huỷ") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Chia sẻ") {
                    sending = true
                    model.perform {
                        defer { sending = false }
                        try await model.session?.createPost(text, images: [], onlyMe: onlyMe, sharing: post.id)
                        shared()
                        dismiss()
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(sending)
            }
        }
        .padding(20)
        .frame(width: 420)
    }
}
