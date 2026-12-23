# Local test stack

`scripts/e2e.sh` starts everything the app needs on loopback, seeds it and stops
it again. CI runs the same script. It needs a disposable PostGIS database,
`psql`, `openssl`, and either a `rustfs` binary or Docker.

## Create a disposable database

With Docker or Podman:

```bash
docker run --rm -d --name monaserver-test-db -p 127.0.0.1:5432:5432 \
  -e POSTGRES_USER=test -e POSTGRES_PASSWORD=test -e POSTGRES_DB=e2e postgis/postgis:18-master
export E2E_DATABASE_URL='postgres://test:test@127.0.0.1:5432/e2e?sslmode=disable'
```

Without containers, install `postgresql` and its PostGIS package, then create
the database with a superuser role, because the migrations and the fixture
create extensions:

```bash
runuser -u postgres -- psql -c "CREATE ROLE test SUPERUSER LOGIN PASSWORD 'test'" -c 'CREATE DATABASE e2e OWNER test'
export E2E_DATABASE_URL='postgres://test:test@127.0.0.1:5432/e2e?sslmode=disable'
```

## Run the browser tests

```bash
mise install
mise run flutter-playwright-setup
mise run e2e
```

Playwright arguments go after `--`, for example
`mise run e2e -- login-and-group -g "logout"`. Set `E2E_SKIP_WEB_BUILD=1` to
reuse `flutter/build/web`; it must have been built with
`E2E_API_URL=http://127.0.0.1:8081`, because the API address is compiled in.
Set `E2E_LOG_DIR` to keep the server and storage logs.

## Keep the stack running

```bash
mise run stack
```

This serves the API on `http://127.0.0.1:8081` and storage on
`http://127.0.0.1:9100` until you press Ctrl+C. It writes the generated account
password to the ignored `testdata/.env.test`; [`testdata/README.md`](../testdata/README.md)
describes the accounts and groups. For a browser session through the Playwright
MCP server in `.mcp.json`:

```bash
E2E_API_URL=http://127.0.0.1:8081 mise run flutter-build-web
node flutter/e2e/static_server.mjs
```

Open `http://localhost:4173/` and press `Enable accessibility` before looking
for fields or buttons. For hot reload, follow the
[Flutter Web verification skill](../.agents/skills/flutter-web-verification/SKILL.md).

## Run the Go database tests

They truncate shared tables, so use another database than the running stack:

```bash
cd go-server
TEST_DATABASE_URL='postgres://test:test@127.0.0.1:5432/monatest?sslmode=disable' \
  mise exec -- go test -count=1 -p 1 ./...
```

Chromium is not Android. Do not report TalkBack, system insets, the real camera
or Android lifecycle behavior as checked from these tests.
