-- Sửa bài, bài chỉ mình xem, trả lời bình luận (một cấp).
ALTER TABLE posts ADD COLUMN private boolean NOT NULL DEFAULT false;
ALTER TABLE posts ADD COLUMN edited boolean NOT NULL DEFAULT false;
ALTER TABLE post_comments ADD COLUMN parent_id uuid REFERENCES post_comments (id) ON DELETE CASCADE;
CREATE INDEX post_comments_parent ON post_comments (parent_id);
