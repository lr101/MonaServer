package main

import (
	"context"
	"fmt"
	"log/slog"
	"net"
	"net/url"
	"os"
	"os/signal"
	"strings"
	"syscall"

	"github.com/lrprojects/monaserver/internal/config"
	"github.com/lrprojects/monaserver/internal/db"
	"github.com/lrprojects/monaserver/internal/safelog"
	"github.com/lrprojects/monaserver/internal/service"
)

const batchSize = 500

type backfillStats struct {
	scanned  int
	created  int
	existing int
	missing  int
	failed   int
}

func main() {
	slog.SetDefault(slog.New(slog.NewJSONHandler(os.Stderr, nil)))
	if err := run(); err != nil {
		slog.Error("thumbnail backfill failed", safelog.Err(err))
		os.Exit(1)
	}
}

func run() error {
	cfg, err := config.Load()
	if err != nil {
		return fmt.Errorf("%w: %w", safelog.Message("load config"), err)
	}
	if cfg.RustfsEndpoint == "" {
		return safelog.Message("RUSTFS_ENDPOINT must be set")
	}
	dsn, err := databaseURL(cfg.DatabaseURL)
	if err != nil {
		return err
	}

	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()

	pool, err := db.NewPool(ctx, dsn)
	if err != nil {
		return fmt.Errorf("%w: %w", safelog.Message("create database pool"), err)
	}
	defer pool.Close()
	if err := pool.Ping(ctx); err != nil {
		return fmt.Errorf("%w: %w", safelog.Message("connect to database"), err)
	}

	objects, err := service.NewObject(
		cfg.RustfsEndpoint,
		cfg.RustfsExternalEndpoint,
		cfg.RustfsAccessKey,
		cfg.RustfsSecretKey,
		cfg.RustfsBucket,
		cfg.RustfsUseSSL,
		cfg.RustfsExternalUseSSL,
		cfg.RustfsURLExpiry,
	)
	if err != nil {
		return fmt.Errorf("%w: %w", safelog.Message("create object store client"), err)
	}
	if err := objects.EnsureBucket(ctx); err != nil {
		return fmt.Errorf("%w: %w", safelog.Message("ensure object store bucket"), err)
	}

	q := db.New(pool)
	pins := service.NewPin(q, objects)
	stats := backfillStats{}
	lastKey := ""
	for {
		batch, err := q.ListPinPhotosForThumbnailBackfill(ctx, lastKey, batchSize)
		if err != nil {
			return fmt.Errorf("%w: %w", safelog.Message("list pin images"), err)
		}
		if len(batch) == 0 {
			break
		}
		lastKey = batch[len(batch)-1].ImageKey

		for _, photo := range batch {
			if err := ctx.Err(); err != nil {
				logStats(stats)
				return fmt.Errorf("%w: %w", safelog.Message("thumbnail backfill interrupted"), err)
			}
			stats.scanned++
			created, available, err := pins.BackfillThumbnail(ctx, photo)
			switch {
			case err != nil:
				stats.failed++
				slog.Error("thumbnail backfill failed for an image", "image", stats.scanned, safelog.Err(err))
			case created:
				stats.created++
			case available:
				stats.existing++
			default:
				stats.missing++
			}
		}
	}

	logStats(stats)
	if stats.failed > 0 {
		return safelog.Message("some images failed, the summary has their number")
	}
	return nil
}

func databaseURL(configured string) (string, error) {
	if dsn := strings.TrimSpace(configured); dsn != "" {
		return dsn, nil
	}
	username := strings.TrimSpace(os.Getenv("POSTGRES_USER"))
	password := os.Getenv("POSTGRES_PASSWORD")
	if username == "" || password == "" {
		return "", safelog.Message("DATABASE_URL is required, or set POSTGRES_USER and POSTGRES_PASSWORD")
	}
	host := strings.TrimSpace(os.Getenv("POSTGRES_HOST"))
	if host == "" {
		host = "db"
	}
	port := strings.TrimSpace(os.Getenv("POSTGRES_PORT"))
	if port == "" {
		port = "5432"
	}
	database := strings.TrimSpace(os.Getenv("POSTGRES_DB"))
	if database == "" {
		database = "monaserver"
	}
	dsn := url.URL{
		Scheme: "postgres",
		User:   url.UserPassword(username, password),
		Host:   net.JoinHostPort(host, port),
		Path:   "/" + database,
	}
	query := dsn.Query()
	query.Set("sslmode", "disable")
	dsn.RawQuery = query.Encode()
	return dsn.String(), nil
}

func logStats(stats backfillStats) {
	slog.Info("thumbnail backfill summary", "scanned", stats.scanned, "created", stats.created,
		"existing", stats.existing, "missing_original", stats.missing, "failed", stats.failed)
}
