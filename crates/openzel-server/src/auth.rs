//! Đăng ký, đăng nhập, phiên và đổi mật khẩu.

use std::net::SocketAddr;

use axum::{
    extract::{ConnectInfo, FromRequestParts, State},
    http::{header::AUTHORIZATION, request::Parts, Extensions, HeaderMap, StatusCode},
    Json,
};
use openzel_protocol::{LoginRequest, LoginResponse, PasswordChange, RegisterRequest, User};
use sha2::{Digest, Sha256};
use uuid::Uuid;

use crate::{
    error::{BAD_LOGIN, INTERNAL, UNAUTHORIZED},
    invalid, phone, ApiError, App, TOO_MANY,
};

mod password;

pub(crate) use password::hash_blocking;
use password::{hash_password, valid_password, verify_password};

/// Địa chỉ người gọi. Sau reverse proxy thì lấy mục cuối của `X-Forwarded-For`, là mục
/// proxy ghi thêm; các mục trước do client tự khai nên không tin.
fn client_ip(app: &App, headers: &HeaderMap, extensions: &Extensions) -> String {
    if app.behind_proxy {
        let forwarded = headers.get_all("x-forwarded-for").iter().next_back();
        if let Some(ip) = forwarded.and_then(|v| v.to_str().ok()).and_then(|v| v.rsplit(',').next()) {
            return ip.trim().to_string();
        }
    }
    extensions
        .get::<ConnectInfo<SocketAddr>>()
        .map_or_else(|| "unknown".into(), |c| c.0.ip().to_string())
}

fn token_hash(token: &str) -> Vec<u8> {
    Sha256::digest(token.as_bytes()).to_vec()
}

/// Phiên đã xác thực. Mỗi lần dùng được gia hạn thêm 30 ngày.
pub(crate) struct Session {
    pub(crate) user_id: Uuid,
    pub(crate) token_hash: Vec<u8>,
    /// `None` cho tới khi phiên đăng ký thiết bị.
    pub(crate) device_id: Option<Uuid>,
}

impl FromRequestParts<App> for Session {
    type Rejection = ApiError;

    async fn from_request_parts(parts: &mut Parts, app: &App) -> Result<Self, ApiError> {
        let token = parts
            .headers
            .get(AUTHORIZATION)
            .and_then(|v| v.to_str().ok())
            .and_then(|v| v.strip_prefix("Bearer "))
            .ok_or(UNAUTHORIZED)?;
        let token_hash = token_hash(token);
        let found: Option<(Uuid, Option<Uuid>)> = sqlx::query_as(
            "UPDATE sessions SET expires_at = now() + interval '30 days'
             WHERE token_hash = $1 AND expires_at > now() RETURNING user_id, device_id",
        )
        .bind(&token_hash)
        .fetch_optional(&app.db)
        .await?;
        let (user_id, device_id) = found.ok_or(UNAUTHORIZED)?;
        Ok(Session { user_id, token_hash, device_id })
    }
}

pub(crate) async fn register(
    State(app): State<App>,
    headers: HeaderMap,
    extensions: Extensions,
    Json(req): Json<RegisterRequest>,
) -> Result<(StatusCode, Json<User>), ApiError> {
    if !app.registrations.take(&client_ip(&app, &headers, &extensions)) {
        return Err(TOO_MANY);
    }
    let phone = phone::normalize(&req.phone).ok_or(invalid("invalid_phone"))?;
    if !valid_password(&req.password) {
        return Err(invalid("invalid_password"));
    }
    let display_name = req.display_name.trim().to_string();
    if !(1..=50).contains(&display_name.chars().count()) || display_name.chars().any(char::is_control) {
        return Err(invalid("invalid_display_name"));
    }
    let hash = hash_password(req.password).await?;
    let id = Uuid::new_v4();
    let inserted = sqlx::query(
        "INSERT INTO users (id, phone, display_name, password_hash) VALUES ($1, $2, $3, $4)
         ON CONFLICT (phone) DO NOTHING",
    )
    .bind(id)
    .bind(phone)
    .bind(&display_name)
    .bind(hash)
    .execute(&app.db)
    .await?;
    if inserted.rows_affected() == 0 {
        return Err(ApiError(StatusCode::CONFLICT, "phone_taken"));
    }
    Ok((StatusCode::CREATED, Json(User { id, display_name })))
}

