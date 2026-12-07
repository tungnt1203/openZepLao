//! Chuyển lịch sử sang máy mới. Khoá và mã băm là base64 của 32 byte.

use serde::{Deserialize, Serialize};
use uuid::Uuid;

#[derive(Serialize, Deserialize)]
pub struct TransferRequest {
    /// Mã băm khoá công khai của máy mới.
    pub commitment: String,
}

#[derive(Serialize, Deserialize)]
pub struct TransferCreated {
    pub id: Uuid,
}

#[derive(Serialize, Deserialize)]
pub struct TransferKey {
    pub key: String,
}

#[derive(Serialize, Deserialize)]
pub struct Transfer {
    pub id: Uuid,
    pub new_device: Uuid,
    pub new_device_name: String,
    /// Máy đã nhận yêu cầu.
    pub old_device: Option<Uuid>,
    pub commitment: String,
    pub old_key: Option<String>,
    pub new_key: Option<String>,
    /// Tổng số phần của gói, có khi máy cũ bắt đầu tải lên.
    pub total: Option<i32>,
    pub uploaded: i64,
}
