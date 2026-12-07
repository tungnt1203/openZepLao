//! Server openZel: tài khoản, bạn bè, hội thoại, nhóm, file. Server không đọc được nội dung tin.

mod account;
mod auth;
mod chat;
mod devices;
mod error;
mod files;
mod groups;
mod hub;
mod limit;
mod mls;
mod phone;
mod posts;
mod profile;
mod reports;
mod routes;
mod social;
mod state;
mod transfers;

use auth::Session;
use error::{invalid, ApiError, INTERNAL, TOO_MANY};
use state::App;

pub use chat::purge as purge_messages;
pub use files::purge as purge_files;
pub use routes::router;
pub use transfers::purge as purge_transfers;

use sqlx::PgPool;

pub async fn migrate(db: &PgPool) -> Result<(), sqlx::migrate::MigrateError> {
    sqlx::migrate!().run(db).await
}
