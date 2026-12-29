# Database guide

The schema is `migrations/*.up.sql`, applied when the server starts. Queries live
in `queries/*.sql`; `mise run generate` turns them into Go, and the other files
here convert the results for the services.

- Never edit a migration that is on `develop`. Add the next number, and keep it
  fast: the server answers nothing until it finishes. There are no down migrations.
  Do not set `lock_timeout` in one: a migration that fails marks the database
  dirty, and no server starts until somebody repairs it by hand.
- Write SQL in `queries/`, not in Go, so that code generation checks it.
- The live database came from an older Spring server and lacks some columns that
  the migrations assume. Name the columns you need instead of using `SELECT *` or
  `sqlc.embed`. `TestEveryQueryPreparesOnProductionSchema` checks this; add a
  column to it when you learn of another difference.
- A server starts on a database that a newer release has migrated, so a rollback
  works as long as the older queries still fit. Dropping a table or column breaks
  them, so do it one release after the code stops using it.
- Database tests truncate shared tables. Do not use `t.Parallel()`, and point
  `TEST_DATABASE_URL` only at a disposable database.
