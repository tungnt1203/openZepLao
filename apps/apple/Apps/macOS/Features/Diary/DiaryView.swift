import AppKit
import OpenZelKit
import SwiftUI

/// Nhật ký của mình và bạn bè kèm khoảnh khắc 24 giờ, hoặc của riêng một người.
struct DiaryView: View {
    let model: AppModel
    @State private var posts: [Post] = []
    @State private var moments: [Post] = []
    @State private var more = false
    @State private var composing: Composing?
    @State private var viewing: Post?
    @State private var showingActivity = false
    /// Chưa tải xong lần đầu thì chưa nói là không có bài.
    @State private var loaded = false

    private var author: User? { model.diaryAuthor }

    struct Composing: Identifiable {
        let moment: Bool
        var id: Bool { moment }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                if author != nil {
                    IconButton(icon: "chevron.left", title: "Về Nhật ký chung") { model.diaryAuthor = nil }
                }
                Text(author.map { "Nhật ký của \($0.display_name)" } ?? "Nhật ký").font(.title2.bold()).lineLimit(1)
                Label("Không mã hoá đầu cuối: máy chủ đọc được", systemImage: "lock.open")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                activityButton
                IconButton(icon: "arrow.clockwise", title: "Tải lại") { reload() }
                Button("Đăng bài") { composing = Composing(moment: false) }.buttonStyle(.borderedProminent)
            }
            .padding(.horizontal, 16).frame(height: 68)
            Divider()
            if let error = model.error { Text(error).font(.caption).foregroundStyle(.red).padding(6) }
            ScrollView {
                LazyVStack(spacing: 14) {
                    if author == nil { momentStrip }
                    ForEach(posts) { post in
                        PostCard(model: model, post: post) { reload() }
                    }
                    if posts.isEmpty { empty }
                    if more { Button("Xem bài cũ hơn") { older() } }
                }
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
            }
            .background(Theme.canvas)
        }
        .background(Theme.panel)
        .task(id: author?.id) {
            posts = []
            more = false
            loaded = false
            reload()
        }
        .sheet(item: $composing) { NewPostSheet(model: model, moment: $0.moment) { reload() } }
        .sheet(item: $viewing) { PostSheet(model: model, post: $0) { reload() } }
    }

    @ViewBuilder private var empty: some View {
        if !loaded && model.error == nil {
            ProgressView().padding(30)
        } else {
            VStack(spacing: 8) {
                Image(systemName: "photo.on.rectangle.angled").font(.largeTitle)
                Text("Chưa có bài nào")
                if author == nil || author?.id == model.session?.me.id {
                    Button("Đăng bài đầu tiên") { composing = Composing(moment: false) }
                }
            }
            .foregroundStyle(.secondary)
            .padding(30)
        }
    }

    private var momentStrip: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 14) {
                Button { composing = Composing(moment: true) } label: {
                    bubble("Thêm") { Image(systemName: "plus").font(.title2).foregroundStyle(Theme.accent) }
                }
                .buttonStyle(.plain)
                ForEach(moments) { moment in
                    Button { viewing = moment } label: {
                        bubble(moment.author_name) {
                            Avatar(user: User(id: moment.author_id, display_name: moment.author_name), size: 50)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(12)
        }
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 10))
    }

    private func bubble(_ title: String, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(spacing: 4) {
            content()
                .frame(width: 56, height: 56)
                .overlay(Circle().stroke(Theme.accent, lineWidth: 2))
            Text(title).font(.caption).lineLimit(1).frame(width: 70)
        }
        .contentShape(Rectangle())
    }

    private var activityButton: some View {
        let unread = model.activity.filter(\.unread).count
        return IconButton(icon: unread > 0 ? "bell.badge.fill" : "bell", title: "Thông báo (\(unread) mới)") {
            showingActivity = true
        }
        .popover(isPresented: $showingActivity) {
            ActivityList(model: model) { item in
                showingActivity = false
                model.perform { viewing = try await model.session?.post(item.post_id) }
            }
            .onDisappear { model.markActivitySeen() }
        }
    }

    private func reload() {
        model.perform {
            guard let session = model.session else { return }
            let id = author?.id
            let stories = try await session.posts(moment: true)
            let page = try await session.posts(author: id)
            // Đã chuyển sang xem người khác trong lúc chờ.
            guard id == author?.id else { return }
            moments = stories
            posts = page
            more = page.count == 20
            loaded = true
        }
    }

    private func older() {
        model.perform {
            guard let session = model.session, let last = posts.last else { return }
            let id = author?.id
            let next = try await session.posts(author: id, before: last.seq)
            guard id == author?.id, posts.last?.id == last.id else { return }
            posts += next
            more = next.count == 20
        }
    }
}

