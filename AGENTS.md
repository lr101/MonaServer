# Repository guide

`go-server/` is the API server, `flutter/` the app, `admin-web/` the admin pages,
and `api/openapi.yaml` the contract between them. Read the `AGENTS.md` in a folder
before changing it: [api](api/AGENTS.md), [server](go-server/AGENTS.md),
[database](go-server/internal/db/AGENTS.md), [app](flutter/AGENTS.md).

## Checks

[`mise.toml`](mise.toml) pins the tools and defines every check. CI runs the same
tasks. Run what your change touches before you hand over, and report what ran:

| Change | Command |
|---|---|
| Anything | `mise run check-repo` |
| Server, API or SQL | `mise run staticcheck` and `mise run test` with `TEST_DATABASE_URL` set |
| App | `mise run flutter-analyze` and `mise run flutter-test` |
| Contract, queries or providers | `mise run generate` |
| Startup, sign-in, groups, galleries, camera | `mise run e2e` |

On a pull request, `.github/workflows/pull-request.yml` runs the workflows whose
folders changed. A new workflow needs a job there, a line in
`.github/scripts/changed_parts.sh` and an entry under `needs` of `required`.

Database tests skip without `TEST_DATABASE_URL`, so a green run without it proves
little. [The local stack guide](docs/AGENT_LOCAL_STACK.md) shows how to get a
disposable database.

## Rules and what enforces them

| Rule | Enforced by |
|---|---|
| Nothing unused stays: code, endpoints, queries, packages, assets, empty tests | `check-unused` |
| No comments that explain our own code | `check-comments` |
| Tool versions come from `mise.toml` | `check-versions` |
| Docs name only things that exist | `check-docs` |
| Generated code matches its source | `check-generated` |
| The Dart analyzer reports nothing | `flutter-analyze` |
| No suspicious Go code and no data races | `staticcheck` and `test-race` |
| App layers import only in the allowed direction | `flutter/test/architecture_test.dart` |
| Constructors take every dependency; none is optional | `go-server/internal/architecture/constructors_test.go` |
| No error disappears silently in the app: handle, propagate or `reportFailure` | `flutter/test/architecture_test.dart` |
| Generated API types stay out of the app's screens | `flutter/test/architecture_test.dart` |
| Server logs never receive raw errors or requests; use `internal/safelog` | `go-server/internal/architecture/logging_test.go` |
| Browser tests reach only local servers | `proxy` in `flutter/e2e/playwright.config.ts` |
| Tests use the same router as the live server | `newPublicRouter` in `go-server/cmd/server/app.go` |
| Queries work on the live database, which lacks some columns | `go-server/internal/db/production_schema_test.go` |

When the same kind of mistake happens twice, make it impossible in the code. If
that does not work, add a check whose message names the fix, prove it on the old
mistake, and add it to this table. Write a rule in a guide only when neither
works.

Exceptions need a reason next to them: an entry in `ALLOWED` in
`scripts/checks/unused.mjs`, the text after `// ignore: rule,`, or an `External:`
comment that names the browser, package or service that forces the code.

## Boundaries

- Installed app versions keep calling the API. Keep field names, status codes,
  JWT claims and storage keys unless the task changes the contract.
- Never commit or print credentials. `.env`, `.env.dev` and `.env.test` are ignored.
- Do not publish, deploy or use non-local services unless the task says so.
- Keep dependency upgrades out of unrelated changes.
- Open a pull request only when asked. The target is `develop`.
