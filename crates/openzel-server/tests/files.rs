//! Cần PostgreSQL: `docker compose up -d --wait`.

mod common;

use common::*;
use serde_json::{json, Value};

#[tokio::test]
async fn only_the_uploader_removes_a_file_and_it_leaves_the_disk() {
    let (app, db) = app().await;
    let mut tokens = Vec::new();
    for _ in 0..2 {
        let phone = new_phone();
        register(&app, &phone).await;
        let token = login(&app, &phone, "mat-khau-tot").await.1["token"].as_str().unwrap().to_string();
        let device = json!({"signature_public_key": "AQ==", "name": "Mac"});
        assert_eq!(call(&app, "PUT", "/v1/devices/current", Some(&token), device).await.0, 201);
        tokens.push(token);
    }
    let (mine, other) = (Some(tokens[0].as_str()), Some(tokens[1].as_str()));
    let (_, cloud) = call(&app, "POST", "/v1/cloud", mine, json!({})).await;
    let to = format!("/v1/files?to={}", cloud["id"].as_str().unwrap());
    let upload = || async { call(&app, "POST", &to, mine, json!("noi dung")).await.1["id"].as_str().unwrap().to_string() };

    let id = upload().await;
    let path = std::path::Path::new("data/files").join(&id);
    assert!(path.exists());
    let uri = format!("/v1/files/{id}");
    assert_eq!(call(&app, "DELETE", &uri, other, Value::Null).await.0, 404);
    assert_eq!(call(&app, "DELETE", &uri, mine, Value::Null).await.0, 204);
    assert_eq!(call(&app, "GET", &uri, mine, Value::Null).await.0, 404);
    assert!(!path.exists());

    // Hội thoại bị xoá thì file của nó cũng được dọn.
    let second = upload().await;
    sqlx::query("DELETE FROM conversations WHERE id = $1::uuid")
        .bind(cloud["id"].as_str().unwrap())
        .execute(&db)
        .await
        .unwrap();
    openzel_server::purge_files(&db, std::path::Path::new("data/files")).await.unwrap();
    assert!(!std::path::Path::new("data/files").join(second).exists());
}
