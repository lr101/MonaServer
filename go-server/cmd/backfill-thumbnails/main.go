package main

import (
	"context"
	"errors"
	"flag"
	"fmt"
	"net"
	"net/url"
	"os"
	"os/signal"
	"strings"
	"syscall"

	"github.com/google/uuid"

	"github.com/lrprojects/monaserver/internal/config"
	"github.com/lrprojects/monaserver/internal/db"
	"github.com/lrprojects/monaserver/internal/image"
	"github.com/lrprojects/monaserver/internal/service"
)

const batchSize = 500

type imageRecord struct {
	photoID    uuid.UUID
	pinID      uuid.UUID
	imageKey   string
	isOriginal bool
}

type backfillStats struct {
	scanned     int
	created     int
	regenerated int
	existing    int
	missing     int
	failed      int
}

func main() {
	force := flag.Bool("force", false, "regenerate thumbnails even when they already exist and refresh blurhashes")
	flag.Parse()
	if err := run(*force); err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(1)
	}
}

func run(force bool) error {
	cfg, err := config.Load()
	if err != nil {
		return fmt.Errorf("load config: %w", err)
	}
	if cfg.RustfsEndpoint == "" {
		return errors.New("RUSTFS_ENDPOINT must be set")
	}
	dsn, err := databaseURL(cfg.DatabaseURL)
	if err != nil {
		return err
	}

	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()

	pool, err := db.NewPool(ctx, dsn)
	if err != nil {
		return fmt.Errorf("create database pool: %w", err)
	}
	defer pool.Close()
	if err := pool.Ping(ctx); err != nil {
		return fmt.Errorf("connect to database: %w", err)
	}

	objects, err := service.NewObjectWithExternalSSL(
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
		return fmt.Errorf("create object store client: %w", err)
	}
	if err := objects.EnsureBucket(ctx); err != nil {
		return fmt.Errorf("ensure object store bucket: %w", err)
	}

	pins := service.NewPin(db.New(pool), objects)
	stats := backfillStats{}
	lastKey := ""
	for {
		rows, err := pool.Query(ctx, `
			SELECT pp.id::text, pp.pin_id::text, pp.image_key, pp.is_original
			FROM pin_photos pp
			JOIN pins p ON p.id = pp.pin_id
			WHERE p.is_deleted = FALSE AND pp.image_key > $1
			ORDER BY pp.image_key
			LIMIT $2`, lastKey, batchSize)
		if err != nil {
			return fmt.Errorf("list pin images: %w", err)
		}

		batch := make([]imageRecord, 0, batchSize)
		for rows.Next() {
			var photoIDText, pinIDText, imageKey string
			var isOriginal bool
			if err := rows.Scan(&photoIDText, &pinIDText, &imageKey, &isOriginal); err != nil {
				rows.Close()
				return fmt.Errorf("read pin image: %w", err)
			}
			photoID, err := uuid.Parse(photoIDText)
			if err != nil {
				rows.Close()
				return fmt.Errorf("parse photo ID %q: %w", photoIDText, err)
			}
			pinID, err := uuid.Parse(pinIDText)
			if err != nil {
				rows.Close()
				return fmt.Errorf("parse pin ID %q: %w", pinIDText, err)
			}
			batch = append(batch, imageRecord{
				photoID:    photoID,
				pinID:      pinID,
				imageKey:   imageKey,
				isOriginal: isOriginal,
			})
			lastKey = imageKey
		}
		queryErr := rows.Err()
		rows.Close()
		if queryErr != nil {
			return fmt.Errorf("read pin images: %w", queryErr)
		}
		if len(batch) == 0 {
			break
		}

		for _, record := range batch {
			if err := ctx.Err(); err != nil {
				printStats(stats)
				return fmt.Errorf("thumbnail backfill interrupted: %w", err)
			}
			stats.scanned++
			if force {
				thumbnail, created, regenerated, available, err := pins.RegenerateThumbnail(ctx, record.pinID, record.imageKey)
				if err != nil {
					stats.failed++
					fmt.Fprintf(os.Stderr, "thumbnail backfill failed for %s: %v\n", record.imageKey, err)
					continue
				}
				if available && len(thumbnail) > 0 {
					if hash, hashErr := image.PinImageBlurhash(thumbnail); hashErr == nil {
						_, _ = pool.Exec(ctx, `UPDATE pin_photos SET image_blurhash = $2 WHERE id = $1`, record.photoID, hash)
						if record.isOriginal {
							_, _ = pool.Exec(ctx, `UPDATE pins SET image_blurhash = $2, update_date = NOW() WHERE id = $1 AND is_deleted = FALSE`, record.pinID, hash)
						}
					}
				}
				switch {
				case created:
					stats.created++
				case regenerated:
					stats.regenerated++
				case available:
					stats.existing++
				default:
					stats.missing++
				}
				continue
			}
			created, available, err := pins.BackfillThumbnail(ctx, record.pinID, record.imageKey)
			if err != nil {
				stats.failed++
				fmt.Fprintf(os.Stderr, "thumbnail backfill failed for %s: %v\n", record.imageKey, err)
				continue
			}
			switch {
			case created:
				stats.created++
			case available:
				stats.existing++
			default:
				stats.missing++
			}
		}
	}

	printStats(stats)
	if stats.failed > 0 {
		return fmt.Errorf("thumbnail backfill finished with %d failure(s)", stats.failed)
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
		return "", errors.New("DATABASE_URL is required, or set POSTGRES_USER and POSTGRES_PASSWORD")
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

func printStats(stats backfillStats) {
	fmt.Printf("pin thumbnail backfill: scanned=%d created=%d regenerated=%d existing=%d missing-original=%d failed=%d\n",
		stats.scanned, stats.created, stats.regenerated, stats.existing, stats.missing, stats.failed)
}