struct ActivityList: View {
    let model: AppModel
    let open: (Activity) -> Void

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if model.activity.isEmpty {
                    Text("Chưa có thông báo nào").foregroundStyle(.secondary).padding(20)
                }
                ForEach(model.activity, id: \.self) { item in
                    Button { open(item) } label: {
                        HStack(alignment: .top, spacing: 10) {
                            Avatar(user: User(id: item.user_id, display_name: item.user_name), size: 32)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(Text(item.user_name).bold()) \(item.comment.map { "\(item.reply ? "trả lời bạn" : "bình luận"): \($0)" } ?? (item.tag ? "gắn thẻ bạn trong một bài" : "thả \(item.emoji ?? "❤️") vào bài của bạn"))")
                                    .lineLimit(2)
                                if !item.post_text.isEmpty {
                                    Text(item.post_text).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                            }
                            Spacer()
                        }
                        .padding(10)
                        .background(item.unread ? Theme.selected : .clear)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .frame(width: 320, height: 360)
    }
}

struct PostCard: View {
    let model: AppModel
    let changed: () -> Void
    /// Bản mới nhất từ danh sách; `post` là bản đang hiện, đổi ngay khi thích hay bình luận.
    private let source: Post
    @State private var post: Post
    @State private var comments: [Comment]?
    @State private var draft = ""
    @State private var replyingTo: Comment?
    @State private var editing = false
    @State private var sharing = false
    @State private var viewingOriginal: Post?

    init(model: AppModel, post: Post, changed: @escaping () -> Void) {
        self.model = model
        self.changed = changed
        source = post
        _post = State(initialValue: post)
    }

    private var mine: Bool { post.author_id == model.session?.me.id }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Avatar(user: User(id: post.author_id, display_name: post.author_name), size: 38)
                VStack(alignment: .leading) {
                    Button(post.author_name) {
                        model.diaryAuthor = User(id: post.author_id, display_name: post.author_name)
                    }
                    .buttonStyle(.plain).fontWeight(.bold).help("Xem Nhật ký của người này")
                    if let date = post.date {
                        Text("\(Timeline.dayLabel(date)) \(Timeline.time(date))\(post.edited ? " · đã sửa" : "")\(post.private ? " · chỉ mình tôi" : "")")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if !mine {
                    ReportMenu(model: model, title: "Báo cáo") { try await $0.report(postId: post.id, reason: $1) }
                        .font(.caption)
                }
                if mine {
                    IconButton(icon: "pencil", title: "Sửa bài") { editing = true }
                    IconButton(icon: "trash", title: "Xoá bài") {
                        guard confirmed("Xoá bài này?", "Ảnh, lượt thích và bình luận cũng bị xoá.", action: "Xoá")
                        else { return }
                        model.perform {
                            try await model.session?.deletePost(post.id)
                            changed()
                        }
                    }
                }
            }
            if !post.tags.isEmpty {
                Text("Cùng với \(post.tags.map(\.display_name).joined(separator: ", "))")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if !post.text.isEmpty { Text(post.text).textSelection(.enabled) }
            if post.shared { originalCard }
            if post.image_count > 0 { PostPhotos(model: model, postId: post.id, count: post.image_count) }
            HStack(spacing: 18) {
                Button { toggleLike() } label: {
                    HStack(spacing: 4) {
                        if let reaction = post.reaction {
                            Text(reaction)
                        } else {
                            Image(systemName: "heart")
                        }
                        Text("\(post.likes)")
                        if post.reactions.contains(where: { $0 != post.reaction }) {
                            Text(post.reactions.filter { $0 != post.reaction }.prefix(3).joined())
                        }
                    }
                }
                .accessibilityLabel(post.liked ? "Bỏ cảm xúc" : "Thích")
                .contextMenu {
                    ForEach(Post.emojis, id: \.self) { emoji in Button(emoji) { react(emoji) } }
                }
                Menu {
                    ForEach(Post.emojis, id: \.self) { emoji in Button(emoji) { react(emoji) } }
                } label: { Image(systemName: "face.smiling") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .help("Chọn cảm xúc")
                Button { comments == nil ? loadComments() : (comments = nil) } label: {
                    Label("\(post.comments)", systemImage: "bubble.right")
                }
                .accessibilityLabel("Bình luận")
                // Bài riêng tư và khoảnh khắc không chia sẻ được.
                if !post.private && !post.moment && (!post.shared || post.original != nil) {
                    Button { sharing = true } label: { Image(systemName: "arrowshape.turn.up.right") }
                        .help("Chia sẻ")
                }
            }
            .buttonStyle(.plain)
            if let comments {
                Divider()
                ForEach(threaded(comments)) { comment in
                    HStack(alignment: .top) {
                        Text("\(Text(comment.author_name).bold())  \(comment.text)").textSelection(.enabled)
                        Spacer()
                        Button("Trả lời") { replyingTo = comment }
                            .buttonStyle(.plain).font(.caption).foregroundStyle(.secondary)
                        if comment.author_id != model.session?.me.id {
                            ReportMenu(model: model, title: "Báo cáo") {
                                try await $0.report(postId: post.id, commentId: comment.id, reason: $1)
                            }
                            .font(.caption)
                        }
                        if mine || comment.author_id == model.session?.me.id {
                            Button { remove(comment) } label: { Image(systemName: "xmark") }
                                .buttonStyle(.plain).foregroundStyle(.secondary).help("Xoá bình luận")
                        }
                    }
                    .padding(.leading, comment.parent_id == nil ? 0 : 28)
                }
                if let replyingTo {
                    HStack {
                        Text("Đang trả lời \(replyingTo.author_name)").font(.caption).foregroundStyle(.secondary)
                        Button("Huỷ") { self.replyingTo = nil }.buttonStyle(.plain).font(.caption)
                    }
                }
                TextField("Viết bình luận rồi Enter", text: $draft)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(send)
            }
        }
        .padding(14)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 10))
        .onChange(of: source) { post = source }
        .sheet(isPresented: $sharing) { SharePostSheet(model: model, post: post, shared: changed) }
        .sheet(item: $viewingOriginal) { PostSheet(model: model, post: $0, changed: changed) }
        .sheet(isPresented: $editing) {
            EditPostSheet(model: model, post: post) {
                model.perform {
                    if let fresh = try await model.session?.post(post.id) { post = fresh }
                }
            }
        }
    }

