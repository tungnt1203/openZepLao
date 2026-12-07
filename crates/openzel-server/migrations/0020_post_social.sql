-- Cảm xúc, gắn thẻ và chia sẻ bài.
ALTER TABLE post_likes ADD COLUMN emoji text NOT NULL DEFAULT '❤️';
CREATE TABLE post_tags (
    post_id uuid NOT NULL REFERENCES posts (id) ON DELETE CASCADE,
    user_id uuid NOT NULL REFERENCES users (id) ON DELETE CASCADE,
    PRIMARY KEY (post_id, user_id)
);
CREATE INDEX post_tags_user ON post_tags (user_id);
-- `shared` giữ nguyên khi bài gốc bị xoá, để còn hiện "bài gốc không còn".
ALTER TABLE posts ADD COLUMN shared boolean NOT NULL DEFAULT false;
ALTER TABLE posts ADD COLUMN shared_id uuid REFERENCES posts (id) ON DELETE SET NULL;
CREATE INDEX posts_shared ON posts (shared_id);
