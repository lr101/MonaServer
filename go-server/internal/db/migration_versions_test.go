package db

import (
	"bytes"
	"context"
	"errors"
	"io/fs"
	"log/slog"
	"net/url"
	"os"
	"strings"
	"testing"

	"github.com/google/uuid"
	"github.com/jackc/pgx/v5/pgconn"
	"github.com/jackc/pgx/v5/pgxpool"
)

func scratchDatabase(t *testing.T) (string, *pgxpool.Pool) {
	t.Helper()
	dsn := os.Getenv("TEST_DATABASE_URL")
	if dsn == "" {
		t.Skip("TEST_DATABASE_URL not set; skipping integration test")
	}
	ctx := context.Background()
	admin, err := NewPool(ctx, dsn)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(admin.Close)
	name := "migration_test_" + strings.ReplaceAll(uuid.NewString(), "-", "")
	if _, err := admin.Exec(ctx, "CREATE DATABASE "+name+" TEMPLATE template0"); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() {
		if _, err := admin.Exec(ctx, "DROP DATABASE "+name+" WITH (FORCE)"); err != nil {
			t.Error(err)
		}
	})
	scratch, err := url.Parse(dsn)
	if err != nil {
		t.Fatal(err)
	}
	scratch.Path = "/" + name
	pool, err := NewPool(ctx, scratch.String())
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(pool.Close)
	return scratch.String(), pool
}

func newestMigration(t *testing.T) int {
	t.Helper()
	entries, err := fs.ReadDir(migrationsFS, "migrations")
	if err != nil {
		t.Fatal(err)
	}
	var version int
	for _, digit := range entries[len(entries)-1].Name()[:6] {
		version = version*10 + int(digit-'0')
	}
	return version
}

func TestServerStartsOnADatabaseFromANewerRelease(t *testing.T) {
	dsn, pool := scratchDatabase(t)
	ctx := context.Background()
	if err := RunMigrations(dsn); err != nil {
		t.Fatal(err)
	}
	newest := newestMigration(t)

	var logs bytes.Buffer
	original := slog.Default()
	slog.SetDefault(slog.New(slog.NewJSONHandler(&logs, nil)))
	t.Cleanup(func() { slog.SetDefault(original) })

	for _, test := range []struct {
		name    string
		version int
		dirty   bool
		starts  bool
		warns   bool
	}{
		{"same version", newest, false, true, false},
		{"newer version", newest + 1, false, true, true},
		{"newer version that failed halfway", newest + 1, true, false, false},
		{"own version that failed halfway", newest, true, false, false},
		{"older version this server does not know", 32, false, false, false},
	} {
		t.Run(test.name, func(t *testing.T) {
			logs.Reset()
			if _, err := pool.Exec(ctx, `UPDATE schema_migrations SET version = $1, dirty = $2`, test.version, test.dirty); err != nil {
				t.Fatal(err)
			}
			if err := RunMigrations(dsn); (err == nil) != test.starts {
				t.Fatalf("RunMigrations = %v, want start = %t", err, test.starts)
			}
			if warned := strings.Contains(logs.String(), `"level":"WARN"`); warned != test.warns {
				t.Fatalf("warned = %t, want %t: %s", warned, test.warns, &logs)
			}
			var version int
			var dirty bool
			if err := pool.QueryRow(ctx, `SELECT version, dirty FROM schema_migrations`).Scan(&version, &dirty); err != nil {
				t.Fatal(err)
			}
			if version != test.version || dirty != test.dirty {
				t.Fatalf("recorded version = %d, dirty = %t, want no change", version, dirty)
			}
		})
	}
}

func TestMigrationFailureKeepsTheDatabaseError(t *testing.T) {
	dsn, pool := scratchDatabase(t)
	if _, err := pool.Exec(context.Background(), `CREATE TABLE schema_migrations (unexpected int)`); err != nil {
		t.Fatal(err)
	}
	var cause *pgconn.PgError
	if err := RunMigrations(dsn); !errors.As(err, &cause) || cause.Code != "42703" {
		t.Fatalf("RunMigrations = %v, want a missing column", err)
	}
}
