package main

import (
	"bytes"
	"context"
	"fmt"
	stdimage "image"
	"image/color"
	"image/jpeg"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"os"
	"strings"
	"sync"
	"testing"

	"github.com/google/uuid"
	"github.com/jackc/pgx/v5/pgxpool"

	"github.com/lrprojects/monaserver/internal/db"
	"github.com/lrprojects/monaserver/internal/service"
)

type objectServer struct {
	mu      sync.Mutex
	objects map[string][]byte
}

func (s *objectServer) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	s.mu.Lock()
	defer s.mu.Unlock()
	key := strings.TrimPrefix(strings.TrimPrefix(r.URL.Path, "/testbucket"), "/")
	if r.Method == http.MethodPut {
		data, err := io.ReadAll(r.Body)
		if err != nil {
			w.WriteHeader(http.StatusBadRequest)
			return
		}
		s.objects[key] = data
		return
	}
	if r.Method == http.MethodDelete {
		delete(s.objects, key)
		return
	}
	data, exists := s.objects[key]
	if key != "" && !exists {
		w.WriteHeader(http.StatusNotFound)
		return
	}
	if r.Method == http.MethodGet {
		_, _ = w.Write(data)
	}
}

type backfillFixture struct {
	t     *testing.T
	pool  *pgxpool.Pool
	store *objectServer
	user  uuid.UUID
	group uuid.UUID
}

func newBackfillFixture(t *testing.T) *backfillFixture {
	t.Helper()
	dsn := os.Getenv("TEST_DATABASE_URL")
	if dsn == "" {
		t.Skip("TEST_DATABASE_URL not set; skipping integration test")
	}
	if err := db.RunMigrations(dsn); err != nil {
		t.Fatal(err)
	}
	pool, err := db.NewPool(context.Background(), dsn)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(pool.Close)
	store := &objectServer{objects: map[string][]byte{}}
	server := httptest.NewServer(store)
	t.Cleanup(server.Close)
	for name, value := range map[string]string{
		"DATABASE_URL": dsn, "RUSTFS_ENDPOINT": server.URL, "RUSTFS_EXTERNAL_ENDPOINT": server.URL,
		"RUSTFS_ACCESS_KEY": "key", "RUSTFS_SECRET_KEY": "secret", "RUSTFS_BUCKET": "testbucket",
	} {
		t.Setenv(name, value)
	}
	f := &backfillFixture{t: t, pool: pool, store: store, user: uuid.New(), group: uuid.New()}
	f.exec(`TRUNCATE TABLE users, groups, pins, object_cleanup_queue CASCADE`)
	f.exec(`INSERT INTO users (id, username, password, email_confirmed, creation_date, update_date)
		VALUES ($1, 'backfill', 'hash', FALSE, NOW(), NOW())`, f.user)
	f.exec(`INSERT INTO groups (id, name, visibility, admin_id, creation_date, update_date)
		VALUES ($1, 'backfill', 0, $2, NOW(), NOW())`, f.group, f.user)
	return f
}

func (f *backfillFixture) exec(sql string, args ...any) {
	f.t.Helper()
	if _, err := f.pool.Exec(context.Background(), sql, args...); err != nil {
		f.t.Fatal(err)
	}
}

func (f *backfillFixture) pin(deleted bool) uuid.UUID {
	id := uuid.New()
	f.exec(`INSERT INTO pins (id, latitude, longitude, creation_date, update_date, creator_id, group_id, is_deleted, image_blurhash)
		VALUES ($1, 1, 1, NOW(), '2000-01-01', $2, $3, $4, 'stale')`, id, f.user, f.group, deleted)
	return id
}

func (f *backfillFixture) photo(pin uuid.UUID, key string, original bool) uuid.UUID {
	id := uuid.New()
	f.exec(`INSERT INTO pin_photos (id, pin_id, contributor_id, contributor_username, image_key, observed_at, is_original, image_blurhash)
		VALUES ($1, $2, $3, 'backfill', $4, NOW(), $5, 'stale')`, id, pin, f.user, key, original)
	return id
}

func (f *backfillFixture) hash(table string, id uuid.UUID) string {
	f.t.Helper()
	var hash string
	if err := f.pool.QueryRow(context.Background(), `SELECT image_blurhash FROM `+table+` WHERE id = $1`, id).Scan(&hash); err != nil {
		f.t.Fatal(err)
	}
	return hash
}

func (f *backfillFixture) touched(pin uuid.UUID) bool {
	f.t.Helper()
	var touched bool
	if err := f.pool.QueryRow(context.Background(), `SELECT update_date > '2000-01-01' FROM pins WHERE id = $1`, pin).Scan(&touched); err != nil {
		f.t.Fatal(err)
	}
	return touched
}

