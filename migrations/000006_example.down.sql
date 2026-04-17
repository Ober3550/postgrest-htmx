-- 000006_example.down.sql
-- Remove the example notes application.

REVOKE EXECUTE ON FUNCTION api.notes_delete(UUID) FROM authenticated;
REVOKE EXECUTE ON FUNCTION api.notes_add(TEXT)    FROM authenticated;
REVOKE EXECUTE ON FUNCTION api.notes_list()       FROM authenticated;

DROP FUNCTION IF EXISTS api.notes_delete(UUID);
DROP FUNCTION IF EXISTS api.notes_add(TEXT);
DROP FUNCTION IF EXISTS api.notes_list();
DROP FUNCTION IF EXISTS private.html_notes_list();
DROP FUNCTION IF EXISTS private.html_note(api.notes);

DROP TABLE IF EXISTS api.notes;
