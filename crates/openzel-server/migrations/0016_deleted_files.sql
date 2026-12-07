-- Dòng file bị xoá (kể cả do hội thoại hay tài khoản bị xoá) thì ghi lại để server xoá nó trên đĩa.
CREATE TABLE deleted_files (id uuid PRIMARY KEY);

CREATE FUNCTION remember_deleted_file() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    INSERT INTO deleted_files (id) VALUES (OLD.id) ON CONFLICT DO NOTHING;
    RETURN OLD;
END $$;

CREATE TRIGGER files_deleted AFTER DELETE ON files FOR EACH ROW EXECUTE FUNCTION remember_deleted_file();
