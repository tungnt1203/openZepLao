//! Kết bạn và chặn.

use axum::{
    extract::{Query, Path, State},
    http::StatusCode,
    Json,
};
use openzel_protocol::{FriendList, FriendResponse, FriendStatus, Suggestion, User};
use sqlx::{PgConnection, Postgres, Transaction};
use serde::Deserialize;
use uuid::Uuid;

use crate::{invalid, phone, ApiError, App, Session, TOO_MANY};

/// Mở transaction và khoá cặp người dùng, để mời và chặn cùng lúc không chen nhau.
/// Trả về cặp đã xếp theo thứ tự (low, high).
pub(crate) async fn lock_pair(
    app: &App,
    me: Uuid,
    other: Uuid,
) -> Result<(Transaction<'static, Postgres>, Uuid, Uuid), ApiError> {
    if me == other {
        return Err(invalid("cannot_target_self"));
    }
    let (low, high) = if me < other { (me, other) } else { (other, me) };
    let mut tx = app.db.begin().await?;
    sqlx::query("SELECT pg_advisory_xact_lock(hashtextextended($1, 0))")
        .bind(format!("{low}:{high}"))
        .execute(&mut *tx)
        .await?;
    let exists: bool = sqlx::query_scalar("SELECT EXISTS (SELECT 1 FROM users WHERE id = $1 AND deleted_at IS NULL)")
        .bind(other)
        .fetch_one(&mut *tx)
        .await?;
    if !exists {
        return Err(ApiError(StatusCode::NOT_FOUND, "not_found"));
    }
    Ok((tx, low, high))
}

pub(crate) async fn blocked_either_way(db: &mut PgConnection, a: Uuid, b: Uuid) -> Result<bool, sqlx::Error> {
    sqlx::query_scalar(
        "SELECT EXISTS (SELECT 1 FROM blocks
         WHERE (blocker_id = $1 AND blocked_id = $2) OR (blocker_id = $2 AND blocked_id = $1))",
    )
    .bind(a)
    .bind(b)
    .fetch_one(db)
    .await
}

