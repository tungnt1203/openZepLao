-- Tin tự xoá. `ttl` tính bằng giây; NULL là không xoá.
ALTER TABLE conversations ADD COLUMN ttl integer;
ALTER TABLE conversations ADD COLUMN ttl_by uuid;
ALTER TABLE messages ADD COLUMN ttl integer;
ALTER TABLE files ADD COLUMN expires_at timestamptz;
CREATE INDEX messages_expiring ON messages (created_at) WHERE ttl IS NOT NULL;
