-- Chuyển lịch sử giữa các thiết bị của một người (docs/07). Mỗi người một yêu cầu, tự hết hạn.
CREATE TABLE transfers (
    id uuid PRIMARY KEY,
    user_id uuid NOT NULL UNIQUE REFERENCES users (id) ON DELETE CASCADE,
    new_device uuid NOT NULL,
    old_device uuid,
    commitment bytea NOT NULL,
    old_key bytea,
    new_key bytea,
    total integer,
    expires_at timestamptz NOT NULL
);

CREATE TABLE transfer_parts (
    transfer_id uuid NOT NULL REFERENCES transfers (id) ON DELETE CASCADE,
    part integer NOT NULL,
    data bytea NOT NULL,
    PRIMARY KEY (transfer_id, part)
);
