use std::net::SocketAddr;

#[tokio::main]
async fn main() -> Result<(), Box<dyn std::error::Error>> {
    let url = std::env::var("DATABASE_URL")?;
    // Chưa có TLS: mặc định chỉ nghe trên máy này.
    let addr = std::env::var("OPENZEL_ADDR").unwrap_or_else(|_| "127.0.0.1:8080".into());
    let db = sqlx::PgPool::connect(&url).await?;
    openzel_server::migrate(&db).await?;
    let listener = tokio::net::TcpListener::bind(&addr).await?;
    println!("openzel-server: http://{addr}");
    // Gói lịch sử quá hạn phải bị xoá kể cả khi không ai gọi tới.
    let expired = db.clone();
    let files = std::env::var("OPENZEL_FILES_DIR").unwrap_or_else(|_| "data/files".into());
    tokio::spawn(async move {
        let mut every = tokio::time::interval(std::time::Duration::from_secs(60));
        loop {
            every.tick().await;
            if let Err(e) = openzel_server::purge_transfers(&expired).await {
                eprintln!("transfers: {e}");
            }
            if let Err(e) = openzel_server::purge_messages(&expired).await {
                eprintln!("messages: {e}");
            }
            if let Err(e) = openzel_server::purge_files(&expired, files.as_ref()).await {
                eprintln!("files: {e}");
            }
        }
    });
    let app = openzel_server::router(db).into_make_service_with_connect_info::<SocketAddr>();
    axum::serve(listener, app).await?;
    Ok(())
}
