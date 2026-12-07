//! Nhật ký và khoảnh khắc 24 giờ. Server đọc được nội dung.
//! Bạn thấy bài của mình và của bạn bè, trừ người chặn nhau.

use axum::{
    extract::{Path, Query, State},
    http::{header::CONTENT_TYPE, StatusCode},
    response::IntoResponse,
    Json,
};
use base64::{prelude::BASE64_STANDARD, Engine};
use openzel_protocol::{Activity, ActivitySeen, Comment, EditPost, NewComment, NewPost, Original, Post, PostCreated, User};
use serde::Deserialize;
use sqlx::PgPool;
use uuid::Uuid;

use crate::{invalid, social, ApiError, App, Session, TOO_MANY};

/// Một ảnh tối đa 512 KB.
const MAX_IMAGE: usize = 512 * 1024;
const MAX_IMAGES: usize = 4;
const MAX_TAGS: usize = 20;
const REACTIONS: [&str; 6] = ["❤️", "👍", "😂", "😮", "😢", "😡"];
/// Cả yêu cầu đăng bài: 4 ảnh dạng base64 và chữ.
pub(crate) const MAX_BODY: usize = 3 * 1024 * 1024;
const NOT_FOUND: ApiError = ApiError(StatusCode::NOT_FOUND, "not_found");

/// Điều kiện "người `$1` được xem bài `p`".
macro_rules! visible {
    () => {
        "(p.expires_at IS NULL OR p.expires_at > now())
         AND (p.author_id = $1 OR (NOT p.private AND EXISTS (
             SELECT 1 FROM friendships f WHERE f.status = 'accepted'
               AND f.user_low = LEAST($1::uuid, p.author_id) AND f.user_high = GREATEST($1::uuid, p.author_id))))
         AND NOT EXISTS (
             SELECT 1 FROM blocks b WHERE (b.blocker_id = $1 AND b.blocked_id = p.author_id)
                OR (b.blocker_id = p.author_id AND b.blocked_id = $1))"
    };
}

/// Bình luận `c` không thuộc người mà `$1` chặn hoặc bị người đó chặn.
macro_rules! unblocked_comment {
    () => {
        "NOT EXISTS (
             SELECT 1 FROM blocks b WHERE (b.blocker_id = $1 AND b.blocked_id = c.author_id)
                OR (b.blocker_id = c.author_id AND b.blocked_id = $1))"
    };
}

/// Trả về tác giả nếu người gọi được xem bài.
pub(crate) async fn author_of(db: &PgPool, me: Uuid, post: Uuid) -> Result<Uuid, ApiError> {
    sqlx::query_scalar(concat!("SELECT p.author_id FROM posts p WHERE p.id = $2 AND ", visible!()))
        .bind(me)
        .bind(post)
        .fetch_optional(db)
        .await?
        .ok_or(NOT_FOUND)
}

/// Chữ bài đăng: không quá dài, không ký tự điều khiển, và không rỗng nếu không có ảnh.
fn valid_text(text: &str, max: usize, has_images: bool) -> bool {
    text.chars().count() <= max
        && (has_images || !text.is_empty())
        && !text.chars().any(|c| c.is_control() && c != '\n')
}

fn jpeg(data: &str) -> Option<Vec<u8>> {
    let bytes = BASE64_STANDARD.decode(data).ok()?;
    (bytes.len() <= MAX_IMAGE && bytes.starts_with(&[0xFF, 0xD8, 0xFF])).then_some(bytes)
}