/// Báo các máy đang mở tải lại bạn bè, thiết bị, hoạt động.
pub(crate) fn changed(app: &App, users: &[Uuid]) {
    for user in users {
        app.hub.push(*user, r#"{"type":"social"}"#, &[]);
    }
}

/// `true` nếu đã có quan hệ để xoá.
async fn delete_friendship(db: &mut PgConnection, low: Uuid, high: Uuid) -> Result<bool, sqlx::Error> {
    let status: Option<String> = sqlx::query_scalar(
        "DELETE FROM friendships WHERE user_low = $1 AND user_high = $2 RETURNING status",
    )
    .bind(low)
    .bind(high)
    .fetch_optional(&mut *db)
    .await?;
    // Chỉ huỷ kết bạn thật mới đưa cuộc chat về "chờ", từ chối lời mời thì không.
    if status.as_deref() == Some("accepted") {
        set_accepted(db, low, high, false).await?;
    }
    Ok(status.is_some())
}

async fn set_accepted(db: &mut PgConnection, low: Uuid, high: Uuid, accepted: bool) -> Result<(), sqlx::Error> {
    sqlx::query(
        "UPDATE conversations SET low_accepted = $3, high_accepted = $3,
             low_unaccepted_count = 0, high_unaccepted_count = 0
         WHERE user_low = $1 AND user_high = $2",
    )
    .bind(low)
    .bind(high)
    .bind(accepted)
    .execute(db)
    .await?;
    Ok(())
}

/// Mời kết bạn, hoặc chấp nhận nếu người kia đã mời mình.
pub(crate) async fn add_friend(
    State(app): State<App>,
    session: Session,
    Path(other): Path<Uuid>,
) -> Result<Json<FriendResponse>, ApiError> {
    let me = session.user_id;
    let (mut tx, low, high) = lock_pair(&app, me, other).await?;
    if blocked_either_way(&mut tx, me, other).await? {
        return Err(ApiError(StatusCode::FORBIDDEN, "not_allowed"));
    }
    // Chỉ lời mời mới bị tính; mời lại hoặc chấp nhận thì không.
    let known: bool = sqlx::query_scalar(
        "SELECT EXISTS (SELECT 1 FROM friendships WHERE user_low = $1 AND user_high = $2)",
    )
    .bind(low)
    .bind(high)
    .fetch_one(&mut *tx)
    .await?;
    if !known && !app.invites.take(&me.to_string()) {
        return Err(TOO_MANY);
    }
    let status: String = sqlx::query_scalar(
        "INSERT INTO friendships AS f (user_low, user_high, requested_by, status)
         VALUES ($1, $2, $3, 'pending')
         ON CONFLICT (user_low, user_high) DO UPDATE SET status =
             CASE WHEN f.requested_by = $3 THEN f.status ELSE 'accepted' END
         RETURNING status",
    )
    .bind(low)
    .bind(high)
    .bind(me)
    .fetch_one(&mut *tx)
    .await?;
    if status == "accepted" {
        set_accepted(&mut tx, low, high, true).await?;
    }
    tx.commit().await?;
    changed(&app, &[me, other]);
    let status = if status == "accepted" { FriendStatus::Accepted } else { FriendStatus::Pending };
    Ok(Json(FriendResponse { status }))
}

/// Từ chối, rút lời mời hoặc huỷ kết bạn.
pub(crate) async fn remove_friend(
    State(app): State<App>,
    session: Session,
    Path(other): Path<Uuid>,
) -> Result<StatusCode, ApiError> {
    let (mut tx, low, high) = lock_pair(&app, session.user_id, other).await?;
    delete_friendship(&mut tx, low, high).await?;
    tx.commit().await?;
    changed(&app, &[session.user_id, other]);
    Ok(StatusCode::NO_CONTENT)
}

pub(crate) async fn list_friends(
    State(app): State<App>,
    session: Session,
) -> Result<Json<FriendList>, ApiError> {
    let rows: Vec<(Uuid, String, String, Uuid)> = sqlx::query_as(
        "SELECT u.id, u.display_name, f.status, f.requested_by
         FROM friendships f
         JOIN users u ON u.id = CASE WHEN f.user_low = $1 THEN f.user_high ELSE f.user_low END
         WHERE f.user_low = $1 OR f.user_high = $1
         ORDER BY u.display_name, u.id",
    )
    .bind(session.user_id)
    .fetch_all(&app.db)
    .await?;
    let mut list = FriendList { friends: vec![], incoming: vec![], outgoing: vec![] };
    for (id, display_name, status, requested_by) in rows {
        let user = User { id, display_name };
        match (status.as_str(), requested_by == session.user_id) {
            ("accepted", _) => list.friends.push(user),
            (_, true) => list.outgoing.push(user),
            (_, false) => list.incoming.push(user),
        }
    }
    Ok(Json(list))
}

pub(crate) async fn block(
    State(app): State<App>,
    session: Session,
    Path(other): Path<Uuid>,
) -> Result<StatusCode, ApiError> {
    let (mut tx, low, high) = lock_pair(&app, session.user_id, other).await?;
    sqlx::query("INSERT INTO blocks (blocker_id, blocked_id) VALUES ($1, $2) ON CONFLICT DO NOTHING")
        .bind(session.user_id)
        .bind(other)
        .execute(&mut *tx)
        .await?;
    let had = delete_friendship(&mut tx, low, high).await?;
    tx.commit().await?;
    // Người bị chặn chỉ được báo khi danh sách của họ thật sự đổi.
    let users = [session.user_id, other];
    changed(&app, if had { &users } else { &users[..1] });
    Ok(StatusCode::NO_CONTENT)
}

pub(crate) async fn unblock(
    State(app): State<App>,
    session: Session,
    Path(other): Path<Uuid>,
) -> Result<StatusCode, ApiError> {
    sqlx::query("DELETE FROM blocks WHERE blocker_id = $1 AND blocked_id = $2")
        .bind(session.user_id)
        .bind(other)
        .execute(&app.db)
        .await?;
    Ok(StatusCode::NO_CONTENT)
}

pub(crate) async fn list_blocks(
    State(app): State<App>,
    session: Session,
) -> Result<Json<Vec<User>>, ApiError> {
    let rows: Vec<(Uuid, String)> = sqlx::query_as(
        "SELECT u.id, u.display_name FROM blocks b JOIN users u ON u.id = b.blocked_id
         WHERE b.blocker_id = $1 ORDER BY b.created_at",
    )
    .bind(session.user_id)
    .fetch_all(&app.db)
    .await?;
    Ok(Json(rows.into_iter().map(|(id, display_name)| User { id, display_name }).collect()))
}

#[derive(Deserialize)]
pub(crate) struct FindUser {
    phone: String,
}

/// Tìm người theo đúng số điện thoại.
pub(crate) async fn find_user(
    State(app): State<App>,
    session: Session,
    Query(query): Query<FindUser>,
) -> Result<Json<User>, ApiError> {
    if !app.searches.take(&session.user_id.to_string()) {
        return Err(TOO_MANY);
    }
    let phone = phone::normalize(&query.phone).ok_or(invalid("invalid_phone"))?;
    let found: Option<(Uuid, String)> =
        sqlx::query_as("SELECT id, display_name FROM users WHERE phone = $1")
            .bind(phone)
            .fetch_optional(&app.db)
            .await?;
    let (id, display_name) = found.ok_or(ApiError(StatusCode::NOT_FOUND, "not_found"))?;
    Ok(Json(User { id, display_name }))
}

/// Bạn của bạn mà mình chưa có quan hệ gì, nhiều bạn chung trước.
pub(crate) async fn suggestions(
    State(app): State<App>,
    session: Session,
) -> Result<Json<Vec<Suggestion>>, ApiError> {
    let rows: Vec<(Uuid, String, i64)> = sqlx::query_as(
        "WITH mine AS (
             SELECT CASE WHEN user_low = $1 THEN user_high ELSE user_low END AS id
             FROM friendships WHERE status = 'accepted' AND (user_low = $1 OR user_high = $1)
         )
         SELECT u.id, u.display_name, count(*)
         FROM mine
         JOIN friendships f ON f.status = 'accepted' AND (f.user_low = mine.id OR f.user_high = mine.id)
         JOIN users u ON u.id = CASE WHEN f.user_low = mine.id THEN f.user_high ELSE f.user_low END
         WHERE u.id <> $1 AND u.deleted_at IS NULL
           AND NOT EXISTS (SELECT 1 FROM friendships x
               WHERE x.user_low = LEAST($1::uuid, u.id) AND x.user_high = GREATEST($1::uuid, u.id))
           AND NOT EXISTS (SELECT 1 FROM blocks b WHERE (b.blocker_id = $1 AND b.blocked_id = u.id)
               OR (b.blocker_id = u.id AND b.blocked_id = $1))
         GROUP BY u.id, u.display_name
         ORDER BY count(*) DESC, u.display_name, u.id
         LIMIT 10",
    )
    .bind(session.user_id)
    .fetch_all(&app.db)
    .await?;
    Ok(Json(rows.into_iter().map(|(id, display_name, mutual)| Suggestion { id, display_name, mutual }).collect()))
}
