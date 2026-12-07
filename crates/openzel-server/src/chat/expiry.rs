//! Tin tự xoá: đặt thời hạn cho hội thoại và xoá bản mã đã quá hạn.
//! Chỉ tin gửi sau khi bật mới có hạn. Commit và welcome không bao giờ hết hạn.

use axum::{
    extract::{Path, State},
    http::StatusCode,
    Json,
};
use openzel_protocol::Timer;
use sqlx::PgPool;
use uuid::Uuid;

use super::NOT_FOUND;
use crate::{invalid, ApiError, App, Session};

/// 1 ngày, 7 ngày, 90 ngày.
const CHOICES: [i32; 3] = [86_400, 604_800, 7_776_000];

/// Chat 1-1: bên đã chấp nhận cuộc chat. Nhóm: trưởng hoặc phó nhóm.
pub(crate) async fn set_timer(
    State(app): State<App>,
    session: Session,
    Path(id): Path<Uuid>,
    Json(req): Json<Timer>,
) -> Result<StatusCode, ApiError> {
    if req.seconds.is_some_and(|s| !CHOICES.contains(&s)) {
        return Err(invalid("invalid_timer"));
    }
    let found: Option<bool> = sqlx::query_scalar(
        "SELECT CASE
             WHEN c.user_low = $2 THEN c.low_accepted
             WHEN c.user_high = $2 THEN c.high_accepted
             ELSE m.admin OR m.deputy
         END
         FROM conversations c
         LEFT JOIN group_members m ON m.conversation_id = c.id AND m.user_id = $2
         WHERE c.id = $1 AND (c.user_low = $2 OR c.user_high = $2 OR m.user_id IS NOT NULL)",
    )
    .bind(id)
    .bind(session.user_id)
    .fetch_optional(&app.db)
    .await?;
    if !found.ok_or(NOT_FOUND)? {
        return Err(ApiError(StatusCode::FORBIDDEN, "not_allowed"));
    }
    let users: Vec<Uuid> = sqlx::query_scalar(
        "SELECT unnest(ARRAY[user_low, user_high]) FROM conversations WHERE id = $1 AND user_low IS NOT NULL
         UNION SELECT user_id FROM group_members WHERE conversation_id = $1",
    )
    .bind(id)
    .fetch_all(&app.db)
    .await?;
    sqlx::query("UPDATE conversations SET ttl = $2, ttl_by = $3 WHERE id = $1 AND ttl IS DISTINCT FROM $2")
        .bind(id)
        .bind(req.seconds)
        .bind(session.user_id)
        .execute(&app.db)
        .await?;
    for user in users {
        app.hub.push(user, r#"{"type":"changed"}"#, &[]);
    }
    Ok(StatusCode::NO_CONTENT)
}

/// Xoá tin và file quá hạn. File trên đĩa được `files::purge` dọn sau đó.
pub async fn purge(db: &PgPool) -> Result<(), sqlx::Error> {
    sqlx::query("DELETE FROM messages WHERE ttl IS NOT NULL AND created_at + make_interval(secs => ttl) <= now()")
        .execute(db)
        .await?;
    sqlx::query("DELETE FROM files WHERE expires_at <= now()").execute(db).await?;
    Ok(())
}
