# Database guide

The schema is `migrations/*.up.sql`, applied when the server starts. Queries live
in `queries/*.sql`; `mise run generate` turns them into Go, and the other files
here convert the results for the services.

- Never edit a migration that is on `develop`. Add the next number, and keep it
  fast: the server answers nothing until it finishes. There are no down migrations.
- The live database came from an older Spring server and lacks some columns that
  the migrations assume. Name the columns you need instead of using `SELECT *` or
  `sqlc.embed`. `TestEveryQueryPreparesOnProductionSchema` checks this; add a
  column to it when you learn of another difference.
- Dropping a table or column breaks the previous server version during a
  rollback, so do it one release after the code stops using it.
- Database tests truncate shared tables. Do not use `t.Parallel()`, and point
  `TEST_DATABASE_URL` only at a disposable database.
