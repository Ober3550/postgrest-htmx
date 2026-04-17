-- 001_roles.sql
-- Creates the three-tier role system used by PostgREST.
--
--   authenticator  — the role PostgREST connects as; has no direct privileges,
--                    only the ability to switch to the roles below.
--   web_anon       — unauthenticated / public requests
--   authenticated  — any request carrying a valid JWT

DO $$
BEGIN
  -- authenticator: the connection role for PostgREST
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'authenticator') THEN
    CREATE ROLE authenticator NOINHERIT LOGIN PASSWORD 'authenticator_pass';
  END IF;

  -- web_anon: public (no JWT) requests
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'web_anon') THEN
    CREATE ROLE web_anon NOLOGIN;
  END IF;

  -- authenticated: requests with a valid JWT
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'authenticated') THEN
    CREATE ROLE authenticated NOLOGIN;
  END IF;
END
$$;

-- Allow authenticator to switch into either role
GRANT web_anon     TO authenticator;
GRANT authenticated TO authenticator;
