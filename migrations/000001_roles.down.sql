-- 000001_roles.down.sql
-- Revoke grants and drop the three PostgREST roles.

REVOKE web_anon      FROM authenticator;
REVOKE authenticated FROM authenticator;

DROP ROLE IF EXISTS authenticated;
DROP ROLE IF EXISTS web_anon;
DROP ROLE IF EXISTS authenticator;
