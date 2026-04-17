-- 002_schemas.sql
-- Creates the two schemas used by this platform.
--
--   api      — exposed by PostgREST; all public functions and views live here
--   private  — internal helpers, tables, and functions NOT exposed by PostgREST

CREATE SCHEMA IF NOT EXISTS api;
CREATE SCHEMA IF NOT EXISTS private;

-- PostgREST only exposes the 'api' schema (see PGRST_DB_SCHEMA).
-- The 'private' schema is never directly accessible via HTTP.

-- Grant schema-level usage
GRANT USAGE ON SCHEMA api TO web_anon, authenticated;
-- private schema is intentionally not granted to any login role
