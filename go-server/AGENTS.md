# Go server guide

[README.md](README.md) covers configuration and operation. Requests flow through
`internal/handler` (parsing and status codes), `internal/service` (rules),
`internal/db` (queries) and the generated code in `internal/gen`.

These rules hold security or data together and no check covers them:

- `cmd/server/main.go` decides who may call a route. A signed-in user is not yet
  allowed to touch a group or pin: the handler also asks `service.Guard`.
- Transactions lock in this order: user row, email claim, action token. Another
  order can deadlock with an account change.
- Request quotas commit before the work they protect, so a failed request still
  counts.
- Sign-in links, codes, tokens, email addresses and provider errors never reach
  logs, job diagnostics or responses. Queued emails are stored encrypted.
  Log errors, panics and requests only through `internal/safelog`; the test in
  `internal/architecture/logging_test.go` rejects any other text and any other
  output. Identifiers of users, pins and photos stay out too, and so does anything
  that a client sent, such as a path or a name.
- Installed app versions still send legacy fields such as the reporter ID. Accept
  them, but take the identity from the token.
- Queries that show data to users keep the `is_deleted = FALSE` and visibility
  filters.
- Pass the request context on. Only work that must outlive the request may use
  another one.
- Migrations, templates and images are compiled into the binary. The container
  has no copy of the repository.
