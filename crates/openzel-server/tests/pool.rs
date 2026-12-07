//! Cần PostgreSQL: `docker compose up -d --wait`.

mod common;

use std::time::Duration;

use common::*;
use serde_json::{json, Value};

/// Một yêu cầu không được giữ kết nối này rồi chờ kết nối khác: khi đông sẽ kẹt cả pool.
#[tokio::test]
async fn group_info_needs_only_one_connection() {
    let (_, db) = app().await;
    let one = sqlx::postgres::PgPoolOptions::new()
        .max_connections(1)
        .acquire_timeout(Duration::from_secs(3))
        .connect_with((*db.connect_options()).clone())
        .await
        .unwrap();
    let app = openzel_server::router(one);
    let phone = new_phone();
    register(&app, &phone).await;
    let token = login(&app, &phone, "mat-khau-tot").await.1["token"].as_str().unwrap().to_string();
    let token = Some(token.as_str());
    let device = json!({"signature_public_key": "AQ==", "name": "Mac"});
    assert_eq!(call(&app, "PUT", "/v1/devices/current", token, device).await.0, 201);
    let (_, cloud) = call(&app, "POST", "/v1/cloud", token, json!({})).await;
    let uri = format!("/v1/conversations/{}/group-info", cloud["id"].as_str().unwrap());
    assert_eq!(call(&app, "GET", &uri, token, Value::Null).await.0, 200);
}
