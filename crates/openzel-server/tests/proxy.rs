//! Server đứng sau reverse proxy. Cần PostgreSQL: `docker compose up -d --wait`.

mod common;

use axum::{body::Body, http::Request, Router};
use common::*;
use serde_json::json;
use tower::ServiceExt;

async fn sign_in(app: &Router, phone: &str, password: &str, forwarded: &str) -> u16 {
    let req = Request::builder()
        .method("POST")
        .uri("/v1/login")
        .header("content-type", "application/json")
        .header("x-forwarded-for", forwarded)
        .body(Body::from(json!({"phone": phone, "password": password}).to_string()))
        .unwrap();
    app.clone().oneshot(req).await.unwrap().status().as_u16()
}

// Một test duy nhất vì biến môi trường dùng chung cả tiến trình.
#[tokio::test]
async fn login_limits_behind_a_proxy() {
    std::env::set_var("OPENZEL_BEHIND_PROXY", "1");
    let (app, _) = app().await;
    let (victim, other) = (new_phone(), new_phone());
    register(&app, &victim).await;
    register(&app, &other).await;

    // Mỗi người một địa chỉ: người này sai nhiều không chặn người kia.
    for _ in 0..5 {
        assert_eq!(sign_in(&app, &victim, "sai-mat-khau", "10.0.0.1").await, 401);
    }
    assert_eq!(sign_in(&app, &victim, "mat-khau-tot", "10.0.0.1").await, 429);
    assert_eq!(sign_in(&app, &other, "mat-khau-tot", "10.0.0.2").await, 200);
    // Chỉ tin phần do proxy ghi thêm ở cuối, phần client tự khai đứng trước.
    assert_eq!(sign_in(&app, &other, "mat-khau-tot", "1.2.3.4, 10.0.0.1").await, 429);

    // Đổi địa chỉ liên tục vẫn không dò được một tài khoản mãi.
    for n in 0..15 {
        assert_eq!(sign_in(&app, &victim, "sai-mat-khau", &format!("10.0.1.{n}")).await, 401);
    }
    assert_eq!(sign_in(&app, &victim, "sai-mat-khau", "10.0.2.1").await, 429);
    assert_eq!(sign_in(&app, &other, "mat-khau-tot", "10.0.2.2").await, 200);
}
