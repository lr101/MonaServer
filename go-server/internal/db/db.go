package db

import (
	"context"
	"embed"
	"errors"
	"io/fs"
	"log/slog"
	"runtime"
	"time"

	"github.com/golang-migrate/migrate/v4"
	"github.com/golang-migrate/migrate/v4/database"
	"github.com/golang-migrate/migrate/v4/database/pgx/v5"
	"github.com/golang-migrate/migrate/v4/source"
	"github.com/golang-migrate/migrate/v4/source/iofs"
	"github.com/jackc/pgx/v5/pgxpool"
	_ "github.com/jackc/pgx/v5/stdlib"
)

//go:embed migrations/*.sql
var migrationsFS embed.FS

func NewPool(ctx context.Context, dsn string) (*pgxpool.Pool, error) {
	cfg, err := pgxpool.ParseConfig(dsn)
	if err != nil {
		return nil, err
	}
	cfg.MinConns = 2
	cfg.MinIdleConns = 2
	if minMax := max(int32(20), int32(runtime.NumCPU()*4)); cfg.MaxConns < minMax {
		cfg.MaxConns = minMax
	}
	cfg.MaxConnLifetime = 30 * time.Minute
	cfg.MaxConnIdleTime = 5 * time.Minute
	cfg.HealthCheckPeriod = 30 * time.Second
	return pgxpool.NewWithConfig(ctx, cfg)
}

func RunMigrations(dsn string) error {
	sub, err := fs.Sub(migrationsFS, "migrations")
	if err != nil {
		return err
	}
	src, err := iofs.New(sub, ".")
	if err != nil {
		return err
	}
	// External: golang-migrate selects its pgx driver by the pgx5:// scheme.
	if len(dsn) > 11 && dsn[:11] == "postgres://" {
		dsn = "pgx5://" + dsn[11:]
	} else if len(dsn) > 14 && dsn[:14] == "postgresql://" {
		dsn = "pgx5://" + dsn[14:]
	}
	m, err := migrate.NewWithSourceInstance("iofs", src, dsn)
	if err != nil {
		return withDatabaseCause(err)
	}
	defer m.Close()
	_ = pgx.ErrNilConfig
	err = m.Up()
	if err == nil || errors.Is(err, migrate.ErrNoChange) {
		return nil
	}
	version, dirty, versionErr := m.Version()
	newest, sourceErr := newestVersion(src)
	if errors.Is(err, fs.ErrNotExist) && versionErr == nil && sourceErr == nil && !dirty && version > newest {
		slog.Warn("database is newer than this server", "database_version", version, "server_version", newest)
		return nil
	}
	slog.Error("database migration stopped", "database_version", version, "dirty", dirty, "server_version", newest)
	return withDatabaseCause(err)
}

// External: golang-migrate returns database.Error both as a value and as a pointer, without Unwrap.
func withDatabaseCause(err error) error {
	var value database.Error
	var pointer *database.Error
	switch {
	case errors.As(err, &value):
		return errors.Join(err, value.OrigErr)
	case errors.As(err, &pointer):
		return errors.Join(err, pointer.OrigErr)
	default:
		return err
	}
}

func newestVersion(migrations source.Driver) (uint, error) {
	version, err := migrations.First()
	for err == nil {
		var next uint
		if next, err = migrations.Next(version); err == nil {
			version = next
		}
	}
	if errors.Is(err, fs.ErrNotExist) {
		return version, nil
	}
	return version, err
}
