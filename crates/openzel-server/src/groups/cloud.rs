//! "Cloud của tôi": nhóm chỉ có chủ, để các thiết bị của một người gửi ghi chú và file cho nhau.

use axum::{extract::State, Json};
use openzel_protocol::GroupCreated;
use uuid::Uuid;

use crate::{devices::NO_DEVICE, ApiError, App, Session};

/// Tạo nếu chưa có; gọi lại thì trả cái cũ.
pub(crate) async fn cloud(State(app): State<App>, session: Session) -> Result<Json<GroupCreated>, ApiError> {
    session.device_id.ok_or(NO_DEVICE)?;
    let mut tx = app.db.begin().await?;
    // Khoá dòng user để hai thiết bị không cùng tạo.
    sqlx::query("SELECT 1 FROM users WHERE id = $1 FOR NO KEY UPDATE")
        .bind(session.user_id)
        .execute(&mut *tx)
        .await?;
    let existing: Option<Uuid> = sqlx::query_scalar("SELECT id FROM conversations WHERE cloud_owner = $1")
        .bind(session.user_id)
        .fetch_optional(&mut *tx)
        .await?;
    let id = existing.unwrap_or_else(Uuid::new_v4);
    if existing.is_none() {
        sqlx::query(
            "INSERT INTO conversations (id, name, epoch, group_info, low_accepted, high_accepted, cloud_owner)
             VALUES ($1, 'Cloud của tôi', 0, ''::bytea, false, false, $2)",
        )
        .bind(id)
        .bind(session.user_id)
        .execute(&mut *tx)
        .await?;
        sqlx::query(
            "INSERT INTO group_members (conversation_id, user_id, admin, joined_seq) VALUES ($1, $2, true, 0)",
        )
        .bind(id)
        .bind(session.user_id)
        .execute(&mut *tx)
        .await?;
        tx.commit().await?;
    }
    Ok(Json(GroupCreated { id }))
}