pub(crate) async fn create(
    State(app): State<App>,
    session: Session,
    Json(req): Json<NewPost>,
) -> Result<(StatusCode, Json<PostCreated>), ApiError> {
    let text = req.text.trim();
    let (max_text, max_images) = if req.moment { (200, 1) } else { (2000, MAX_IMAGES) };
    let sharing = req.share.is_some();
    // Bài chia sẻ không kèm ảnh riêng và không phải khoảnh khắc.
    if req.images.len() > max_images
        || (sharing && (req.moment || !req.images.is_empty()))
        || !valid_text(text, max_text, !req.images.is_empty() || sharing)
    {
        return Err(invalid("invalid_post"));
    }
    let images: Vec<Vec<u8>> = req
        .images
        .iter()
        .map(|i| jpeg(i))
        .collect::<Option<_>>()
        .ok_or(invalid("invalid_image"))?;
    let mut tags = req.tags;
    tags.sort();
    tags.dedup();
    if tags.len() > MAX_TAGS || (req.private && !tags.is_empty()) {
        return Err(invalid("invalid_tags"));
    }
    let friends: i64 = sqlx::query_scalar(
        "SELECT count(*) FROM friendships f WHERE f.status = 'accepted'
           AND ((f.user_low = $1 AND f.user_high = ANY($2)) OR (f.user_high = $1 AND f.user_low = ANY($2)))",
    )
    .bind(session.user_id)
    .bind(&tags)
    .fetch_one(&app.db)
    .await?;
    if friends != tags.len() as i64 {
        return Err(invalid("invalid_tags"));
    }
    // Chia sẻ một bài chia sẻ thì trỏ về bài gốc. Chỉ chia sẻ được bài mình xem được và không riêng tư.
    let original = match req.share {
        Some(target) => Some(
            sqlx::query_scalar::<_, Uuid>(concat!(
                "SELECT p.id FROM posts p
                 WHERE p.id = (SELECT CASE WHEN shared THEN shared_id ELSE id END FROM posts WHERE id = $2)
                   AND NOT p.private AND p.expires_at IS NULL
                   AND EXISTS (SELECT 1 FROM posts s WHERE s.id = $2 AND (s.author_id = $1 OR NOT s.private)) AND ",
                visible!()
            ))
            .bind(session.user_id)
            .bind(target)
            .fetch_optional(&app.db)
            .await?
            .ok_or(NOT_FOUND)?,
        ),
        None => None,
    };
    if !app.posts.take(&session.user_id.to_string()) {
        return Err(TOO_MANY);
    }
    let id = Uuid::new_v4();
    let mut tx = app.db.begin().await?;
    // Dọn luôn khoảnh khắc đã hết hạn.
    sqlx::query("DELETE FROM posts WHERE expires_at <= now()").execute(&mut *tx).await?;
    sqlx::query(
        "INSERT INTO posts (id, author_id, body, expires_at, private, shared, shared_id)
         VALUES ($1, $2, $3, CASE WHEN $4 THEN now() + interval '24 hours' END, $5, $6, $7)",
    )
    .bind(id)
    .bind(session.user_id)
    .bind(text)
    .bind(req.moment)
    .bind(req.private)
    .bind(sharing)
    .bind(original)
    .execute(&mut *tx)
    .await?;
    for (position, data) in images.into_iter().enumerate() {
        sqlx::query("INSERT INTO post_images (post_id, position, data) VALUES ($1, $2, $3)")
            .bind(id)
            .bind(position as i32)
            .bind(data)
            .execute(&mut *tx)
            .await?;
    }
    for user in &tags {
        sqlx::query("INSERT INTO post_tags (post_id, user_id) VALUES ($1, $2)")
            .bind(id)
            .bind(user)
            .execute(&mut *tx)
            .await?;
    }
    tx.commit().await?;
    social::changed(&app, &tags);
    Ok((StatusCode::CREATED, Json(PostCreated { id })))
}