func (f *backfillFixture) run() (string, error) {
	f.t.Helper()
	var logs bytes.Buffer
	original := slog.Default()
	slog.SetDefault(slog.New(slog.NewTextHandler(&logs, nil)))
	err := run()
	slog.SetDefault(original)
	_, summary, _ := strings.Cut(logs.String(), `msg="thumbnail backfill summary" `)
	return strings.TrimSpace(summary), err
}

func summary(scanned, created, existing, missing, failed int) string {
	return fmt.Sprintf("scanned=%d created=%d existing=%d missing_original=%d failed=%d",
		scanned, created, existing, missing, failed)
}

func jpegImage(t *testing.T, fill color.Color) []byte {
	t.Helper()
	picture := stdimage.NewRGBA(stdimage.Rect(0, 0, 40, 40))
	for x := range 40 {
		for y := range 40 {
			picture.Set(x, y, fill)
		}
	}
	var encoded bytes.Buffer
	if err := jpeg.Encode(&encoded, picture, nil); err != nil {
		t.Fatal(err)
	}
	return encoded.Bytes()
}

func sidewaysPhoto(t *testing.T) []byte {
	t.Helper()
	picture := stdimage.NewRGBA(stdimage.Rect(0, 0, 80, 40))
	for x := range 80 {
		for y := range 40 {
			fill := color.RGBA{R: 255, A: 255}
			if x >= 40 {
				fill = color.RGBA{B: 255, A: 255}
			}
			picture.Set(x, y, fill)
		}
	}
	var encoded bytes.Buffer
	if err := jpeg.Encode(&encoded, picture, nil); err != nil {
		t.Fatal(err)
	}
	rotateClockwise := []byte("\xff\xe1\x00\x22Exif\x00\x00MM\x00\x2a\x00\x00\x00\x08\x00\x01\x01\x12\x00\x03\x00\x00\x00\x01\x00\x06\x00\x00\x00\x00\x00\x00")
	photo := append([]byte{0xff, 0xd8}, rotateClockwise...)
	return append(photo, encoded.Bytes()[2:]...)
}

func TestBackfillPublishesUprightThumbnailsUnderANewKey(t *testing.T) {
	f := newBackfillFixture(t)
	pin := f.pin(false)
	photo := f.photo(pin, service.PinKey(pin), true)
	f.store.objects[service.PinKey(pin)] = sidewaysPhoto(t)
	oldKey := service.PinKey(pin) + ".thumbnail.jpg"

	if got, err := f.run(); err != nil || got != summary(1, 1, 0, 0, 0) {
		t.Fatalf("run = %q, %v", got, err)
	}
	if _, exists := f.store.objects[oldKey]; exists {
		t.Error("an address that clients cache as immutable was written again")
	}
	var queued bool
	if err := f.pool.QueryRow(context.Background(), `SELECT EXISTS (SELECT 1 FROM object_cleanup_queue WHERE object_key = $1 AND NOT is_staged)`, oldKey).Scan(&queued); err != nil {
		t.Fatal(err)
	}
	if !queued {
		t.Error("the old thumbnail is not queued for deletion")
	}
	thumbnail, err := jpeg.Decode(bytes.NewReader(f.store.objects[service.PinThumbnailKey(service.PinKey(pin))]))
	if err != nil {
		t.Fatal(err)
	}
	if size := thumbnail.Bounds(); size.Dx() != 40 || size.Dy() != 80 {
		t.Fatalf("thumbnail = %v, want an upright 40x80 image", size)
	}
	topRed, _, topBlue, _ := thumbnail.At(20, 10).RGBA()
	bottomRed, _, bottomBlue, _ := thumbnail.At(20, 70).RGBA()
	if topRed < topBlue || bottomBlue < bottomRed {
		t.Error("the thumbnail is not rotated like the full image")
	}
	if f.hash("pins", pin) == "stale" || f.hash("pin_photos", photo) != f.hash("pins", pin) || !f.touched(pin) {
		t.Error("the blurhash of the sideways thumbnail was kept")
	}
}

