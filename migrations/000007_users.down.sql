REVOKE EXECUTE ON FUNCTION api.users_list()             FROM authenticated;

DROP FUNCTION IF EXISTS api.users_list();
DROP FUNCTION IF EXISTS private.html_user_row(private.users);
DROP FUNCTION IF EXISTS private.current_user_is_admin();

-- Restore auth_login without is_admin claim (from migration 004)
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
      'role', v_user.role,
      'sub',  v_user.id::TEXT,
      'exp',  EXTRACT(EPOCH FROM (NOW() + INTERVAL '24 hours'))::INT
    )
  );

  RETURN json_build_object('token', v_token);
END;
$$;

ALTER TABLE private.users DROP COLUMN IF EXISTS is_admin;
