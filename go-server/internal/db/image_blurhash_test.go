package db

import (
	"context"
	"testing"
	"time"

	"github.com/google/uuid"

	dbgen "github.com/lrprojects/monaserver/internal/gen/db"
)

func TestReplaceImageBlurhashWaitsForAPinDeletion(t *testing.T) {
	q, cleanup := t02Database(t)
	defer cleanup()
	ctx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
	defer cancel()
	s := achievementSeed{t: t, q: q}
	user := s.user("blurhash_user")
	pin := s.pin(user, s.group(user, false), "DEU", false, false)
	photo := ThumbnailBackfillPhoto{ID: s.photo(pin, &user, true), PinID: pin, IsOriginal: true}

	deletion, err := q.Pool().Begin(ctx)
	if err != nil {
		t.Fatal(err)
	}
	defer func() { _ = deletion.Rollback(context.Background()) }()
	deleting := &Queries{g: dbgen.New(deletion), inTx: true}
	if locked, err := deleting.LockPinForDelete(ctx, pin); err != nil || !locked {
		t.Fatalf("lock pin = %t, %v", locked, err)
	}
	var deletionPID int
	if err := deletion.QueryRow(ctx, `SELECT pg_backend_pid()`).Scan(&deletionPID); err != nil {
		t.Fatal(err)
	}

	replaced := make(chan error, 1)
	go func() { replaced <- q.ReplaceImageBlurhash(ctx, photo, "new") }()
	for waiting := false; !waiting; {
		if err := q.Pool().QueryRow(ctx, `SELECT EXISTS (
			SELECT 1 FROM pg_stat_activity WHERE datname = current_database() AND $1::int = ANY(pg_blocking_pids(pid)))`,
			deletionPID).Scan(&waiting); err != nil {
			t.Fatalf("the hash update never waited for the pin: %v", err)
		}
	}

	if err := deleting.HardDeletePin(ctx, pin); err != nil {
		t.Errorf("delete pin during a hash update: %v", err)
	} else if err := deletion.Commit(ctx); err != nil {
		t.Errorf("commit deletion: %v", err)
	}
	if err := <-replaced; err != nil {
		t.Errorf("hash update of a deleted pin: %v", err)
	}
}

func TestReplaceImageBlurhashIgnoresAPhotoThatIsGone(t *testing.T) {
	q, cleanup := t02Database(t)
	defer cleanup()
	ctx := context.Background()
	s := achievementSeed{t: t, q: q}
	user := s.user("blurhash_user")
	pin := s.pin(user, s.group(user, false), "DEU", false, false)
	if err := q.ReplaceImageBlurhash(ctx, ThumbnailBackfillPhoto{ID: uuid.New(), PinID: pin, IsOriginal: true}, "new"); err != nil {
		t.Fatal(err)
	}
	var untouched bool
	if err := q.Pool().QueryRow(ctx, `SELECT image_blurhash IS NULL FROM pins WHERE id = $1`, pin).Scan(&untouched); err != nil {
		t.Fatal(err)
	}
	if !untouched {
		t.Error("the pin took the hash of a photo that no longer exists")
	}
}

func TestReplaceImageBlurhashSkipsAPinDeletedSinceTheListing(t *testing.T) {
	q, cleanup := t02Database(t)
	defer cleanup()
	ctx := context.Background()
	s := achievementSeed{t: t, q: q}
	user := s.user("blurhash_user")
	pin := s.pin(user, s.group(user, false), "DEU", false, true)
	photo := s.photo(pin, &user, true)
	if err := q.ReplaceImageBlurhash(ctx, ThumbnailBackfillPhoto{ID: photo, PinID: pin, IsOriginal: true}, "new"); err != nil {
		t.Fatal(err)
	}
	var hash *string
	if err := q.Pool().QueryRow(ctx, `SELECT image_blurhash FROM pin_photos WHERE id = $1`, photo).Scan(&hash); err != nil {
		t.Fatal(err)
	}
	if hash != nil && *hash == "new" {
		t.Error("only the photo of a deleted pin took the new hash")
	}
}