    /// Câu trả lời đứng ngay sau bình luận gốc. Không thấy gốc (bị chặn) thì giữ nguyên chỗ.
    private func threaded(_ comments: [Comment]) -> [Comment] {
        let shown = Set(comments.map(\.id))
        let replies = Dictionary(grouping: comments.filter { $0.parent_id.map(shown.contains) == true }) { $0.parent_id! }
        return comments.filter { $0.parent_id.map(shown.contains) != true }
            .flatMap { [$0] + (replies[$0.id] ?? []) }
    }

    private func toggleLike() {
        model.perform {
            try await model.session?.like(!post.liked, postId: post.id)
            try await refreshPost()
        }
    }

    private func react(_ emoji: String) {
        model.perform {
            try await model.session?.react(emoji, postId: post.id)
            try await refreshPost()
        }
    }

    private func refreshPost() async throws {
        if let fresh = try await model.session?.post(post.id) { post = fresh }
    }

    @ViewBuilder private var originalCard: some View {
        if let original = post.original {
            VStack(alignment: .leading, spacing: 6) {
                Button {
                    model.perform { viewingOriginal = try await model.session?.post(original.id) }
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(original.author_name).bold()
                        if !original.text.isEmpty { Text(original.text).lineLimit(4) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Mở bài gốc")
                if original.image_count > 0 {
                    PostPhotos(model: model, postId: original.id, count: original.image_count)
                }
            }
            .padding(10)
            .background(Theme.field, in: RoundedRectangle(cornerRadius: 8))
        } else {
            Text("Bài gốc không còn hoặc bạn không được xem")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func loadComments() {
        model.perform {
            comments = try await model.session?.comments(post.id)
            post.comments = comments?.count ?? post.comments
        }
    }

    private func send() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        model.perform {
            try await model.session?.comment(text, postId: post.id, replyTo: replyingTo?.id)
            draft = ""
            replyingTo = nil
            loadComments()
        }
    }

    private func remove(_ comment: Comment) {
        model.perform {
            try await model.session?.deleteComment(comment.id, postId: post.id)
            loadComments()
        }
    }
}

/// Một khoảnh khắc, hoặc bài mở từ thông báo.
struct PostSheet: View {
    let model: AppModel
    let post: Post
    let changed: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 10) {
            ScrollView {
                PostCard(model: model, post: post) {
                    changed()
                    dismiss()
                }
            }
            Button("Đóng") { dismiss() }.keyboardShortcut(.cancelAction)
        }
        .padding(12)
        .frame(width: 440, height: 520)
        .background(Theme.canvas)
        // Bấm tên người đăng thì đóng để xem Nhật ký của họ.
        .onChange(of: model.diaryAuthor?.id) { dismiss() }
    }
}
