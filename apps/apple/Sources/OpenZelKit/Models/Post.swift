import Foundation

public struct Post: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public let seq: Int
    public let author_id: String
    public let author_name: String
    public let text: String
    public let image_count: Int
    public let created_at: String
    public var likes: Int
    public var liked: Bool
    public var comments: Int
    public let `private`: Bool
    public let edited: Bool
    public let moment: Bool
    public let tags: [User]
    /// Cảm xúc mình đã thả.
    public var reaction: String?
    public let reactions: [String]
    public let shared: Bool
    /// `nil` khi bài gốc đã xoá hoặc mình không được xem.
    public let original: Original?
    public static let emojis = ["❤️", "👍", "😂", "😮", "😢", "😡"]

    public struct Original: Codable, Hashable, Sendable {
        public let id: String
        public let author_id: String
        public let author_name: String
        public let text: String
        public let image_count: Int
    }
    public var date: Date? { serverDate(created_at) }
}

public struct Comment: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public let author_id: String
    public let author_name: String
    public let text: String
    public let created_at: String
    /// Bình luận gốc, nếu đây là câu trả lời.
    public let parent_id: String?
    public var date: Date? { serverDate(created_at) }
}

/// Lượt thích, bình luận vào bài của mình, hoặc câu trả lời bình luận của mình.
public struct Activity: Codable, Hashable, Sendable {
    public let post_id: String
    public let user_id: String
    public let user_name: String
    /// `nil` là lượt thích.
    public let comment: String?
    public let post_text: String
    public let reply: Bool
    public let tag: Bool
    public let emoji: String?
    public let created_at: String
    public var unread: Bool
}

public enum ReportReason: String, CaseIterable, Sendable {
    case spam, harassment, inappropriate, other
}

public struct Suggestion: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public let display_name: String
    public let mutual: Int
}