/// Chủ bài sửa chữ và người xem. Ảnh giữ nguyên.
pub(crate) async fn edit(
    State(app): State<App>,
    session: Session,
    Path(id): Path<Uuid>,
    Json(req): Json<EditPost>,
) -> Result<StatusCode, ApiError> {
    let text = req.text.trim();
    let found: Option<(bool, bool)> = sqlx::query_as(
        "SELECT expires_at IS NOT NULL, shared OR EXISTS (SELECT 1 FROM post_images i WHERE i.post_id = p.id)
         FROM posts p WHERE id = $1 AND author_id = $2",
    )
    .bind(id)
    .bind(session.user_id)
    .fetch_optional(&app.db)
    .await?;
    let (moment, has_images) = found.ok_or(NOT_FOUND)?;
    if !valid_text(text, if moment { 200 } else { 2000 }, has_images) {
        return Err(invalid("invalid_post"));
    }
    // Chỉ đổi người xem thì không tính là đã sửa.
    sqlx::query("UPDATE posts SET edited = edited OR body <> $2, body = $2, private = $3 WHERE id = $1")
        .bind(id)
        .bind(text)
        .bind(req.private)
        .execute(&app.db)
        .await?;
    Ok(StatusCode::NO_CONTENT)
}

#[derive(Deserialize)]
pub(crate) struct Feed {
    #[serde(default)]
    moment: bool,
    author: Option<Uuid>,
    /// Lấy các bài cũ hơn `seq` này.
    before: Option<i64>,
}

type PostRow = (Uuid, i64, Uuid, String, String, i64, String, i64, bool, i64, bool, bool, bool, Option<Uuid>, bool);

