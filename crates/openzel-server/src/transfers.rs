//! Chuyển lịch sử giữa các thiết bị của một người. Server chỉ chuyển khoá tạm và giữ bản mã
//! một thời gian ngắn; chống tráo khoá là việc của hai máy (mã 6 số).

use axum::{
    body::Bytes,
    extract::{Path, Query, State},
    http::{header::CONTENT_TYPE, StatusCode},
    response::IntoResponse,
    Json,
};
use base64::{prelude::BASE64_STANDARD, Engine};
use openzel_protocol::{Transfer, TransferCreated, TransferKey, TransferRequest};
use serde::Deserialize;
use sqlx::PgPool;
use uuid::Uuid;

use crate::{
    devices::{decode, NO_DEVICE},
    invalid, ApiError, App, Session, TOO_MANY,
};

const MAX_PARTS: i32 = 20;

const NOT_FOUND: ApiError = ApiError(StatusCode::NOT_FOUND, "not_found");
const CONFLICT: ApiError = ApiError(StatusCode::CONFLICT, "transfer_state");

/// Xoá yêu cầu và gói đã quá hạn.
pub async fn purge(db: &PgPool) -> Result<(), sqlx::Error> {
    sqlx::query("DELETE FROM transfers WHERE expires_at <= now()").execute(db).await?;
    Ok(())
}

fn key(data: &str) -> Result<Vec<u8>, ApiError> {
    decode(data, 32).filter(|k| k.len() == 32).ok_or(invalid("invalid_key"))
}

