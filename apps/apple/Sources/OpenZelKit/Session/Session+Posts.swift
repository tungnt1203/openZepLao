import Foundation

/// Nhật ký và khoảnh khắc. KHÔNG mã hoá đầu cuối: server đọc được.
/// Không lưu trên máy, mỗi lần mở thì tải lại.
extension Session {
    public func posts(moment: Bool = false, author: String? = nil, before: Int? = nil) async throws -> [Post] {
        try await api.get(
            "/v1/posts?moment=\(moment)" + (author.map { "&author=\($0)" } ?? "")
                + (before.map { "&before=\($0)" } ?? ""))
    }

    public func post(_ postId: String) async throws -> Post {
        try await api.get("/v1/posts/\(postId)")
    }

    public func activity() async throws -> [Activity] {
        try await api.get("/v1/posts/activity")
    }

    public func markActivitySeen(until: String) async throws {
        _ = try await api.request("PUT", "/v1/posts/activity", body: ["until": until])
    }

    /// Ảnh được thu nhỏ và bỏ thông tin kèm theo trước khi gửi.
    public func createPost(_ text: String, images: [Data], moment: Bool = false, onlyMe: Bool = false,
        tags: [String] = [], sharing: String? = nil
    ) async throws {
        struct New: Encodable {
            let text: String; let images: [Data]; let moment: Bool; let `private`: Bool
            let tags: [String]; let share: String?
        }
        let photos = try images.map(Files.photo)
        _ = try await api.request("POST", "/v1/posts", body: New(text: text, images: photos, moment: moment, private: onlyMe, tags: tags, share: sharing))
    }

    public func editPost(_ postId: String, text: String, onlyMe: Bool) async throws {
        struct Edit: Encodable { let text: String; let `private`: Bool }
        _ = try await api.request("PUT", "/v1/posts/\(postId)", body: Edit(text: text, private: onlyMe))
    }

    public func postImage(_ postId: String, _ index: Int) async throws -> Data {
        try await api.raw("GET", "/v1/posts/\(postId)/images/\(index)")
    }

    public func deletePost(_ postId: String) async throws {
        _ = try await api.request("DELETE", "/v1/posts/\(postId)")
    }

    public func like(_ on: Bool, postId: String) async throws {
        _ = try await api.request(on ? "PUT" : "DELETE", "/v1/posts/\(postId)/like")
    }

    /// Thả hoặc đổi cảm xúc; một trong `Post.emojis`.
    public func react(_ emoji: String, postId: String) async throws {
        let query = emoji.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
        _ = try await api.request("PUT", "/v1/posts/\(postId)/like?emoji=\(query)")
    }

    public func suggestions() async throws -> [Suggestion] { try await api.get("/v1/suggestions") }

    public func comments(_ postId: String) async throws -> [Comment] {
        try await api.get("/v1/posts/\(postId)/comments")
    }

    public func comment(_ text: String, postId: String, replyTo: String? = nil) async throws {
        struct New: Encodable { let text: String; let parent_id: String? }
        _ = try await api.request("POST", "/v1/posts/\(postId)/comments", body: New(text: text, parent_id: replyTo))
    }

    public func deleteComment(_ commentId: String, postId: String) async throws {
        _ = try await api.request("DELETE", "/v1/posts/\(postId)/comments/\(commentId)")
    }
}
