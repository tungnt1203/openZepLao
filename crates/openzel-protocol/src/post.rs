//! Nhật ký và khoảnh khắc 24 giờ. Không mã hoá đầu cuối.

use serde::{Deserialize, Serialize};
use uuid::Uuid;

#[derive(Serialize, Deserialize)]
pub struct NewPost {
    pub text: String,
    /// Ảnh JPEG, base64.
    #[serde(default)]
    pub images: Vec<String>,
    /// Khoảnh khắc: tự ẩn sau 24 giờ.
    #[serde(default)]
    pub moment: bool,
    /// Chỉ mình người đăng xem được.
    #[serde(default)]
    pub private: bool,
    /// Bạn bè được gắn thẻ.
    #[serde(default)]
    pub tags: Vec<Uuid>,
    /// Chia sẻ lại bài này.
    #[serde(default)]
    pub share: Option<Uuid>,
}

#[derive(Serialize, Deserialize)]
pub struct EditPost {
    pub text: String,
    pub private: bool,
}

#[derive(Serialize, Deserialize)]
pub struct PostCreated {
    pub id: Uuid,
}

#[derive(Serialize, Deserialize)]
pub struct Post {
    pub id: Uuid,
    pub seq: i64,
    pub author_id: Uuid,
    pub author_name: String,
    pub text: String,
    pub image_count: i64,
    pub created_at: String,
    pub likes: i64,
    pub liked: bool,
    pub comments: i64,
    pub private: bool,
    pub edited: bool,
    /// Khoảnh khắc 24 giờ.
    pub moment: bool,
    pub tags: Vec<crate::User>,
    /// Cảm xúc người gọi đã thả.
    pub reaction: Option<String>,
    /// Các cảm xúc có trên bài, nhiều trước.
    pub reactions: Vec<String>,
    /// Bài này chia sẻ lại bài khác.
    pub shared: bool,
    /// `None` khi bài gốc đã xoá hoặc người gọi không được xem.
    pub original: Option<Original>,
}

#[derive(Serialize, Deserialize, Clone)]
pub struct Original {
    pub id: Uuid,
    pub author_id: Uuid,
    pub author_name: String,
    pub text: String,
    pub image_count: i64,
}

#[derive(Serialize, Deserialize)]
pub struct NewComment {
    pub text: String,
    /// Trả lời bình luận này.
    #[serde(default)]
    pub parent_id: Option<Uuid>,
}

#[derive(Serialize, Deserialize)]
pub struct Comment {
    pub id: Uuid,
    pub author_id: Uuid,
    pub author_name: String,
    pub text: String,
    pub created_at: String,
    /// Bình luận gốc, nếu đây là câu trả lời.
    pub parent_id: Option<Uuid>,
}

/// Lượt thích, bình luận vào bài của mình, hoặc câu trả lời bình luận của mình.
#[derive(Serialize, Deserialize)]
pub struct Activity {
    pub post_id: Uuid,
    pub user_id: Uuid,
    pub user_name: String,
    /// Nội dung bình luận; `None` là lượt thích.
    pub comment: Option<String>,
    pub post_text: String,
    /// Trả lời bình luận của mình.
    pub reply: bool,
    /// Mình được gắn thẻ trong bài này.
    pub tag: bool,
    /// Cảm xúc đã thả, khi mục này là cảm xúc.
    pub emoji: Option<String>,
    pub created_at: String,
    pub unread: bool,
}

#[derive(Serialize, Deserialize)]
pub struct ActivitySeen {
    /// `created_at` của mục mới nhất đã xem.
    pub until: String,
}
