-- 000005_templates.down.sql
-- Remove template storage and rendering infrastructure.

REVOKE EXECUTE ON FUNCTION api.page(TEXT, JSONB)     FROM web_anon, authenticated;
REVOKE EXECUTE ON FUNCTION api.fragment(TEXT, JSONB) FROM web_anon, authenticated;

DROP FUNCTION IF EXISTS api.page(TEXT, JSONB);
DROP FUNCTION IF EXISTS api.fragment(TEXT, JSONB);
DROP FUNCTION IF EXISTS private.upsert_template(TEXT, TEXT);
DROP FUNCTION IF EXISTS private.render_page(TEXT, TEXT, JSONB);
DROP FUNCTION IF EXISTS private.render_template(TEXT, JSONB);
DROP FUNCTION IF EXISTS private.html_escape(TEXT);

DROP TABLE IF EXISTS private.templates;

DROP DOMAIN IF EXISTS "text/html";
