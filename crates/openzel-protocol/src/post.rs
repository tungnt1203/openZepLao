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
    pub created_at: String,
    pub unread: bool,
}

#[derive(Serialize, Deserialize)]
pub struct ActivitySeen {
    /// `created_at` của mục mới nhất đã xem.
    pub until: String,
}
