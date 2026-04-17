-- 000004_auth.down.sql
-- Remove auth functions, triggers, the users table, and pgcrypto.

REVOKE EXECUTE ON FUNCTION api.auth_change_password(TEXT, TEXT) FROM authenticated;
REVOKE EXECUTE ON FUNCTION api.auth_me()                        FROM authenticated;
REVOKE EXECUTE ON FUNCTION api.auth_login(TEXT, TEXT)           FROM web_anon;
REVOKE EXECUTE ON FUNCTION api.auth_register(TEXT, TEXT)        FROM web_anon;

DROP FUNCTION IF EXISTS api.auth_change_password(TEXT, TEXT);
DROP FUNCTION IF EXISTS api.auth_me();
DROP FUNCTION IF EXISTS api.auth_login(TEXT, TEXT);
DROP FUNCTION IF EXISTS api.auth_register(TEXT, TEXT);

DROP FUNCTION IF EXISTS private.current_user_id();
DROP FUNCTION IF EXISTS private.set_updated_at();

DROP TABLE IF EXISTS private.users;

DROP EXTENSION IF EXISTS pgcrypto;
