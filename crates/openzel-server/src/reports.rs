//! Báo cáo người dùng, bài đăng, bình luận. Tin nhắn mã hoá đầu cuối nên server không đọc được:
//! chỉ báo cáo được người gửi.

use axum::{extract::State, http::StatusCode, Json};
use openzel_protocol::NewReport;
use uuid::Uuid;

use crate::{invalid, posts, ApiError, App, Session, TOO_MANY};

const NOT_FOUND: ApiError = ApiError(StatusCode::NOT_FOUND, "not_found");

pub(crate) async fn create(
    State(app): State<App>,
    session: Session,
    Json(req): Json<NewReport>,
) -> Result<StatusCode, ApiError> {
    let note = req.note.trim();
    if !["spam", "harassment", "inappropriate", "other"].contains(&req.reason.as_str())
        || note.chars().count() > 500
        || note.chars().any(|c| c.is_control() && c != '\n')
    {
        return Err(invalid("invalid_report"));
    }
    if !app.reports.take(&session.user_id.to_string()) {
        return Err(TOO_MANY);
    }
    // Người bị báo cáo và nội dung được lấy từ database, không tin client.
    let (user, content): (Uuid, Option<String>) = match (req.user_id, req.post_id, req.comment_id) {
        (Some(user), None, None) => {
            let found: Option<Uuid> =
                sqlx::query_scalar("SELECT id FROM users WHERE id = $1 AND deleted_at IS NULL")
                    .bind(user)
                    .fetch_optional(&app.db)
                    .await?;
            (found.ok_or(NOT_FOUND)?, None)
        }
        (None, Some(post), comment) => {
            let author = posts::author_of(&app.db, session.user_id, post).await?;
            match comment {
                None => {
                    let text = sqlx::query_scalar("SELECT body FROM posts WHERE id = $1")
                        .bind(post)
                        .fetch_one(&app.db)
                        .await?;
                    (author, Some(text))
                }
                Some(comment) => {
                    let found: Option<(Uuid, String)> = sqlx::query_as(
                        "SELECT author_id, body FROM post_comments WHERE id = $1 AND post_id = $2",
                    )
                    .bind(comment)
                    .bind(post)
                    .fetch_optional(&app.db)
                    .await?;
                    let (author, text) = found.ok_or(NOT_FOUND)?;
                    (author, Some(text))
                }
            }
        }
        _ => return Err(invalid("invalid_report")),
    };
    if user == session.user_id {
        return Err(invalid("cannot_target_self"));
    }
    sqlx::query(
        "INSERT INTO reports (id, reporter_id, user_id, post_id, comment_id, content, reason, note)
         VALUES ($1, $2, $3, $4, $5, $6, $7, $8)",
    )
    .bind(Uuid::new_v4())
    .bind(session.user_id)
    .bind(user)
    .bind(req.post_id)
    .bind(req.comment_id)
    .bind(content)
    .bind(req.reason)
    .bind(note)
    .execute(&app.db)
    .await?;
    Ok(StatusCode::CREATED)
}
