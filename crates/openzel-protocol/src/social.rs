//! Bạn bè.

use serde::{Deserialize, Serialize};
use crate::{User};

#[derive(Serialize, Deserialize)]
pub struct FriendList {
    pub friends: Vec<User>,
    /// Lời mời người khác gửi cho mình.
    pub incoming: Vec<User>,
    /// Lời mời mình đã gửi.
    pub outgoing: Vec<User>,
}

#[derive(Serialize, Deserialize, Clone, Copy, Debug, PartialEq)]
#[serde(rename_all = "lowercase")]
pub enum FriendStatus {
    Pending,
    Accepted,
}

#[derive(Serialize, Deserialize)]
pub struct FriendResponse {
    pub status: FriendStatus,
}

/// Chỉ một trong: `user_id`, hoặc `post_id` (kèm `comment_id` nếu báo cáo bình luận).
#[derive(Serialize, Deserialize)]
pub struct NewReport {
    pub user_id: Option<uuid::Uuid>,
    pub post_id: Option<uuid::Uuid>,
    pub comment_id: Option<uuid::Uuid>,
    /// `spam`, `harassment`, `inappropriate` hoặc `other`.
    pub reason: String,
    #[serde(default)]
    pub note: String,
}

#[derive(Serialize, Deserialize)]
pub struct Suggestion {
    pub id: uuid::Uuid,
    pub display_name: String,
    /// Số bạn chung.
    pub mutual: i64,
}