pub(crate) async fn login(
    State(app): State<App>,
    headers: HeaderMap,
    extensions: Extensions,
    Json(req): Json<LoginRequest>,
) -> Result<Json<LoginResponse>, ApiError> {
    let ip = client_ip(&app, &headers, &extensions);
    if !app.login_failures.take(&ip) {
        return Err(TOO_MANY);
    }
    if !valid_password(&req.password) {
        return Err(BAD_LOGIN);
    }
    // Giới hạn theo cả số điện thoại, kể cả số chưa đăng ký để không lộ số nào có thật.
    let normalized = phone::normalize(&req.phone);
    if normalized.as_deref().is_some_and(|phone| !app.account_failures.take(phone)) {
        return Err(TOO_MANY);
    }
    let found: Option<(Uuid, String, String)> = match &normalized {
        Some(phone) => {
            sqlx::query_as("SELECT id, display_name, password_hash FROM users WHERE phone = $1")
                .bind(phone)
                .fetch_optional(&app.db)
                .await?
        }
        None => None,
    };
    let hash = found.as_ref().map_or_else(|| app.dummy_hash.to_string(), |f| f.2.clone());
    let matches = verify_password(req.password, hash).await?;
    let (id, display_name, _) = found.filter(|_| matches).ok_or(BAD_LOGIN)?;
    app.login_failures.refund(&ip);
    if let Some(phone) = &normalized {
        app.account_failures.refund(phone);
    }

    let mut bytes = [0u8; 32];
    getrandom::fill(&mut bytes).map_err(|_| INTERNAL)?;
    let token: String = bytes.iter().map(|b| format!("{b:02x}")).collect();
    sqlx::query(
        "INSERT INTO sessions (token_hash, user_id, expires_at)
         VALUES ($1, $2, now() + interval '30 days')",
    )
    .bind(token_hash(&token))
    .bind(id)
    .execute(&app.db)
    .await?;
    Ok(Json(LoginResponse { token, user: User { id, display_name } }))
}

pub(crate) async fn logout(State(app): State<App>, session: Session) -> Result<StatusCode, ApiError> {
    sqlx::query("DELETE FROM sessions WHERE token_hash = $1")
        .bind(&session.token_hash)
        .execute(&app.db)
        .await?;
    app.hub.disconnect_session(session.user_id, &session.token_hash);
    Ok(StatusCode::NO_CONTENT)
}

pub(crate) async fn password_matches(db: &sqlx::PgPool, user: Uuid, password: String) -> Result<bool, ApiError> {
    let hash: String = sqlx::query_scalar("SELECT password_hash FROM users WHERE id = $1")
        .bind(user)
        .fetch_one(db)
        .await?;
    Ok(valid_password(&password) && verify_password(password, hash).await?)
}

/// Đổi mật khẩu và đăng xuất mọi phiên khác.
pub(crate) async fn change_password(
    State(app): State<App>,
    session: Session,
    Json(req): Json<PasswordChange>,
) -> Result<StatusCode, ApiError> {
    // Dùng chung kiểu giới hạn với đăng nhập, tính theo tài khoản.
    let key = session.user_id.to_string();
    if !app.login_failures.take(&key) {
        return Err(TOO_MANY);
    }
    if !valid_password(&req.new_password) {
        return Err(invalid("invalid_password"));
    }
    // 403 chứ không 401: phiên vẫn hợp lệ.
    if !password_matches(&app.db, session.user_id, req.old_password).await? {
        return Err(ApiError(StatusCode::FORBIDDEN, "wrong_password"));
    }
    app.login_failures.refund(&key);
    let hash = hash_password(req.new_password).await?;
    let mut tx = app.db.begin().await?;
    sqlx::query("UPDATE users SET password_hash = $2 WHERE id = $1")
        .bind(session.user_id)
        .bind(hash)
        .execute(&mut *tx)
        .await?;
    let dropped: Vec<Vec<u8>> =
        sqlx::query_scalar("DELETE FROM sessions WHERE user_id = $1 AND token_hash <> $2 RETURNING token_hash")
            .bind(session.user_id)
            .bind(&session.token_hash)
            .fetch_all(&mut *tx)
            .await?;
    tx.commit().await?;
    for token in dropped {
        app.hub.disconnect_session(session.user_id, &token);
    }
    Ok(StatusCode::NO_CONTENT)
}
