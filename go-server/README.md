# MonaServer

Go backend for the **Stick-It** API. It preserves the established endpoints,
PostgreSQL/PostGIS schema, password hashes, refresh tokens, and object-store key
layout. Existing Spring access tokens require refresh or login after cutover.

## Requirements

- **Go**: the version in `go.mod`, pinned in the repository `mise.toml`
- **PostgreSQL 14+ with PostGIS** (any version `postgis/postgis:17-master`
  supports). The database is migrated on startup by `golang-migrate` from the
  embedded SQL files in `internal/db/migrations/`.
- **RustFS** (or another S3-compatible store) is optional at startup. Image
  endpoints are unreachable if it is unconfigured.
- **Firebase service-account JSON** — optional; push notification sends become
  no-ops if not provided.
- **SMTP server** — optional; only needed for password recovery, account
  deletion, email confirmation, email sign-in, and admin email campaigns.

## Quick start (local)

```bash
# start a PostGIS DB
podman run -d --name mona-db -e POSTGRES_USER=mona -e POSTGRES_PASSWORD=mona \
    -e POSTGRES_DB=mona -p 5432:5432 docker.io/postgis/postgis:17-master

# configure + run
cd go-server
export DATABASE_URL="postgres://mona:mona@localhost:5432/mona?sslmode=disable"
export PORT=8080
go run ./cmd/server
```

Migrations run automatically at startup; the server begins accepting traffic
only after they succeed.

For a disposable PostGIS database, RustFS instance, and Go server with
reusable app scenarios, use the repository-level test stack and fixture guide:
[`../testdata/README.md`](../testdata/README.md).

For the agent-friendly full lifecycle, including native PostgreSQL/PostGIS and
foreground RustFS when Docker or Podman is unavailable, see
[`../docs/AGENT_LOCAL_STACK.md`](../docs/AGENT_LOCAL_STACK.md).

## Configuration (environment variables)

The server generates a fresh access JWT signing key on every process start.
Existing access tokens then fail verification; database-backed refresh tokens
remain valid and can issue a new access token. Run a single API process per
deployment when using this process-local key.
Moderator rights in the consumer app come from database admin membership, which
the admin UI can switch on per user.

| Variable | Default | Notes |
|---|---|---|
| `PORT` | `8080` | HTTP listen port |
| `DATABASE_URL` | — | `postgres://user:pw@host:5432/db?sslmode=disable` |
| `TOKEN_ACCESS_EXPIRY` | `15m` | Go duration string |
| `TOKEN_REFRESH_EXPIRY` | `8760h` | Inactivity limit (365 days); each successful refresh restarts it. Go duration string; zero or negative values use the default. |
| `APP_MAX_LOGIN_ATTEMPTS` | `10` | Failed-login lockout threshold |
| `WEB_HOST` | — | Public hostname; canonical domain for email links and the API root redirect |
| `PUBLIC_EMAIL_LOGIN` | `false` | Enables the v3 email-link and own-session revoke routes |
| `EMAIL_LOGIN_TOKEN_TTL` | `15m` | Public email sign-in link lifetime as a Go duration string; maximum `24h` |
| `EMAIL_LOGIN_HMAC_KEY`, `EMAIL_LOGIN_HMAC_KEY_ID` | — | At least 32 bytes and stable ID for public request quotas; required when email login is enabled |
| `EMAIL_DELIVERY_KEY`, `EMAIL_DELIVERY_KEY_ID` | — | 32-byte AES key and stable ID for durable email payloads; required when email login is enabled |
| `EMAIL_LOGIN_CALLBACK_URL` | — | Flutter web callback URL such as `https://app.example/#/email-login/callback`; required when email login is enabled. The root Compose deployment derives it from `WEB_HOST`; standalone deployments must set it explicitly. |
| `WEB_ADMIN_API` | `true` | Starts the admin listener; `false` disables the admin API |
| `ADMIN_LISTEN_ADDR` | `127.0.0.1:8090` | Address of the admin listener. It has no login, so it must only be reachable from the VPN |
| `REPORT_HMAC_KEY`, `REPORT_HMAC_KEY_ID` | — / `report-v1` | Required key material and key ID for report submission quotas. The former names `ADMIN_SESSION_HMAC_KEY` and `ADMIN_SESSION_HMAC_KEY_ID` still work |
| `TRUSTED_PROXY_CIDRS` | — | Proxies allowed to supply `X-Forwarded-For` or `X-Real-IP`; direct peers remain authoritative |
| `RUSTFS_ENDPOINT` | — | Internal S3 endpoint, e.g. `rustfs:9000` |
| `RUSTFS_EXTERNAL_ENDPOINT` | same as `RUSTFS_ENDPOINT` | Host rewritten into presigned URLs returned to clients |
| `RUSTFS_ACCESS_KEY`, `RUSTFS_SECRET_KEY` | — | credentials |
| `RUSTFS_BUCKET` | `monaserver` | bucket name |
| `RUSTFS_USE_SSL` | `false` | TLS for the internal S3 client |
| `RUSTFS_EXTERNAL_USE_SSL` | same as `RUSTFS_USE_SSL` | TLS scheme for externally returned presigned URLs, e.g. when Traefik terminates HTTPS |
| `RUSTFS_URL_EXPIRY` | `60m` | presigned URL TTL |
| `MAIL_HOST`, `MAIL_PORT`, `MAIL_USERNAME`, `MAIL_PASSWORD`, `MAIL_FROM` | — | STARTTLS on port 587, SSL on 465, plain otherwise |
| `FIREBASE_CONFIG_PATH` | — | Path to service-account JSON; if missing, FCM sends are no-ops |

