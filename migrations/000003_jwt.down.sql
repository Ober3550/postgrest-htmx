-- 000003_jwt.down.sql
-- Remove JWT helper functions from the private schema.

DROP FUNCTION IF EXISTS private.jwt_verify(TEXT, TEXT);
DROP FUNCTION IF EXISTS private.jwt_sign(JSON, TEXT);
DROP FUNCTION IF EXISTS private.algorithm_sign(TEXT, TEXT, TEXT);
DROP FUNCTION IF EXISTS private.url_decode(TEXT);
DROP FUNCTION IF EXISTS private.url_encode(BYTEA);

-- Remove the database-level GUC for the JWT secret
DO $$
BEGIN
  EXECUTE format('ALTER DATABASE %I RESET app.jwt_secret', current_database());
END
$$;
