-- 000002_schemas.down.sql
-- Drop the api and private schemas and everything in them.

DROP SCHEMA IF EXISTS api     CASCADE;
DROP SCHEMA IF EXISTS private CASCADE;
