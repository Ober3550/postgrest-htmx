-- 005_templates.sql
-- HTML template storage and rendering system.
--
-- Templates are stored in private.templates, keyed by path (e.g. "pages/index").
-- They are loaded from the filesystem via scripts/load-templates.sh.
--
-- Variable syntax:  {{variable_name}}   — replaced from the vars JSONB argument
-- Include syntax:   {{include:path}}    — inlines another template by path
--
-- The single public endpoint api.page(path, vars) renders any stored template.

-- Register text/html as a return domain so PostgREST sends the correct
-- Content-Type header for functions that return HTML.
DO $$
BEGIN
  IF NOT EXISTS (SELECT FROM pg_type WHERE typname = 'text/html') THEN
    CREATE DOMAIN "text/html" AS TEXT;
  END IF;
END
$$;

-- ─── Storage ─────────────────────────────────────────────────────────────────

CREATE TABLE IF NOT EXISTS private.templates (
  path        TEXT        PRIMARY KEY,          -- e.g. "pages/index"
  content     TEXT        NOT NULL,
  created_at  TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at  TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

DROP TRIGGER IF EXISTS set_template_updated_at ON private.templates;
CREATE TRIGGER set_template_updated_at
  BEFORE UPDATE ON private.templates
  FOR EACH ROW EXECUTE FUNCTION private.set_updated_at();

-- ─── HTML escaping ───────────────────────────────────────────────────────────

-- Escape user-supplied values before inserting them into HTML to prevent XSS.
CREATE OR REPLACE FUNCTION private.html_escape(input TEXT)
RETURNS TEXT
LANGUAGE sql
IMMUTABLE STRICT AS $$
  SELECT replace(
    replace(
      replace(
        replace(
          replace(input, '&', '&amp;'),
        '"', '&quot;'),
      '''', '&#39;'),
    '<', '&lt;'),
  '>', '&gt;');
$$;

-- ─── Rendering ───────────────────────────────────────────────────────────────

-- Render a template by path with optional variable substitution.
--
-- Processing order:
--   1. Resolve {{include:some/path}} — inline-include another template (loops
--      until no directives remain, supports nested includes up to 10 levels).
--   2. Replace {{variable_name}} with HTML-escaped values from p_vars.
--   3. Strip any remaining unresolved {{...}} placeholders.
CREATE OR REPLACE FUNCTION private.render_template(
  p_path TEXT,
  p_vars JSONB DEFAULT '{}'
)
RETURNS TEXT
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = private, public AS $$
DECLARE
  v_content TEXT;
  v_include TEXT;
  v_key     TEXT;
  v_value   TEXT;
  v_depth   INT := 0;
BEGIN
  SELECT content INTO v_content
  FROM private.templates
  WHERE path = p_path;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Template not found: %', p_path
      USING ERRCODE = 'no_data_found';
  END IF;

  -- Resolve {{include:some/path}} directives iteratively.
  -- A depth counter guards against circular includes.
  LOOP
    v_include := (regexp_match(v_content, '\{\{include:([^}]+)\}\}'))[1];
    EXIT WHEN v_include IS NULL;
    v_depth := v_depth + 1;
    IF v_depth > 10 THEN
      RAISE EXCEPTION 'Template include depth limit exceeded in: %', p_path;
    END IF;
    v_content := replace(
      v_content,
      '{{include:' || v_include || '}}',
      COALESCE(
        (SELECT t.content FROM private.templates t WHERE t.path = trim(v_include)),
        '<!-- template not found: ' || private.html_escape(trim(v_include)) || ' -->'
      )
    );
  END LOOP;

  -- Replace {{variable_name}} with HTML-escaped values from p_vars.
  -- Variables whose keys are prefixed with 'raw:' skip HTML escaping —
  -- use this only for values you have already sanitised yourself.
  FOR v_key, v_value IN SELECT key, value FROM jsonb_each_text(p_vars) LOOP
    IF v_key LIKE 'raw:%' THEN
      v_content := replace(v_content, '{{' || substring(v_key FROM 5) || '}}', v_value);
    ELSE
      v_content := replace(v_content, '{{' || v_key || '}}', private.html_escape(v_value));
    END IF;
  END LOOP;

  -- Strip any remaining unresolved placeholders.
  v_content := regexp_replace(v_content, '\{\{[^}]+\}\}', '', 'g');

  RETURN v_content;
END;
$$;

-- Convenience wrapper: render a content template and wrap it in a layout.
-- The content template's rendered output is injected as {{slot}} in the layout.
-- Use raw:slot so the already-rendered HTML isn't double-escaped.
CREATE OR REPLACE FUNCTION private.render_page(
  p_content_path TEXT,
  p_layout_path  TEXT DEFAULT 'components/base',
  p_vars         JSONB DEFAULT '{}'
)
RETURNS TEXT
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = private, public AS $$
  SELECT private.render_template(
    p_layout_path,
    p_vars || jsonb_build_object('raw:slot', private.render_template(p_content_path, p_vars))
  );
$$;

-- ─── Public endpoints ────────────────────────────────────────────────────────

-- Render a raw template fragment (no layout wrapping).
-- Useful for htmx partial responses.
CREATE OR REPLACE FUNCTION api.fragment(
  path TEXT,
  vars JSONB DEFAULT '{}'
)
RETURNS "text/html"
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = private, public AS $$
  SELECT private.render_template(path, vars);
$$;

GRANT EXECUTE ON FUNCTION api.fragment(TEXT, JSONB) TO web_anon, authenticated;

-- Render a full page: wraps the content template in layouts/base.
-- Pass title, and any other variables the template needs, in vars.
CREATE OR REPLACE FUNCTION api.page(
  path  TEXT,
  vars  JSONB DEFAULT '{}'
)
RETURNS "text/html"
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = private, public AS $$
  SELECT private.render_page(path, 'components/base', vars);
$$;

GRANT EXECUTE ON FUNCTION api.page(TEXT, JSONB) TO web_anon, authenticated;

-- ─── Template management (admin helper) ──────────────────────────────────────

-- Upsert a template. Called by scripts/load-templates.sh.
-- The authenticator superuser runs the migration scripts so no role grant
-- is needed — this function is called directly via psql, not via PostgREST.
CREATE OR REPLACE FUNCTION private.upsert_template(p_path TEXT, p_content TEXT)
RETURNS VOID
LANGUAGE sql AS $$
  INSERT INTO private.templates (path, content)
  VALUES (p_path, p_content)
  ON CONFLICT (path) DO UPDATE
    SET content    = EXCLUDED.content,
        updated_at = NOW();
$$;