/// Báo cho các máy khác của mình xem lại yêu cầu.
fn notify(app: &App, session: &Session) {
    app.hub.push(session.user_id, r#"{"type":"transfer"}"#, &session.token_hash);
}

/// Máy mới xin lịch sử. Yêu cầu cũ (nếu có) bị bỏ.
pub(crate) async fn create(
    State(app): State<App>,
    session: Session,
    Json(req): Json<TransferRequest>,
) -> Result<(StatusCode, Json<TransferCreated>), ApiError> {
    let device = session.device_id.ok_or(NO_DEVICE)?;
    let commitment = key(&req.commitment)?;
    if !app.transfers.take(&session.user_id.to_string()) {
        return Err(TOO_MANY);
    }
    purge(&app.db).await?;
    let id = Uuid::new_v4();
    let mut tx = app.db.begin().await?;
    sqlx::query("SELECT 1 FROM users WHERE id = $1 FOR NO KEY UPDATE")
        .bind(session.user_id)
        .execute(&mut *tx)
        .await?;
    sqlx::query("DELETE FROM transfers WHERE user_id = $1")
        .bind(session.user_id)
        .execute(&mut *tx)
        .await?;
    sqlx::query(
        "INSERT INTO transfers (id, user_id, new_device, commitment, expires_at)
         VALUES ($1, $2, $3, $4, now() + interval '10 minutes')",
    )
    .bind(id)
    .bind(session.user_id)
    .bind(device)
    .bind(commitment)
    .execute(&mut *tx)
    .await?;
    tx.commit().await?;
    notify(&app, &session);
    Ok((StatusCode::CREATED, Json(TransferCreated { id })))
}

#[derive(sqlx::FromRow)]
struct Row {
    id: Uuid,
    new_device: Uuid,
    name: String,
    old_device: Option<Uuid>,
    commitment: Vec<u8>,
    old_key: Option<Vec<u8>>,
    new_key: Option<Vec<u8>>,
    total: Option<i32>,
    uploaded: i64,
}

/// Yêu cầu đang mở của mình, hoặc `null`.
pub(crate) async fn current(
    State(app): State<App>,
    session: Session,
) -> Result<Json<Option<Transfer>>, ApiError> {
    session.device_id.ok_or(NO_DEVICE)?;
    purge(&app.db).await?;
    let row: Option<Row> = sqlx::query_as(
        "SELECT t.id, t.new_device, d.name, t.old_device, t.commitment, t.old_key, t.new_key, t.total,
                (SELECT count(*) FROM transfer_parts p WHERE p.transfer_id = t.id) AS uploaded
         FROM transfers t JOIN devices d ON d.id = t.new_device AND d.revoked_at IS NULL
         WHERE t.user_id = $1",
    )
    .bind(session.user_id)
    .fetch_optional(&app.db)
    .await?;
    let encode = |data: Vec<u8>| BASE64_STANDARD.encode(data);
    Ok(Json(row.map(|r| Transfer {
        id: r.id,
        new_device: r.new_device,
        new_device_name: r.name,
        old_device: r.old_device,
        commitment: encode(r.commitment),
        old_key: r.old_key.map(encode),
        new_key: r.new_key.map(encode),
        total: r.total,
        uploaded: r.uploaded,
    })))
}

/// Một máy khác nhận yêu cầu và gửi khoá tạm. Máy đầu tiên được.
pub(crate) async fn old_key(
    State(app): State<App>,
    session: Session,
    Path(id): Path<Uuid>,
    Json(req): Json<TransferKey>,
) -> Result<StatusCode, ApiError> {
    let device = session.device_id.ok_or(NO_DEVICE)?;
    let done = sqlx::query(
        "UPDATE transfers SET old_device = $3, old_key = $4
         WHERE id = $1 AND user_id = $2 AND new_device <> $3 AND old_key IS NULL AND expires_at > now()",
    )
    .bind(id)
    .bind(session.user_id)
    .bind(device)
    .bind(key(&req.key)?)
    .execute(&app.db)
    .await?;
    if done.rows_affected() == 0 {
        return Err(CONFLICT);
    }
    notify(&app, &session);
    Ok(StatusCode::NO_CONTENT)
}

/// Máy mới mở khoá của mình, chỉ sau khi đã thấy khoá máy cũ.
pub(crate) async fn new_key(
    State(app): State<App>,
    session: Session,
    Path(id): Path<Uuid>,
    Json(req): Json<TransferKey>,
) -> Result<StatusCode, ApiError> {
    let device = session.device_id.ok_or(NO_DEVICE)?;
    let done = sqlx::query(
        "UPDATE transfers SET new_key = $4
         WHERE id = $1 AND user_id = $2 AND new_device = $3
           AND old_key IS NOT NULL AND new_key IS NULL AND expires_at > now()",
    )
    .bind(id)
    .bind(session.user_id)
    .bind(device)
    .bind(key(&req.key)?)
    .execute(&app.db)
    .await?;
    if done.rows_affected() == 0 {
        return Err(CONFLICT);
    }
    notify(&app, &session);
    Ok(StatusCode::NO_CONTENT)
}

#[derive(Deserialize)]
pub(crate) struct Total {
    total: i32,
}

/// Máy cũ tải một phần của gói đã mã hoá.
pub(crate) async fn upload(
    State(app): State<App>,
    session: Session,
    Path((id, part)): Path<(Uuid, i32)>,
    Query(Total { total }): Query<Total>,
    body: Bytes,
) -> Result<StatusCode, ApiError> {
    let device = session.device_id.ok_or(NO_DEVICE)?;
    if body.is_empty() || !(1..=MAX_PARTS).contains(&total) || !(0..total).contains(&part) {
        return Err(invalid("invalid_part"));
    }
    let mut tx = app.db.begin().await?;
    // Hạn một giờ tính từ phần đầu tiên, tải lại không gia hạn thêm.
    let done = sqlx::query(
        "UPDATE transfers SET total = $4,
             expires_at = CASE WHEN total IS NULL THEN now() + interval '1 hour' ELSE expires_at END
         WHERE id = $1 AND user_id = $2 AND old_device = $3 AND new_key IS NOT NULL
           AND (total IS NULL OR total = $4) AND expires_at > now()",
    )
    .bind(id)
    .bind(session.user_id)
    .bind(device)
    .bind(total)
    .execute(&mut *tx)
    .await?;
    if done.rows_affected() == 0 {
        return Err(CONFLICT);
    }
    sqlx::query(
        "INSERT INTO transfer_parts (transfer_id, part, data) VALUES ($1, $2, $3)
         ON CONFLICT (transfer_id, part) DO UPDATE SET data = excluded.data",
    )
    .bind(id)
    .bind(part)
    .bind(body.as_ref())
    .execute(&mut *tx)
    .await?;
    tx.commit().await?;
    notify(&app, &session);
    Ok(StatusCode::NO_CONTENT)
}

/// Chỉ máy mới tải được gói.
pub(crate) async fn download(
    State(app): State<App>,
    session: Session,
    Path((id, part)): Path<(Uuid, i32)>,
) -> Result<impl IntoResponse, ApiError> {
    let device = session.device_id.ok_or(NO_DEVICE)?;
    let data: Option<Vec<u8>> = sqlx::query_scalar(
        "SELECT p.data FROM transfer_parts p JOIN transfers t ON t.id = p.transfer_id
         WHERE t.id = $1 AND p.part = $2 AND t.user_id = $3 AND t.new_device = $4 AND t.expires_at > now()",
    )
    .bind(id)
    .bind(part)
    .bind(session.user_id)
    .bind(device)
    .fetch_optional(&app.db)
    .await?;
    Ok(([(CONTENT_TYPE, "application/octet-stream")], data.ok_or(NOT_FOUND)?))
}

/// Máy mới nhận xong, hoặc một trong các máy của mình huỷ.
pub(crate) async fn remove(
    State(app): State<App>,
    session: Session,
    Path(id): Path<Uuid>,
) -> Result<StatusCode, ApiError> {
    session.device_id.ok_or(NO_DEVICE)?;
    let done = sqlx::query("DELETE FROM transfers WHERE id = $1 AND user_id = $2")
        .bind(id)
        .bind(session.user_id)
        .execute(&app.db)
        .await?;
    if done.rows_affected() == 0 {
        return Err(NOT_FOUND);
    }
    notify(&app, &session);
    Ok(StatusCode::NO_CONTENT)
}
