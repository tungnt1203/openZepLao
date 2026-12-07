//! Cần PostgreSQL: `docker compose up -d --wait`.

mod common;

use axum::Router;
use common::*;
use serde_json::{json, Value};

/// 32 byte, dạng base64.
const KEY: &str = "AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8=";

/// Đăng nhập và đăng ký một thiết bị, trả về token.
async fn device(app: &Router, phone: &str, key: u8) -> String {
    let token = login(app, phone, "mat-khau-tot").await.1["token"].as_str().unwrap().to_string();
    // "AQ==", "Ag==", ... : mỗi máy một khoá khác nhau.
    let key = ["AQ==", "Ag==", "Aw=="][key as usize];
    let body = json!({"signature_public_key": key, "name": "Mac"});
    assert_eq!(call(app, "PUT", "/v1/devices/current", Some(&token), body).await.0, 201);
    token
}

#[tokio::test]
async fn history_moves_only_between_own_devices() {
    let (app, db) = app().await;
    let (phone, other_phone) = (new_phone(), new_phone());
    register(&app, &phone).await;
    register(&app, &other_phone).await;
    let new = device(&app, &phone, 0).await;
    let old = device(&app, &phone, 1).await;
    let third = device(&app, &phone, 2).await;
    let stranger = device(&app, &other_phone, 0).await;
    let (new, old, third, stranger) =
        (Some(new.as_str()), Some(old.as_str()), Some(third.as_str()), Some(stranger.as_str()));

    let (status, made) = call(&app, "POST", "/v1/transfers", new, json!({"commitment": KEY})).await;
    assert_eq!(status, 201);
    let id = made["id"].as_str().unwrap();
    let uri = |rest: &str| format!("/v1/transfers/{id}{rest}");
    let key = json!({"key": KEY});
    let part = uri("/parts/0?total=1");

    assert_eq!(call(&app, "GET", "/v1/transfers", old, Value::Null).await.1["id"], id);
    assert_eq!(call(&app, "GET", "/v1/transfers", stranger, Value::Null).await.1, Value::Null);
    assert_eq!(call(&app, "PUT", &uri("/old-key"), stranger, key.clone()).await.0, 409);
    // Máy mới không tự nhận, và chưa được mở khoá khi chưa có khoá máy cũ.
    assert_eq!(call(&app, "PUT", &uri("/old-key"), new, key.clone()).await.0, 409);
    assert_eq!(call(&app, "PUT", &uri("/new-key"), new, key.clone()).await.0, 409);
    assert_eq!(call(&app, "PUT", &uri("/old-key"), old, key.clone()).await.0, 204);
    assert_eq!(call(&app, "PUT", &uri("/old-key"), third, key.clone()).await.0, 409);
    assert_eq!(call(&app, "PUT", &part, old, json!("goi")).await.0, 409);
    assert_eq!(call(&app, "PUT", &uri("/new-key"), new, key.clone()).await.0, 204);
    assert_eq!(call(&app, "PUT", &part, third, json!("goi")).await.0, 409);
    assert_eq!(call(&app, "PUT", &part, old, json!("goi")).await.0, 204);

    let (_, state) = call(&app, "GET", "/v1/transfers", new, Value::Null).await;
    assert_eq!((&state["total"], &state["uploaded"]), (&json!(1), &json!(1)));
    let download = uri("/parts/0");
    assert_eq!(call(&app, "GET", &download, stranger, Value::Null).await.0, 404);
    assert_eq!(call(&app, "GET", &download, third, Value::Null).await.0, 404);
    assert_eq!(call(&app, "GET", &download, new, Value::Null).await, (200, json!("goi")));

    assert_eq!(call(&app, "DELETE", &uri(""), stranger, Value::Null).await.0, 404);
    assert_eq!(call(&app, "DELETE", &uri(""), new, Value::Null).await.0, 204);
    let left: i64 = sqlx::query_scalar("SELECT count(*) FROM transfer_parts WHERE transfer_id = $1::uuid")
        .bind(id)
        .fetch_one(&db)
        .await
        .unwrap();
    assert_eq!(left, 0);

    // Quá hạn thì không còn thấy.
    let (_, made) = call(&app, "POST", "/v1/transfers", new, json!({"commitment": KEY})).await;
    sqlx::query("UPDATE transfers SET expires_at = now() WHERE id = $1::uuid")
        .bind(made["id"].as_str().unwrap())
        .execute(&db)
        .await
        .unwrap();
    assert_eq!(call(&app, "GET", "/v1/transfers", old, Value::Null).await.1, Value::Null);
}
