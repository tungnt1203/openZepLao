-- "Cloud của tôi": nhóm mã hoá chỉ có một người, mỗi người một cái.
ALTER TABLE conversations ADD COLUMN cloud_owner uuid UNIQUE REFERENCES users (id) ON DELETE CASCADE;
