//! Xoá tài khoản. Không hoàn tác được.

use axum::{extract::State, http::StatusCode, Json};
use openzel_protocol::AccountRemoval;
use uuid::Uuid;

use crate::{auth, files, groups, social, ApiError, App, Session, TOO_MANY};

/// Xoá nội dung và thông tin cá nhân. Dòng `users` và thiết bị còn lại, rỗng (xem migration 0018).
pub(crate) async fn remove(
    State(app): State<App>,
    session: Session,
    Json(req): Json<AccountRemoval>,
) -> Result<StatusCode, ApiError> {
    let me = session.user_id;
    let key = me.to_string();
    if !app.login_failures.take(&key) {
        return Err(TOO_MANY);
    }
    // 403 chứ không 401: phiên vẫn hợp lệ.
    if !auth::password_matches(&app.db, me, req.password).await? {
        return Err(ApiError(StatusCode::FORBIDDEN, "wrong_password"));
    }
    app.login_failures.refund(&key);

    let mut tx = app.db.begin().await?;
    sqlx::query("SELECT 1 FROM users WHERE id = $1 FOR UPDATE").bind(me).execute(&mut *tx).await?;
    let friends: Vec<Uuid> = sqlx::query_scalar(
        "SELECT CASE WHEN user_low = $1 THEN user_high ELSE user_low END
         FROM friendships WHERE user_low = $1 OR user_high = $1
         UNION
         SELECT CASE WHEN user_low = $1 THEN user_high ELSE user_low END
         FROM conversations WHERE user_low = $1 OR user_high = $1",
    )
    .bind(me)
    .fetch_all(&mut *tx)
    .await?;
    // Hội thoại 1-1 và "Cloud của tôi" bị xoá hẳn, kéo theo tin và file.
    sqlx::query("DELETE FROM conversations WHERE user_low = $1 OR user_high = $1 OR cloud_owner = $1")
        .bind(me)
        .execute(&mut *tx)
        .await?;
    let joined: Vec<Uuid> = sqlx::query_scalar(
        "SELECT c.id FROM conversations c JOIN group_members m ON m.conversation_id = c.id
         WHERE m.user_id = $1 ORDER BY c.id FOR UPDATE OF c",
    )
    .bind(me)
    .fetch_all(&mut *tx)
    .await?;
    for group in &joined {
        groups::drop_member(&mut tx, *group, me).await?;
    }
    for statement in [
        "DELETE FROM messages WHERE sender_id = $1 AND kind IN ('application', 'receipt')",
        "DELETE FROM files WHERE uploader_id = $1",
        "DELETE FROM posts WHERE author_id = $1",
        "DELETE FROM post_likes WHERE user_id = $1",
        "DELETE FROM post_tags WHERE user_id = $1",
        "DELETE FROM post_comments WHERE author_id = $1",
        "DELETE FROM friendships WHERE user_low = $1 OR user_high = $1",
        "DELETE FROM blocks WHERE blocker_id = $1 OR blocked_id = $1",
        "DELETE FROM join_requests WHERE user_id = $1",
        "DELETE FROM transfers WHERE user_id = $1",
        "DELETE FROM avatars WHERE user_id = $1",
        "DELETE FROM covers WHERE user_id = $1",
        // Báo cáo về người này được giữ để còn xử lý.
        "DELETE FROM reports WHERE reporter_id = $1",
        "DELETE FROM key_packages WHERE device_id IN (SELECT id FROM devices WHERE user_id = $1)",
        "UPDATE devices SET revoked_at = COALESCE(revoked_at, now()), name = '' WHERE user_id = $1",
        "UPDATE users SET phone = NULL, display_name = 'Tài khoản đã xoá', password_hash = '', bio = '',
             gender = NULL, birthday = NULL, avatar_version = NULL, cover_version = NULL,
             last_seen = NULL, show_online = false, deleted_at = now()
         WHERE id = $1",
    ] {
        sqlx::query(statement).bind(me).execute(&mut *tx).await?;
    }
    let sessions: Vec<Vec<u8>> =
        sqlx::query_scalar("DELETE FROM sessions WHERE user_id = $1 RETURNING token_hash")
            .bind(me)
            .fetch_all(&mut *tx)
            .await?;
    tx.commit().await?;

    for token in sessions {
        app.hub.disconnect_session(me, &token);
    }
    social::changed(&app, &friends);
    for group in joined {
        groups::notify(&app, group, &[]).await?;
    }
    files::purge(&app.db, &app.files).await?;
    Ok(StatusCode::NO_CONTENT)
}
