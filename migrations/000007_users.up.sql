-- 007_users.sql
-- Adds is_admin flag to users and exposes api.users_list().
-- Admins see all users; regular authenticated users see only their own row.

-- ─── Schema change ───────────────────────────────────────────────────────────

ALTER TABLE private.users
  ADD COLUMN IF NOT EXISTS is_admin BOOLEAN NOT NULL DEFAULT false;

-- ─── Helper: is the current JWT holder an admin? ──────────────────────────────

CREATE OR REPLACE FUNCTION private.current_user_is_admin()
RETURNS BOOLEAN
LANGUAGE sql
STABLE AS $$
  SELECT COALESCE(
    (SELECT is_admin FROM private.users WHERE id = private.current_user_id()),
    false
  );
$$;

-- ─── HTML helper: single user row ─────────────────────────────────────────────

CREATE OR REPLACE FUNCTION private.html_user_row(u private.users)
RETURNS TEXT
LANGUAGE sql
STABLE AS $$
  SELECT format(
    '<tr><td>%s</td><td>%s</td><td>%s</td><td>%s</td></tr>',
    u.id,
    u.email,
    CASE WHEN u.is_admin THEN 'admin' ELSE 'user' END,
    u.created_at::DATE
  );
$$;

-- ─── API function ─────────────────────────────────────────────────────────────

CREATE OR REPLACE FUNCTION api.users_list()
RETURNS "text/html"
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = private, public AS $$
  SELECT COALESCE(
    string_agg(private.html_user_row(u), '' ORDER BY u.created_at),
    '<tr><td colspan="4">No users found.</td></tr>'
  )
  FROM private.users u
  WHERE private.current_user_is_admin()
     OR u.id = private.current_user_id();
$$;

GRANT EXECUTE ON FUNCTION api.users_list() TO authenticated;

-- ─── Update auth_login to include is_admin in the JWT ─────────────────────────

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
    RAISE EXCEPTION 'invalid credentials' USING ERRCODE = 'invalid_password';
  END IF;

  v_token := private.jwt_sign(
    json_build_object(
      'role',     v_user.role,
      'sub',      v_user.id::TEXT,
      'is_admin', v_user.is_admin,
      'exp',      EXTRACT(EPOCH FROM (NOW() + INTERVAL '24 hours'))::INT
    )
  );

  RETURN json_build_object('token', v_token);
END;
$$;
