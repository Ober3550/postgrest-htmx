-- 003_jwt.sql
-- Pure-SQL JWT helpers using pgcrypto.
-- These are used by the login function to issue signed tokens.

-- Enable pgcrypto so hmac() is available.
CREATE EXTENSION IF NOT EXISTS pgcrypto;
--
-- The JWT secret is stored as a database-level GUC so it can be read at
-- runtime without hardcoding. Set it to match PGRST_JWT_SECRET in your .env.

-- Store the JWT secret as a database-level setting.
-- Override this at startup or update it here to match your .env value.
-- Uses EXECUTE so we can reference current_database() dynamically.
DO $$
BEGIN
  EXECUTE format(
    'ALTER DATABASE %I SET app.jwt_secret TO %L',
    current_database(),
    'super-secret-jwt-token-change-me-32chars'
  );
END
$$;

-- ─── Helpers ────────────────────────────────────────────────────────────────

CREATE OR REPLACE FUNCTION private.url_encode(data BYTEA)
RETURNS TEXT
LANGUAGE sql
IMMUTABLE STRICT AS $$
  -- Standard base64url encoding: replace +/= and strip newlines
  SELECT translate(encode(data, 'base64'), E'+/=\n', '-_');
$$;

CREATE OR REPLACE FUNCTION private.url_decode(data TEXT)
RETURNS BYTEA
LANGUAGE sql
IMMUTABLE STRICT AS $$
  -- Pad to a multiple of 4 then decode
  SELECT decode(
    translate(data, '-_', '+/')
      || repeat('=', (4 - length(data) % 4) % 4),
    'base64'
  );
$$;

CREATE OR REPLACE FUNCTION private.algorithm_sign(
  signables TEXT,
  secret    TEXT,
  algorithm TEXT DEFAULT 'HS256'
)
RETURNS TEXT
LANGUAGE sql
IMMUTABLE STRICT AS $$
  SELECT CASE algorithm
    WHEN 'HS256' THEN private.url_encode(hmac(signables, secret, 'sha256'))
    WHEN 'HS384' THEN private.url_encode(hmac(signables, secret, 'sha384'))
    WHEN 'HS512' THEN private.url_encode(hmac(signables, secret, 'sha512'))
    ELSE NULL
  END;
$$;

-- ─── Public API ─────────────────────────────────────────────────────────────

-- Sign a JSON payload and return a JWT string.
CREATE OR REPLACE FUNCTION private.jwt_sign(
  payload   JSON,
  algorithm TEXT DEFAULT 'HS256'
)
RETURNS TEXT
LANGUAGE sql
STABLE STRICT AS $$
  SELECT array_to_string(ARRAY[
    private.url_encode(convert_to('{"alg":"' || algorithm || '","typ":"JWT"}', 'utf8')),
    private.url_encode(convert_to(payload::TEXT, 'utf8')),
    private.algorithm_sign(
      private.url_encode(convert_to('{"alg":"' || algorithm || '","typ":"JWT"}', 'utf8'))
        || '.' ||
      private.url_encode(convert_to(payload::TEXT, 'utf8')),
      current_setting('app.jwt_secret'),
      algorithm
    )
  ], '.');
$$;

-- Verify a JWT token. Returns header, payload, and whether the signature is valid.
CREATE OR REPLACE FUNCTION private.jwt_verify(
  token     TEXT,
  algorithm TEXT DEFAULT 'HS256'
)
RETURNS TABLE (
  header  JSON,
  payload JSON,
  valid   BOOLEAN
)
LANGUAGE sql
STABLE STRICT AS $$
  SELECT
    convert_from(private.url_decode(parts[1]), 'utf8')::JSON AS header,
    convert_from(private.url_decode(parts[2]), 'utf8')::JSON AS payload,
    parts[3] = private.algorithm_sign(parts[1] || '.' || parts[2],
                                      current_setting('app.jwt_secret'),
                                      algorithm)              AS valid
  FROM (SELECT regexp_split_to_array(token, '\.') AS parts) t;
$$;