func TestBackfillReplacesOnlyWhatItCreates(t *testing.T) {
	f := newBackfillFixture(t)
	pin, deletedPin, emptyPin := f.pin(false), f.pin(true), f.pin(false)
	updateKey := "pins/update.jpg"
	original, update := f.photo(pin, service.PinKey(pin), true), f.photo(pin, updateKey, false)
	deletedPhoto := f.photo(deletedPin, service.PinKey(deletedPin), true)
	emptyPhoto := f.photo(emptyPin, service.PinKey(emptyPin), true)
	f.store.objects[service.PinKey(pin)] = jpegImage(t, color.RGBA{R: 255, A: 255})
	f.store.objects[updateKey] = jpegImage(t, color.RGBA{B: 255, A: 255})
	f.store.objects[service.PinThumbnailKey(updateKey)] = []byte("existing")
	f.store.objects[service.PinKey(deletedPin)] = jpegImage(t, color.White)

	if got, err := f.run(); err != nil || got != summary(3, 1, 1, 1, 0) {
		t.Fatalf("run = %q, %v", got, err)
	}
	if f.hash("pin_photos", update) != "stale" || string(f.store.objects[service.PinThumbnailKey(updateKey)]) != "existing" {
		t.Fatal("an existing thumbnail or its hash was replaced")
	}
	if got := f.hash("pins", pin); got == "stale" || got != f.hash("pin_photos", original) || !f.touched(pin) {
		t.Fatalf("pin hash = %q, touched = %t, want the new hash of the original photo", got, f.touched(pin))
	}
	if f.hash("pin_photos", deletedPhoto) != "stale" || f.hash("pins", deletedPin) != "stale" ||
		f.hash("pin_photos", emptyPhoto) != "stale" || f.touched(emptyPin) {
		t.Fatal("a deleted pin or a missing original changed")
	}

	delete(f.store.objects, service.PinThumbnailKey(service.PinKey(pin)))
	f.exec(`UPDATE pins SET update_date = '2000-01-01'`)
	if got, err := f.run(); err != nil || got != summary(3, 1, 1, 1, 0) {
		t.Fatalf("second run = %q, %v", got, err)
	}
	if f.touched(pin) {
		t.Fatal("an unchanged hash made every client sync the pin again")
	}
}

func TestBackfillReadsPastTheFirstBatch(t *testing.T) {
	f := newBackfillFixture(t)
	pin := f.pin(false)
	f.exec(`INSERT INTO pin_photos (id, pin_id, contributor_username, image_key, observed_at)
		SELECT gen_random_uuid(), $1, 'backfill', 'pins/batch/' || number, NOW() FROM generate_series(1, $2::int) number`, pin, batchSize+1)
	for number := range batchSize + 1 {
		f.store.objects[service.PinThumbnailKey(fmt.Sprintf("pins/batch/%d", number+1))] = []byte("thumbnail")
	}
	if got, err := f.run(); err != nil || got != summary(batchSize+1, 0, batchSize+1, 0, 0) {
		t.Fatalf("run = %q, %v", got, err)
	}
}

func TestBackfillKeepsBothHashesWhenOneCannotBeSaved(t *testing.T) {
	for _, rejected := range []string{"pins", "pin_photos"} {
		for _, before := range []*string{nil, new("stale")} {
			t.Run(fmt.Sprintf("reject=%s/null=%t", rejected, before == nil), func(t *testing.T) {
				testFailedHashWrite(t, rejected, before)
			})
		}
	}
}

func testFailedHashWrite(t *testing.T, rejected string, before *string) {
	f := newBackfillFixture(t)
	pin := f.pin(false)
	photo := f.photo(pin, service.PinKey(pin), true)
	f.exec(`UPDATE pins SET image_blurhash = $1`, before)
	f.exec(`UPDATE pin_photos SET image_blurhash = $1`, before)
	f.store.objects[service.PinKey(pin)] = jpegImage(t, color.White)
	t.Cleanup(func() { f.exec(`DROP FUNCTION reject_backfill() CASCADE`) })
	f.exec(`CREATE FUNCTION reject_backfill() RETURNS trigger LANGUAGE plpgsql AS $$ BEGIN RAISE EXCEPTION 'rejected'; END $$`)
	f.exec(`CREATE TRIGGER reject_backfill BEFORE UPDATE OF image_blurhash ON ` + rejected + ` FOR EACH ROW EXECUTE FUNCTION reject_backfill()`)

	got, err := f.run()
	if err == nil || got != summary(1, 0, 0, 0, 1) {
		t.Errorf("run = %q, %v, want one counted failure", got, err)
	}
	var kept bool
	if err := f.pool.QueryRow(context.Background(), `SELECT pin.image_blurhash IS NOT DISTINCT FROM $3
		AND photo.image_blurhash IS NOT DISTINCT FROM $3 AND pin.update_date = '2000-01-01'
		FROM pins pin, pin_photos photo WHERE pin.id = $1 AND photo.id = $2`, pin, photo, before).Scan(&kept); err != nil {
		t.Fatal(err)
	}
	if !kept {
		t.Error("a failed run changed the pin or the photo")
	}
	if _, exists := f.store.objects[service.PinThumbnailKey(service.PinKey(pin))]; exists {
		t.Error("the thumbnail stayed, so the next run would skip the photo and its old hash")
	}
}