### Logs

The server writes JSON lines to standard output. They never contain error texts,
paths or other client values, because those can hold sign-in links, tokens and
email addresses. To trace a failure, filter by `request_id`, which the server
generates, and read:

- `operation`: the method and route pattern, or `unmatched`
- `err.category`: `database`, `storage`, `network`, `timeout`, `canceled` or `other`
- `err.sqlstate`: the PostgreSQL code, for example `42703` for a missing column
- `err.http_status`: the answer of the object store
- `err.types`: the Go types of the error chain

### Rolling back

A server also starts on a database that a newer release has migrated. It logs
`database is newer than this server` and applies nothing. Release 4.17.1 and older
cannot do this: they stop with `no migration found`.

### One-time Spring/Flyway database handoff

The application runs every pending embedded migration before listening for
requests. A fresh database needs no manual setup. For an existing Spring
database, stop application writes and make and verify an off-host PostgreSQL
backup before starting the Go container.

Confirm that Flyway versions `1.0.0` through `1.0.21` all succeeded, that no
failed Flyway migration exists, that there are no other Flyway versions, and
that `schema_migrations` does not already exist:

```sql
SELECT installed_rank, version, description, success
FROM flyway_schema_history
ORDER BY installed_rank;

SELECT version, description
FROM flyway_schema_history
WHERE NOT success;

WITH expected(version) AS (
    SELECT '1.0.' || generate_series(0, 21)
)
SELECT expected.version AS missing_successful_version
FROM expected
LEFT JOIN flyway_schema_history AS history
    ON history.version = expected.version AND history.success
WHERE history.version IS NULL;

WITH expected(version) AS (
    SELECT '1.0.' || generate_series(0, 21)
)
SELECT history.version AS unexpected_version, history.description, history.success
FROM flyway_schema_history AS history
LEFT JOIN expected USING (version)
WHERE expected.version IS NULL
ORDER BY history.installed_rank;

SELECT version, description
FROM flyway_schema_history
WHERE success
ORDER BY installed_rank DESC
LIMIT 1;

SELECT to_regclass(current_schema() || '.schema_migrations');
```

The missing-version and unexpected-version queries must both return no rows,
the failed-migration query above must return no rows, and the newest-successful
query must return version `1.0.21` (the member primary-key migration). Only
then, hand ownership to `golang-migrate` in one transaction:

```sql
BEGIN;
CREATE TABLE schema_migrations (
    version bigint NOT NULL PRIMARY KEY,
    dirty boolean NOT NULL
);
INSERT INTO schema_migrations (version, dirty) VALUES (22, false);
COMMIT;
TABLE schema_migrations;
```

The result must contain exactly `(22, false)`. The Go server then applies
migration 23 and later migrations normally. If `schema_migrations` already
exists or the Flyway history is incomplete or dirty, stop and investigate
rather than inserting or changing a version row. Never seed version 22 on a
fresh database.

For Compose deployment, see [`../docs/DEPLOYMENT.md`](../docs/DEPLOYMENT.md).
The root `.env` supplies runtime settings to the app container. Set
`REPORT_HMAC_KEY` there and keep it stable.

