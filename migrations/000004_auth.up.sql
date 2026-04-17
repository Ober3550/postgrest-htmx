-- 004_auth.sql
-- User management with bcrypt password hashing and JWT-based authentication.
-- Row Level Security uses private.current_user_id() to scope rows per user.

-- Require pgcrypto for bcrypt and gen_random_uuid
CREATE EXTENSION IF NOT EXISTS pgcrypto;

-- ─── Users table ────────────────────────────────────────────────────────────

CREATE TABLE IF NOT EXISTS private.users (
  id            UUID        PRIMARY KEY DEFAULT gen_random_uuid(),
  email         TEXT        NOT NULL UNIQUE,
  password_hash TEXT        NOT NULL,
  role          TEXT        NOT NULL DEFAULT 'authenticated'
                            CHECK (role IN ('authenticated', 'web_anon')),
  created_at    TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at    TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- Keep updated_at current automatically
CREATE OR REPLACE FUNCTION private.set_updated_at()
RETURNS TRIGGER
LANGUAGE plpgsql AS $$
BEGIN
  NEW.updated_at := NOW();
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS set_updated_at ON private.users;
CREATE TRIGGER set_updated_at
  BEFORE UPDATE ON private.users
  FOR EACH ROW EXECUTE FUNCTION private.set_updated_at();

-- ─── JWT claim helpers ───────────────────────────────────────────────────────

-- Read the authenticated user's UUID from the JWT 'sub' claim.
-- Returns NULL for anonymous (web_anon) requests.
CREATE OR REPLACE FUNCTION private.current_user_id()
RETURNS UUID
LANGUAGE sql
STABLE AS $$
  SELECT (NULLIF(current_setting('request.jwt.claims', true), '')::JSON->>'sub')::UUID
$$;

-- ─── Registration ────────────────────────────────────────────────────────────

CREATE OR REPLACE FUNCTION api.auth_register(email TEXT, password TEXT)
RETURNS JSON
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = private, public AS $$
DECLARE
  v_user_id UUID;
BEGIN
  -- Basic input validation
  IF email IS NULL OR trim(email) = '' THEN
    RAISE EXCEPTION 'email is required' USING ERRCODE = 'invalid_parameter_value';
  END IF;
  IF password IS NULL OR length(password) < 8 THEN
    RAISE EXCEPTION 'password must be at least 8 characters' USING ERRCODE = 'invalid_parameter_value';
  END IF;

  INSERT INTO private.users (email, password_hash)
  VALUES (lower(trim(email)), crypt(password, gen_salt('bf', 12)))
  RETURNING id INTO v_user_id;

  RETURN json_build_object('id', v_user_id, 'email', lower(trim(email)));
END;
$$;

-- Only anonymous users can register (already-authenticated users use a
-- different flow for profile changes).
GRANT EXECUTE ON FUNCTION api.auth_register(TEXT, TEXT) TO web_anon;

-- ─── Login ───────────────────────────────────────────────────────────────────

-- Returns a JWT that PostgREST accepts in the Authorization header.
-- The token encodes the PostgreSQL role so PostgREST can switch to it.
CREATE OR REPLACE FUNCTION api.auth_login(email TEXT, password TEXT)
RETURNS JSON
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = private, public AS $$
DECLARE
  v_user     private.users;
  v_token    TEXT;
BEGIN
  SELECT * INTO v_user
  FROM private.users
  WHERE private.users.email = lower(trim(auth_login.email));

  IF NOT FOUND OR v_user.password_hash != crypt(password, v_user.password_hash) THEN
    -- Return the same error for both "not found" and "wrong password" to
    -- avoid user-enumeration attacks.
    RAISE EXCEPTION 'invalid credentials' USING ERRCODE = 'invalid_password';
  END IF;

  v_token := private.jwt_sign(
    json_build_object(
      'role', v_user.role,
      'sub',  v_user.id::TEXT,
      'exp',  EXTRACT(EPOCH FROM (NOW() + INTERVAL '24 hours'))::INT
    )
  );

  RETURN json_build_object('token', v_token);
END;
$$;

GRANT EXECUTE ON FUNCTION api.auth_login(TEXT, TEXT) TO web_anon;

-- ─── Current user profile ────────────────────────────────────────────────────

-- Returns the profile of the currently authenticated user.
CREATE OR REPLACE FUNCTION api.auth_me()
RETURNS JSON
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = private, public AS $$
  SELECT json_build_object(
    'id',    id,
    'email', email,
    'role',  role
  )
  FROM private.users
  WHERE id = private.current_user_id();
$$;

GRANT EXECUTE ON FUNCTION api.auth_me() TO authenticated;

-- ─── Password change ─────────────────────────────────────────────────────────

CREATE OR REPLACE FUNCTION api.auth_change_password(old_password TEXT, new_password TEXT)
RETURNS JSON
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = private, public AS $$
DECLARE
  v_user private.users;
BEGIN
  IF new_password IS NULL OR length(new_password) < 8 THEN
    RAISE EXCEPTION 'new password must be at least 8 characters' USING ERRCODE = 'invalid_parameter_value';
  END IF;

  SELECT * INTO v_user FROM private.users WHERE id = private.current_user_id();

  IF NOT FOUND OR v_user.password_hash != crypt(old_password, v_user.password_hash) THEN
    RAISE EXCEPTION 'invalid credentials' USING ERRCODE = 'invalid_password';
  END IF;

  UPDATE private.users
    SET password_hash = crypt(new_password, gen_salt('bf', 12))
  WHERE id = v_user.id;

  RETURN json_build_object('status', 'ok');
END;
$$;

GRANT EXECUTE ON FUNCTION api.auth_change_password(TEXT, TEXT) TO authenticated;
