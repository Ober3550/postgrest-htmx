-- 006_example.sql
-- Example application: a simple notes app demonstrating templates, auth, and RLS.
--
-- Provides:
--   api.notes              — table of user notes (RLS-protected)
--   api.notes_list()       — returns the notes list HTML fragment
--   api.notes_add()        — inserts a note and returns the refreshed fragment
--   api.notes_delete()     — deletes a note and returns the refreshed fragment

-- ─── Notes table ─────────────────────────────────────────────────────────────

CREATE TABLE IF NOT EXISTS api.notes (
  id         UUID        PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id    UUID        NOT NULL,   -- references private.users(id) logically
  body       TEXT        NOT NULL CHECK (length(body) BETWEEN 1 AND 4000),
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- Enable Row Level Security — users only see their own notes
ALTER TABLE api.notes ENABLE ROW LEVEL SECURITY;

-- Authenticated users can select, insert, update, and delete their own rows
CREATE POLICY notes_select ON api.notes FOR SELECT
  TO authenticated
  USING (user_id = private.current_user_id());

CREATE POLICY notes_insert ON api.notes FOR INSERT
  TO authenticated
  WITH CHECK (user_id = private.current_user_id());

CREATE POLICY notes_update ON api.notes FOR UPDATE
  TO authenticated
  USING (user_id = private.current_user_id())
  WITH CHECK (user_id = private.current_user_id());

CREATE POLICY notes_delete ON api.notes FOR DELETE
  TO authenticated
  USING (user_id = private.current_user_id());

-- Grant table access to the authenticated role
GRANT SELECT, INSERT, UPDATE, DELETE ON api.notes TO authenticated;

-- ─── HTML helpers ─────────────────────────────────────────────────────────────

-- Render a single note as an HTML fragment
CREATE OR REPLACE FUNCTION private.html_note(n api.notes)
RETURNS TEXT
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = private, public AS $$
  SELECT format(
    $html$
    <li class="note" id="note-%1$s">
      <p>%2$s</p>
      <footer>
        <small>%3$s</small>
        <button class="outline contrast"
                hx-post="/api/notes/delete"
                hx-vals='{"note_id": "%1$s"}'
                hx-target="#notes-list"
                hx-trigger="click"
                hx-confirm="Delete this note?"
                hx-headers='{"Accept": "text/html"}'>
          Delete
        </button>
      </footer>
    </li>
    $html$,
    n.id,
    private.html_escape(n.body),
    to_char(n.created_at AT TIME ZONE 'UTC', 'YYYY-MM-DD HH24:MI UTC')
  );
$$;

-- Render all notes for the current user as an HTML fragment
CREATE OR REPLACE FUNCTION private.html_notes_list()
RETURNS TEXT
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = private, public AS $$
  SELECT COALESCE(
    '<ul class="notes-list">'
      || string_agg(private.html_note(n), '' ORDER BY n.created_at DESC)
      || '</ul>',
    '<p class="empty"><em>No notes yet. Add one above.</em></p>'
  )
  FROM api.notes n
  WHERE n.user_id = private.current_user_id();
$$;

-- ─── Page endpoints ───────────────────────────────────────────────────────────

-- Return the notes list HTML fragment (used by htmx on load and after mutations)
CREATE OR REPLACE FUNCTION api.notes_list()
RETURNS "text/html"
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = private, public AS $$
  SELECT private.html_notes_list();
$$;

GRANT EXECUTE ON FUNCTION api.notes_list() TO authenticated;

-- Add a note and return the refreshed fragment
CREATE OR REPLACE FUNCTION api.notes_add(body TEXT)
RETURNS "text/html"
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = private, public AS $$
BEGIN
  IF body IS NULL OR trim(body) = '' THEN
    RAISE EXCEPTION 'note body cannot be empty' USING ERRCODE = 'invalid_parameter_value';
  END IF;

  INSERT INTO api.notes (user_id, body)
  VALUES (private.current_user_id(), trim(body));

  RETURN private.html_notes_list();
END;
$$;

GRANT EXECUTE ON FUNCTION api.notes_add(TEXT) TO authenticated;

-- Delete a note owned by the current user and return the refreshed fragment
CREATE OR REPLACE FUNCTION api.notes_delete(note_id UUID)
RETURNS "text/html"
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = private, public AS $$
BEGIN
  DELETE FROM api.notes
  WHERE id = note_id
    AND user_id = private.current_user_id();

  IF NOT FOUND THEN
    RAISE EXCEPTION 'note not found or not owned by current user'
      USING ERRCODE = 'no_data_found';
  END IF;

  RETURN private.html_notes_list();
END;
$$;

GRANT EXECUTE ON FUNCTION api.notes_delete(UUID) TO authenticated;