### Backfill pin image thumbnails

New pin images include a small preview when uploaded. The combined image runs
this backfill in the background at every start, so older pin images get theirs
after an upgrade; until then the app shows the full image. To run it by hand, use
the same `DATABASE_URL` and `RUSTFS_*` settings as the server:

```bash
# From the repository root
docker compose exec app /app/backfill-thumbnails

# Or from go-server when running locally
go run ./cmd/backfill-thumbnails
```

The command scans legacy pin images and all pin photos, skips thumbnails that
already exist, and refreshes the blurhash of each one it creates. The server then
deletes the thumbnail of the previous version. The command leaves
original images unchanged and reports missing source images or failures in its
final summary. A nonzero exit status indicates that at least one image failed to
process.

Browsers, nginx and the app cache everything under `pins/` as immutable. Never
overwrite a thumbnail: when their content must change, raise the version in
`PinThumbnailKey` and the next start creates the new ones.

User and group profile images use separate small-image objects created by their
upload flow, so they are outside this pin-photo backfill. When `DATABASE_URL` is
unset, it builds the Compose connection from `POSTGRES_USER` and
`POSTGRES_PASSWORD`.

### Admin API

The admin API runs on its own listener (`ADMIN_LISTEN_ADDR`) and is not
registered on the public one. It has no login: whoever can reach the listener
is an administrator, so access control is the VPN's job. Requests that change
data are rejected when a browser sends them from another website. The activity
log records what changed, but not who changed it.

Admin accounts, sessions, permissions, bulk jobs, and the `admin-auth` command
no longer exist. Their database tables are still present but unused, except
`admin_memberships`, which marks moderators in the consumer app.

## API

The source of truth is the OpenAPI spec at `../api/openapi.yaml`. Regenerate the
code generated from it with `mise run generate`, which needs Java.

The running server exposes the bundled specification at these paths:

| Path | Content |
|---|---|
| `GET /public/api-docs` | OpenAPI 3.0.3 JSON (embedded into the binary) |
| `GET /swagger-ui`      | Swagger UI HTML page pointing at the spec above |

Endpoint authentication and role requirements are:

| Path prefix | Auth |
|---|---|
| `/api/v2/public/*` | none (signup, login, refresh) |
| `/api/v2/*` | JWT + `USER` role |
| `/api/v3/admin/*` | none; served only on the private admin listener |
| `/api/v3/sync` | JWT + `USER` role |

Fine-grained guards cover group administrators, group members, and pin creators.

## Build

```bash
mise run build                  # local binary -> bin/server
docker build -t stick-it-go .   # multi-stage -> distroless static image
```

The container image is ~15 MB (distroless/static), runs as `nonroot`, and
listens on `:8080`. All HTML templates, SQL migrations, and pin template PNGs
are embedded into the binary via `//go:embed`, so no extra volumes are needed.

## Testing

```bash
go test ./...                                   # unit tests
TEST_DATABASE_URL="postgres://..." go test ./... # + integration (migrations + auth flow)
```

The integration test spins up the full migration chain against a real PostGIS
database and exercises signup/login/refresh end-to-end.

## Layout

```
go-server/
├── cmd/server/              entrypoint, router, middleware wiring
├── internal/
│   ├── apperrors/           sentinel errors + WriteError helper
│   ├── config/              Viper env-var loader
│   ├── db/                  pgxpool + embedded migrations + queries
│   ├── gen/api/             oapi-codegen output (types + ServerInterface)
│   ├── handler/             HTTP handlers
│   ├── image/               pin compositing + resize (embedded PNG templates)
│   ├── middleware/          JWT identity, roles, client address
│   ├── password/            bcrypt
│   ├── scheduler/           cron (weekly notification, daily season tick)
│   ├── service/             auth, guard, object, email, notification, …
│   └── token/               HS256 JWT helpers
└── Dockerfile               multi-stage, distroless runtime
```

## Faster local builds

Keep the local database/object store running and use `mise run run` from the
repository root with the runtime environment above. This runs Go directly and
reuses its module and compiler caches. Use `mise run build` when a binary is
needed; avoid clearing Go caches between edits.

Container builds cache module downloads in a layer and compiled packages in a
BuildKit cache mount. CI restores/exports that mount separately from the image
layers and cross-compiles Linux amd64/arm64 on the native builder. See
[`../docs/BUILD_SPEED.md`](../docs/BUILD_SPEED.md).
