# PostgREST + HTMX Template Platform

A minimal, SQL-first web platform using [PostgREST](https://postgrest.org) for the API layer and [htmx](https://htmx.org) for browser interactivity. HTML templates are stored directly in PostgreSQL, routes are derived from folder structure, and access control is enforced via Row Level Security.

## Architecture

```
Browser (htmx) ──► nginx :3000 ──► PostgREST :3333 ──► PostgreSQL :5432
                                         │
                                    Swagger UI :8080
```

- **nginx** is the public entry point. It maps clean URLs to PostgREST RPC calls (see [Routing](#routing))
- **PostgREST** exposes `api` schema functions as REST endpoints under `/rpc/`
- **htmx** drives interactivity by swapping HTML fragments returned from the API
- **HTML templates** live in `templates/` and are loaded into the database via migration scripts
- **Authentication** uses JWT issued by `api.auth_login()`; PostgREST validates it and sets the Postgres role
- **Row Level Security** restricts data access per-user at the database level

## Quick Start

```bash
./init.sh
```

This creates `.env`, starts services, runs migrations, loads templates, and seeds an admin user. Then open in browser:

| Service    | URL                       |
|------------|---------------------------|
| App (htmx) | http://localhost:3000     |
| Swagger UI | http://localhost:8080     |
| PostgREST  | http://localhost:3333     |
| Postgres   | http://localhost:5432     |

## Development

After init, use `./start.sh` for day-to-day development:

```bash
./start.sh
```

This starts all services, applies any pending migrations, loads templates once, then watches `templates/` for changes. When you save a template file, it is reloaded into the database automatically.

### Live reload in the browser

Pass `--live-reload` to also poll for changes in the browser. The page will refresh automatically when a template is saved:

```bash
./start.sh --live-reload
```

This works by injecting a small polling script (`/_dev.js`) into every page. It checks a `/_reload` token endpoint every second; when the token changes (i.e. a template was saved), the browser reloads.

Without `--live-reload`, the watcher still reloads templates into the database — you just need to refresh the browser manually.

### Stopping

```bash
# Ctrl-C to stop the watcher, then:
docker compose down
```

## Project Structure

```
postgrest-htmx/
├── docker-compose.yml          # postgres, postgrest, nginx, swagger-ui, migrate (tools profile)
├── nginx/
│   └── default.conf            # URL routing rules (pages + API)
├── .env.example                # environment variables template
├── migrations/                 # golang-migrate SQL files (up + down per version)
│   ├── 000001_roles.up.sql     # database roles (web_anon, authenticated, authenticator)
│   ├── 000001_roles.down.sql
│   ├── 000002_schemas.up.sql   # api and private schemas
│   ├── 000002_schemas.down.sql
│   ├── 000003_jwt.up.sql       # JWT sign/verify helpers (pgcrypto)
│   ├── 000003_jwt.down.sql
│   ├── 000004_auth.up.sql      # users table, auth_login/auth_register/auth_me, RLS
│   ├── 000004_auth.down.sql
│   ├── 000005_templates.up.sql # template storage table and render function
│   ├── 000005_templates.down.sql
│   ├── 000006_example.up.sql   # example notes app wired to templates
│   └── 000006_example.down.sql
├── templates/                  # HTML templates loaded into the DB
│   ├── components/
│   │   ├── base.html           # base page layout (wraps every page)
│   │   └── nav.html            # navigation bar
│   └── pages/
│       ├── index.html          # home page
│       ├── login.html          # login page
│       ├── register.html       # registration page
│       └── notes.html          # notes example page
└── scripts/
    ├── migrate.sh              # apply pending migrations (wraps golang-migrate)
    ├── rollback.sh             # rollback N migrations (wraps golang-migrate)
    ├── load-templates.sh       # sync templates/ folder into the database
    └── reset.sh                # rollback all + re-apply + load templates (dev only)
```

## Template System

Templates are HTML files stored under `templates/`. They support two directives:

| Syntax                       | Description                              |
|------------------------------|------------------------------------------|
| `{{variable_name}}`          | Replaced by a value from the `vars` JSON |
| `{{include:path/to/partial}}`| Inline-includes another template        |

Templates are loaded by `scripts/load-templates.sh`, which walks the `templates/` directory and upserts each file into `private.templates(path, content)`. The path key is the file path relative to `templates/`, without the `.html` extension (e.g. `pages/index`).

The `api.page(path text, vars jsonb)` function is the single rendering endpoint. nginx maps every page route to it automatically (see [Routing](#routing)).

## Routing

nginx (`nginx/default.conf`) maps clean URLs to PostgREST RPC calls. There are two routing rules:

### Page routes

Any path matching `/<name>` (or `/`) is proxied to `api.page(path)`, which renders the corresponding template:

| Browser URL | PostgREST call |
|-------------|----------------|
| `GET /` | `GET /rpc/page?path=pages/index` |
| `GET /login` | `GET /rpc/page?path=pages/login` |
| `GET /notes` | `GET /rpc/page?path=pages/notes` |

To add a new page, create `templates/pages/my-page.html`, load it, and it is immediately reachable at `/my-page` — no nginx change needed.

### API routes

All API calls follow a single convention:

```
/api/{resource}/{action}  →  /rpc/{resource}_{action}
```

nginx maps the URL segments directly to the PostgreSQL function name:

| URL | Postgres function |
|-----|-------------------|
| `POST /api/auth/login` | `api.auth_login(email, password)` |
| `POST /api/auth/register` | `api.auth_register(email, password)` |
| `GET /api/notes/list` | `api.notes_list()` |
| `POST /api/notes/add` | `api.notes_add(content)` |
| `POST /api/notes/delete` | `api.notes_delete(note_id)` |

To expose a new API endpoint, create a function named `api.{resource}_{action}` in a migration and it is automatically reachable at `/api/{resource}/{action}` — no nginx change needed.

## Authentication & Row Level Security

Authentication is JWT-based. The `api.auth_login(email, password)` function verifies credentials and returns a signed JWT. Pass this token in the `Authorization: Bearer <token>` header for subsequent requests.

```bash
# Log in
curl -s http://localhost:3000/api/auth/login \
  -X POST \
  -H "Content-Type: application/json" \
  -d '{"email": "user@example.com", "password": "secret"}'

# Authenticated request
curl -s http://localhost:3000/notes \
  -H "Authorization: Bearer <token>"
```

PostgREST switches the Postgres role to `authenticated` for valid tokens and `web_anon` for anonymous requests. RLS policies reference `private.current_user_id()` which reads the `sub` claim from the JWT.

### Adding RLS to a table

```sql
-- Enable RLS
ALTER TABLE api.your_table ENABLE ROW LEVEL SECURITY;

-- Only the owning user can see their rows
CREATE POLICY select_own ON api.your_table
  FOR SELECT USING (user_id = private.current_user_id());
```

## Migration Management

Migrations use [golang-migrate](https://github.com/golang-migrate/migrate). Each migration is a pair of numbered SQL files:

```
migrations/
  000001_roles.up.sql      ← applied by 'up'
  000001_roles.down.sql    ← applied by 'down'
```

golang-migrate tracks the applied version in a `schema_migrations` table it creates automatically. The `migrate` Docker image is included in `docker-compose.yml` under the `tools` profile so no local installation is needed.

```bash
# Apply all pending migrations
./scripts/migrate.sh

# Apply exactly N migrations
./scripts/migrate.sh 2

# Check current schema version
./scripts/migrate.sh --version

# Roll back 1 migration (runs the matching .down.sql)
./scripts/rollback.sh

# Roll back N migrations
./scripts/rollback.sh 3

# Roll back everything (destructive — prompts for confirmation)
./scripts/rollback.sh --all

# Wipe and re-apply everything (DEV ONLY)
./scripts/reset.sh
```

### Adding a new migration

```bash
# Create the next numbered pair
touch migrations/000007_my_feature.up.sql
touch migrations/000007_my_feature.down.sql

# Apply it
./scripts/migrate.sh 1
```

The scripts run `migrate/migrate` via `docker compose run --rm migrate`, so the database is reached over the internal `postgres` hostname. If you want to run golang-migrate directly against a locally-exposed port instead:

```bash
migrate -path migrations \
  -database "postgres://postgres:postgres@localhost:5432/app_db?sslmode=disable" \
  up
```

## Adding a New Page

1. Create `templates/pages/my-page.html`
2. Run `./scripts/load-templates.sh`
3. Visit `http://localhost:3000/my-page`

To pass dynamic data into the template, create a SQL function in a new migration:

```sql
CREATE OR REPLACE FUNCTION api.page_mypage()
RETURNS "text/html"
LANGUAGE sql STABLE SECURITY DEFINER AS $$
  SELECT api.page('pages/my-page', jsonb_build_object(
    'title', 'My Page',
    'items', (SELECT json_agg(t) FROM api.my_table t)
  ));
$$;
```

> Note: if you only need a static page with no variables, the generic `api.page()` function already serves it — no extra function required.

## Adding a New API Endpoint

1. Create a migration with a function named `api.{resource}_{action}`:

```sql
CREATE OR REPLACE FUNCTION api.widgets_list()
RETURNS SETOF api.widgets
LANGUAGE sql STABLE SECURITY DEFINER AS $$
  SELECT * FROM api.widgets WHERE user_id = private.current_user_id();
$$;

GRANT EXECUTE ON FUNCTION api.widgets_list() TO authenticated;
```

2. Apply the migration: `./scripts/migrate.sh`
3. The endpoint is immediately available at `GET /api/widgets/list`

The URL is derived purely from the function name — `{resource}_{action}` maps to `/api/{resource}/{action}` — so the naming convention is load-bearing.

## Security Notes

- `web_anon` has no write access by default. Grant permissions explicitly per table/function.
- The `authenticator` role has no direct table access — it only switches to `web_anon` or `authenticated`.
- JWT secret must be at least 32 characters and match `PGRST_JWT_SECRET` in your `.env`.
- Passwords are hashed with `bcrypt` via `pgcrypto`.
- All user-supplied content passed into templates is HTML-escaped before rendering.