/// Các bài người `me` được xem, mới trước. Tham số `None` thì không lọc theo nó.
async fn query(
    db: &PgPool,
    me: Uuid,
    moment: Option<bool>,
    author: Option<Uuid>,
    before: Option<i64>,
    id: Option<Uuid>,
) -> Result<Vec<Post>, sqlx::Error> {
    let rows: Vec<PostRow> = sqlx::query_as(concat!(
        r#"SELECT p.id, p.seq, p.author_id, u.display_name, p.body,
                  (SELECT count(*) FROM post_images i WHERE i.post_id = p.id),
                  to_char(p.created_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"'),
                  (SELECT count(*) FROM post_likes l WHERE l.post_id = p.id),
                  EXISTS (SELECT 1 FROM post_likes l WHERE l.post_id = p.id AND l.user_id = $1),
                  (SELECT count(*) FROM post_comments c WHERE c.post_id = p.id AND "#,
        unblocked_comment!(),
        "), p.private, p.edited, p.shared, p.shared_id, p.expires_at IS NOT NULL FROM posts p JOIN users u ON u.id = p.author_id
           WHERE ($2::bool IS NULL OR (p.expires_at IS NOT NULL) = $2)
             AND ($3::uuid IS NULL OR p.author_id = $3) AND ($4::bigint IS NULL OR p.seq < $4)
             AND ($5::uuid IS NULL OR p.id = $5)
             AND ",
        visible!(),
        " ORDER BY p.seq DESC LIMIT 20"
    ))
    .bind(me)
    .bind(moment)
    .bind(author)
    .bind(before)
    .bind(id)
    .fetch_all(db)
    .await?;
    let ids: Vec<Uuid> = rows.iter().map(|r| r.0).collect();
    let tags: Vec<(Uuid, Uuid, String)> = sqlx::query_as(
        "SELECT t.post_id, u.id, u.display_name FROM post_tags t JOIN users u ON u.id = t.user_id
         WHERE t.post_id = ANY($2) AND NOT EXISTS (
             SELECT 1 FROM blocks b WHERE (b.blocker_id = $1 AND b.blocked_id = u.id)
                OR (b.blocker_id = u.id AND b.blocked_id = $1))
         ORDER BY u.display_name, u.id",
    )
    .bind(me)
    .bind(&ids)
    .fetch_all(db)
    .await?;
    let reactions: Vec<(Uuid, String, bool)> = sqlx::query_as(
        "SELECT post_id, emoji, bool_or(user_id = $1) FROM post_likes WHERE post_id = ANY($2)
         GROUP BY post_id, emoji ORDER BY count(*) DESC, emoji",
    )
    .bind(me)
    .bind(&ids)
    .fetch_all(db)
    .await?;
    let shared: Vec<Uuid> = rows.iter().filter_map(|r| r.13).collect();
    // Bài gốc chỉ hiện cho người vốn xem được nó.
    let originals: Vec<(Uuid, Uuid, String, String, i64)> = sqlx::query_as(concat!(
        "SELECT p.id, p.author_id, u.display_name, p.body,
                (SELECT count(*) FROM post_images i WHERE i.post_id = p.id)
         FROM posts p JOIN users u ON u.id = p.author_id WHERE p.id = ANY($2) AND ",
        visible!()
    ))
    .bind(me)
    .bind(&shared)
    .fetch_all(db)
    .await?;
    Ok(rows
        .into_iter()
        .map(|(id, seq, author_id, author_name, text, image_count, created_at, likes, liked, comments, private, edited, shared, shared_id, moment)| Post {
            moment,
            tags: tags
                .iter()
                .filter(|t| t.0 == id)
                .map(|t| User { id: t.1, display_name: t.2.clone() })
                .collect(),
            reaction: reactions.iter().find(|r| r.0 == id && r.2).map(|r| r.1.clone()),
            reactions: reactions.iter().filter(|r| r.0 == id).map(|r| r.1.clone()).collect(),
            original: originals.iter().find(|o| Some(o.0) == shared_id).map(|o| Original {
                id: o.0,
                author_id: o.1,
                author_name: o.2.clone(),
                text: o.3.clone(),
                image_count: o.4,
            }),
            shared,
            id,
            seq,
            author_id,
            author_name,
            text,
            image_count,
            created_at,
            likes,
            liked,
            comments,
            private,
            edited,
        })
        .collect())
}

pub(crate) async fn list(
    State(app): State<App>,
    session: Session,
    Query(feed): Query<Feed>,
) -> Result<Json<Vec<Post>>, ApiError> {
    Ok(Json(query(&app.db, session.user_id, Some(feed.moment), feed.author, feed.before, None).await?))
}

pub(crate) async fn one(
    State(app): State<App>,
    session: Session,
    Path(id): Path<Uuid>,
) -> Result<Json<Post>, ApiError> {
    let mut posts = query(&app.db, session.user_id, None, None, None, Some(id)).await?;
    Ok(Json(posts.pop().ok_or(NOT_FOUND)?))
}

type ActivityRow = (Uuid, Uuid, String, Option<String>, String, String, bool, bool, bool, Option<String>);

/// 30 mục mới nhất: thích và bình luận vào bài của mình, trả lời bình luận của mình.
pub(crate) async fn activity(
    State(app): State<App>,
    session: Session,
) -> Result<Json<Vec<Activity>>, ApiError> {
    let rows: Vec<ActivityRow> = sqlx::query_as(concat!(
        r#"SELECT c.post_id, c.author_id, u.display_name, c.body, p.body,
                  to_char(c.created_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"'),
                  c.created_at > me.posts_seen_at,
                  COALESCE(parent.author_id = $1, false), c.tagged IS NOT NULL, c.emoji
           FROM (SELECT post_id, author_id, body, created_at, parent_id, NULL::uuid AS tagged, NULL::text AS emoji
                 FROM post_comments
                 UNION ALL
                 SELECT post_id, user_id, NULL, created_at, NULL, NULL, emoji FROM post_likes
                 UNION ALL
                 SELECT t.post_id, s.author_id, NULL, s.created_at, NULL, t.user_id, NULL
                 FROM post_tags t JOIN posts s ON s.id = t.post_id) c
           LEFT JOIN post_comments parent ON parent.id = c.parent_id
           JOIN posts p ON p.id = c.post_id
           JOIN users u ON u.id = c.author_id
           JOIN users me ON me.id = $1
           WHERE (c.tagged = $1 OR (c.tagged IS NULL AND (p.author_id = $1 OR parent.author_id = $1)))
             AND c.author_id <> $1 AND "#,
        visible!(),
        " AND ",
        unblocked_comment!(),
        " ORDER BY c.created_at DESC LIMIT 30"
    ))
    .bind(session.user_id)
    .fetch_all(&app.db)
    .await?;
    Ok(Json(
        rows.into_iter()
            .map(|(post_id, user_id, user_name, comment, post_text, created_at, unread, reply, tag, emoji)| Activity {
                post_id,
                user_id,
                user_name,
                comment,
                post_text,
                created_at,
                unread,
                reply,
                tag,
                emoji,
            })
            .collect(),
    ))
}

/// Chỉ đánh dấu tới mục client đã thấy, để mục đến sau vẫn là chưa xem.
pub(crate) async fn seen(
    State(app): State<App>,
    session: Session,
    Json(req): Json<ActivitySeen>,
) -> Result<StatusCode, ApiError> {
    let updated = sqlx::query(
        "UPDATE users SET posts_seen_at = GREATEST(posts_seen_at, LEAST($2::timestamptz, clock_timestamp()))
         WHERE id = $1",
    )
    .bind(session.user_id)
    .bind(req.until)
    .execute(&app.db)
    .await;
    match updated {
        Ok(_) => Ok(StatusCode::NO_CONTENT),
        // PostgreSQL báo lỗi khi chuỗi không phải thời điểm.
        Err(sqlx::Error::Database(_)) => Err(invalid("invalid_time")),
        Err(e) => Err(e.into()),
    }
}

pub(crate) async fn image(
    State(app): State<App>,
    session: Session,
    Path((id, position)): Path<(Uuid, i32)>,
) -> Result<impl IntoResponse, ApiError> {
    author_of(&app.db, session.user_id, id).await?;
    let data: Option<Vec<u8>> =
        sqlx::query_scalar("SELECT data FROM post_images WHERE post_id = $1 AND position = $2")
            .bind(id)
            .bind(position)
            .fetch_optional(&app.db)
            .await?;
    Ok(([(CONTENT_TYPE, "image/jpeg")], data.ok_or(NOT_FOUND)?))
}

pub(crate) async fn remove(
    State(app): State<App>,
    session: Session,
    Path(id): Path<Uuid>,
) -> Result<StatusCode, ApiError> {
    let removed = sqlx::query("DELETE FROM posts WHERE id = $1 AND author_id = $2")
        .bind(id)
        .bind(session.user_id)
        .execute(&app.db)
        .await?;
    if removed.rows_affected() == 0 {
        return Err(NOT_FOUND);
    }
    Ok(StatusCode::NO_CONTENT)
}

#[derive(Deserialize)]
pub(crate) struct React {
    emoji: Option<String>,
}

pub(crate) async fn like(
    State(app): State<App>,
    session: Session,
    Path(id): Path<Uuid>,
    Query(react): Query<React>,
) -> Result<StatusCode, ApiError> {
    let emoji = react.emoji.unwrap_or_else(|| REACTIONS[0].into());
    if !REACTIONS.contains(&emoji.as_str()) {
        return Err(invalid("invalid_reaction"));
    }
    let author = author_of(&app.db, session.user_id, id).await?;
    sqlx::query(
        "INSERT INTO post_likes (post_id, user_id, emoji) VALUES ($1, $2, $3)
         ON CONFLICT (post_id, user_id) DO UPDATE SET emoji = $3",
    )
        .bind(id)
        .bind(session.user_id)
        .bind(emoji)
        .execute(&app.db)
        .await?;
    social::changed(&app, &[author]);
    Ok(StatusCode::NO_CONTENT)
}

pub(crate) async fn unlike(
    State(app): State<App>,
    session: Session,
    Path(id): Path<Uuid>,
) -> Result<StatusCode, ApiError> {
    sqlx::query("DELETE FROM post_likes WHERE post_id = $1 AND user_id = $2")
        .bind(id)
        .bind(session.user_id)
        .execute(&app.db)
        .await?;
    Ok(StatusCode::NO_CONTENT)
}

pub(crate) async fn comments(
    State(app): State<App>,
    session: Session,
    Path(id): Path<Uuid>,
) -> Result<Json<Vec<Comment>>, ApiError> {
    author_of(&app.db, session.user_id, id).await?;
    let rows: Vec<(Uuid, Uuid, String, String, String, Option<Uuid>)> = sqlx::query_as(concat!(
        r#"SELECT c.id, c.author_id, u.display_name, c.body,
                  to_char(c.created_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"'),
                  c.parent_id
           FROM post_comments c JOIN users u ON u.id = c.author_id
           WHERE c.post_id = $2 AND "#,
        unblocked_comment!(),
        " ORDER BY c.created_at, c.id LIMIT 200"
    ))
    .bind(session.user_id)
    .bind(id)
    .fetch_all(&app.db)
    .await?;
    Ok(Json(
        rows.into_iter()
            .map(|(id, author_id, author_name, text, created_at, parent_id)| Comment {
                id,
                author_id,
                author_name,
                text,
                created_at,
                parent_id,
            })
            .collect(),
    ))
}

pub(crate) async fn comment(
    State(app): State<App>,
    session: Session,
    Path(id): Path<Uuid>,
    Json(req): Json<NewComment>,
) -> Result<StatusCode, ApiError> {
    let text = req.text.trim();
    if !(1..=500).contains(&text.chars().count()) || text.chars().any(|c| c.is_control() && c != '\n') {
        return Err(invalid("invalid_comment"));
    }
    let author = author_of(&app.db, session.user_id, id).await?;
    if !app.comments.take(&session.user_id.to_string()) {
        return Err(TOO_MANY);
    }
    // Chỉ một cấp: trả lời một câu trả lời thì gắn vào bình luận gốc.
    let mut parent = None;
    let mut notify = vec![author];
    if let Some(target) = req.parent_id {
        let (root, said_by): (Uuid, Uuid) = sqlx::query_as(concat!(
            "SELECT COALESCE(c.parent_id, c.id), c.author_id FROM post_comments c
             WHERE c.id = $2 AND c.post_id = $3 AND ",
            unblocked_comment!()
        ))
        .bind(session.user_id)
        .bind(target)
        .bind(id)
        .fetch_optional(&app.db)
        .await?
        .ok_or(NOT_FOUND)?;
        parent = Some(root);
        // Người được trả lời là chủ bình luận gốc.
        let root_author: Uuid = sqlx::query_scalar("SELECT author_id FROM post_comments WHERE id = $1")
            .bind(root)
            .fetch_one(&app.db)
            .await?;
        notify.extend([said_by, root_author]);
        notify.sort();
        notify.dedup();
    }
    sqlx::query("INSERT INTO post_comments (id, post_id, author_id, body, parent_id) VALUES ($1, $2, $3, $4, $5)")
        .bind(Uuid::new_v4())
        .bind(id)
        .bind(session.user_id)
        .bind(text)
        .bind(parent)
        .execute(&app.db)
        .await?;
    social::changed(&app, &notify);
    Ok(StatusCode::CREATED)
}

/// Người viết bình luận hoặc chủ bài được xoá.
pub(crate) async fn remove_comment(
    State(app): State<App>,
    session: Session,
    Path((id, comment)): Path<(Uuid, Uuid)>,
) -> Result<StatusCode, ApiError> {
    let removed = sqlx::query(
        "DELETE FROM post_comments c USING posts p
         WHERE c.id = $1 AND c.post_id = $2 AND p.id = c.post_id AND (c.author_id = $3 OR p.author_id = $3)",
    )
    .bind(comment)
    .bind(id)
    .bind(session.user_id)
    .execute(&app.db)
    .await?;
    if removed.rows_affected() == 0 {
        return Err(NOT_FOUND);
    }
    Ok(StatusCode::NO_CONTENT)
}
