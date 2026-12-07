-- Tài khoản đã xoá chỉ còn một dòng rỗng: các tin điều khiển khoá (commit, welcome) trong nhóm
-- vẫn trỏ tới nó, xoá đi thì máy đang offline bị lệch khoá.
ALTER TABLE users ALTER COLUMN phone DROP NOT NULL;
ALTER TABLE users ADD COLUMN deleted_at timestamptz;

-- Báo cáo. Xem trực tiếp trong database; chưa có trang quản trị.
CREATE TABLE reports (
    id          uuid PRIMARY KEY,
    reporter_id uuid NOT NULL REFERENCES users (id) ON DELETE CASCADE,
    user_id     uuid NOT NULL REFERENCES users (id) ON DELETE CASCADE,
    post_id     uuid,
    comment_id  uuid,
    -- Bản chụp chữ lúc báo cáo, vì bài có thể bị sửa hoặc xoá.
    content     text,
    reason      text NOT NULL CHECK (reason IN ('spam', 'harassment', 'inappropriate', 'other')),
    note        text NOT NULL,
    created_at  timestamptz NOT NULL DEFAULT clock_timestamp()
);
