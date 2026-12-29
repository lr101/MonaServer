package db

import (
	"context"
	"fmt"
	"os"
	"sync/atomic"
	"testing"
	"time"

	"github.com/google/uuid"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
)

type achievementSeed struct {
	t *testing.T
	q *Queries
}

func (s achievementSeed) exec(sql string, args ...any) {
	s.t.Helper()
	if _, err := s.q.Pool().Exec(context.Background(), sql, args...); err != nil {
		s.t.Fatalf("seed: %v", err)
	}
}

func (s achievementSeed) user(name string) uuid.UUID {
	id := uuid.New()
	s.exec(`INSERT INTO users (id, username, password, email_confirmed, creation_date, update_date)
		VALUES ($1, $2, 'hash', FALSE, NOW(), NOW())`, id, name)
	return id
}

func (s achievementSeed) group(admin uuid.UUID, deleted bool) uuid.UUID {
	id := uuid.New()
	s.exec(`INSERT INTO groups (id, name, visibility, admin_id, creation_date, update_date, is_deleted)
		VALUES ($1::uuid, $1::text, 0, $2, NOW(), NOW(), $3)`, id, admin, deleted)
	return id
}

func (s achievementSeed) member(group, user uuid.UUID, deleted bool) {
	s.exec(`INSERT INTO members (group_id, user_id, active, is_deleted) VALUES ($1, $2, $3, $4)`, group, user, !deleted, deleted)
}

func (s achievementSeed) pin(creator, group uuid.UUID, country string, gone, deleted bool) uuid.UUID {
	area, pin := uuid.New(), uuid.New()
	s.exec(`INSERT INTO admin2_boundaries (id, gid_0) VALUES ($1, $2)`, area, country)
	s.t.Cleanup(func() {
		pool, err := NewPool(context.Background(), os.Getenv("TEST_DATABASE_URL"))
		if err != nil {
			s.t.Error(err)
			return
		}
		defer pool.Close()
		if _, err := pool.Exec(context.Background(), `DELETE FROM pins WHERE id = $1`, pin); err != nil {
			s.t.Error(err)
		}
		if _, err := pool.Exec(context.Background(), `DELETE FROM admin2_boundaries WHERE id = $1`, area); err != nil {
			s.t.Error(err)
		}
	})
	s.exec(`INSERT INTO pins (id, latitude, longitude, creation_date, update_date, creator_id, group_id, state_province_id, is_gone, is_deleted)
		VALUES ($1, 1, 1, NOW(), NOW(), $2, $3, $4, $5, $6)`, pin, creator, group, area, gone, deleted)
	return pin
}

func (s achievementSeed) photo(pin uuid.UUID, contributor *uuid.UUID, original bool) uuid.UUID {
	id := uuid.New()
	s.exec(`INSERT INTO pin_photos (id, pin_id, contributor_id, contributor_username, image_key, observed_at, is_original)
		VALUES ($1::uuid, $2, $3, 'name', $1::text, NOW(), $4)`, id, pin, contributor, original)
	return id
}

func (s achievementSeed) like(user, pin, photo uuid.UUID, likeAll bool) {
	s.exec(`INSERT INTO likes (id, pin_id, photo_id, user_id, like_all, creation_date, update_date)
		VALUES ($1, $2, $3, $4, $5, NOW(), NOW())`, uuid.New(), pin, photo, user, likeAll)
}

func (s achievementSeed) goneReport(pin, user uuid.UUID) {
	s.exec(`INSERT INTO pin_gone_reports (pin_id, user_id) VALUES ($1, $2)`, pin, user)
}

func seedAchievementMetrics(t *testing.T, q *Queries) (uuid.UUID, map[string]int32) {
	t.Helper()
	s := achievementSeed{t: t, q: q}
	user, other, third := s.user("metrics_user"), s.user("metrics_other"), s.user("metrics_third")

	groups := make([]uuid.UUID, 7)
	for i := range groups {
		groups[i] = s.group(other, false)
		s.member(groups[i], user, false)
	}
	deletedGroup, leftGroup := s.group(other, true), s.group(other, false)
	s.member(deletedGroup, user, false)
	s.member(leftGroup, user, true)

	own := s.pin(user, groups[0], "DEU", false, false)
	updated := s.pin(other, groups[1], "FRA", false, false)
	gone := s.pin(user, groups[2], "ITA", true, false)
	deleted := s.pin(user, groups[3], "ESP", false, true)
	foreign := s.pin(other, groups[4], "PRT", false, false)
	withoutCountry := s.pin(user, deletedGroup, "", false, false)

	ownOriginal, ownUpdate := s.photo(own, &user, true), s.photo(own, &user, false)
	ownForeignUpdate := s.photo(own, &other, false)
	s.photo(gone, &user, true)
	s.photo(deleted, &user, true)
	deletedForeignUpdate, deletedOwnUpdate := s.photo(deleted, &other, false), s.photo(deleted, &user, false)
	s.photo(foreign, &user, true)

	updates := make([]uuid.UUID, 5)
	for i := range updates {
		updates[i] = s.photo(updated, &user, false)
		s.like(other, updated, updates[i], true)
	}
	s.like(user, updated, updates[0], true)
	s.like(user, own, ownOriginal, true)
	s.like(user, own, ownForeignUpdate, true)
	s.like(user, updated, s.photo(updated, nil, false), true)
	s.like(user, gone, uuid.New(), true)
	s.like(user, foreign, uuid.New(), true)
	s.like(user, foreign, uuid.New(), false)
	s.like(user, deleted, deletedForeignUpdate, true)
	for range 5 {
		s.like(user, foreign, s.photo(foreign, &other, false), true)
	}

	s.like(other, own, ownOriginal, true)
	s.like(third, own, ownOriginal, true)
	s.like(other, own, ownUpdate, true)
	s.like(other, own, ownForeignUpdate, true)
	s.like(other, gone, uuid.New(), true)
	s.like(other, withoutCountry, uuid.New(), false)
	s.like(other, deleted, deletedOwnUpdate, true)

	for _, pin := range []uuid.UUID{own, updated, gone, deleted, foreign, withoutCountry} {
		s.goneReport(pin, user)
	}
	s.goneReport(own, other)

	return user, map[string]int32{
		"photos": 1, "contributing_groups": 2, "places": 3, "sticks": 4, "gone_pins": 5,
		"updates": 6, "groups": 7, "likes_given": 8, "likes_received": 9,
	}
}

func TestAchievementMetricsCountOnlyWhatEachTrackAllows(t *testing.T) {
	q, cleanup := t02Database(t)
	defer cleanup()
	user, want := seedAchievementMetrics(t, q)
	ctx := context.Background()

	progress, err := q.GetAchievementProgress(ctx, user)
	if err != nil {
		t.Fatal(err)
	}
	if len(progress) != len(achievementDefs) {
		t.Fatalf("progress = %d achievements, want %d", len(progress), len(achievementDefs))
	}
	for _, item := range progress {
		value, known := want[item.Track]
		if !known || item.CurrentValue != value {
			t.Errorf("%s progress = %d, want %d", item.Track, item.CurrentValue, value)
		}
		reached := value >= item.Threshold
		if item.Claimable != reached {
			t.Errorf("%s threshold %d: claimable = %t, want %t", item.Track, item.Threshold, item.Claimable, reached)
		}
		claimable, err := q.CheckAchievementClaimable(ctx, item.ID, user)
		if err != nil {
			t.Fatal(err)
		}
		if claimable != reached {
			t.Errorf("%s threshold %d: single check = %t, want %t", item.Track, item.Threshold, claimable, reached)
		}
	}
	nobody, err := q.GetAchievementProgress(ctx, uuid.New())
	if err != nil {
		t.Fatal(err)
	}
	for _, item := range nobody {
		if item.CurrentValue != 0 || item.Claimable {
			t.Errorf("unknown user has %s progress %d", item.Track, item.CurrentValue)
		}
	}
}

type queryCounter struct{ count atomic.Int32 }

func (c *queryCounter) TraceQueryStart(ctx context.Context, _ *pgx.Conn, _ pgx.TraceQueryStartData) context.Context {
	c.count.Add(1)
	return ctx
}

func (c *queryCounter) TraceQueryEnd(context.Context, *pgx.Conn, pgx.TraceQueryEndData) {}

func TestAchievementProgressReadsAllTracksInOneRoundTrip(t *testing.T) {
	seeded, cleanup := t02Database(t)
	defer cleanup()
	user, _ := seedAchievementMetrics(t, seeded)

	config, err := pgxpool.ParseConfig(os.Getenv("TEST_DATABASE_URL"))
	if err != nil {
		t.Fatal(err)
	}
	counter := &queryCounter{}
	config.ConnConfig.Tracer = counter
	pool, err := pgxpool.NewWithConfig(context.Background(), config)
	if err != nil {
		t.Fatal(err)
	}
	defer pool.Close()
	q := New(pool)
	if _, err := q.GetAchievementProgress(context.Background(), user); err != nil {
		t.Fatal(err)
	}
	if got := counter.count.Swap(0); got != 3 {
		t.Errorf("progress used %d queries, want two claim/reward lists and one for all tracks", got)
	}
	if _, err := q.CheckAchievementClaimable(context.Background(), 3, user); err != nil {
		t.Fatal(err)
	}
	if got := counter.count.Load(); got != 1 {
		t.Errorf("one claim check used %d queries, want 1", got)
	}
}

func TestAchievementActivityNoticesEverySource(t *testing.T) {
	q, cleanup := t02Database(t)
	defer cleanup()
	s := achievementSeed{t: t, q: q}
	user, other := s.user("activity_user"), s.user("activity_other")
	group := s.group(other, false)
	s.member(group, user, false)
	own, foreign := s.pin(user, group, "DEU", false, false), s.pin(other, group, "DEU", false, false)
	photo := s.photo(foreign, &user, false)
	s.like(user, foreign, photo, true)
	s.like(other, own, uuid.New(), true)
	s.goneReport(foreign, user)
	s.exec(`INSERT INTO user_achievement (id, user_id, achievement_id, claimed, creation_date, update_date)
		VALUES ($1, $2, 3, FALSE, NOW(), NOW())`, uuid.New(), user)
	entity := uuid.New()
	s.exec(`INSERT INTO delete_log (deleted_entity_type, deleted_entity_id, creation_date) VALUES (0, $1, NOW())`, entity)
	defer s.exec(`DELETE FROM delete_log WHERE deleted_entity_id = $1`, entity)

	since := time.Date(2100, 1, 1, 0, 0, 0, 0, time.UTC)
	assertActivity := func(source string, want bool) {
		t.Helper()
		got, err := q.HasUserAchievementActivitySince(context.Background(), user, since)
		if err != nil {
			t.Fatal(err)
		}
		if got != want {
			t.Errorf("%s: activity = %t, want %t", source, got, want)
		}
	}
	assertActivity("nothing new", false)
	for _, source := range []struct{ table, column, key string }{
		{"pins", "update_date", fmt.Sprintf("id = '%s'", own)},
		{"pin_photos", "observed_at", fmt.Sprintf("contributor_id = '%s'", user)},
		{"members", "update_date", fmt.Sprintf("user_id = '%s'", user)},
		{"user_achievement", "update_date", fmt.Sprintf("user_id = '%s'", user)},
		{"likes", "update_date", fmt.Sprintf("user_id = '%s'", user)},
		{"likes", "update_date", fmt.Sprintf("pin_id = '%s'", own)},
		{"pin_gone_reports", "reported_at", fmt.Sprintf("user_id = '%s'", user)},
		{"delete_log", "creation_date", fmt.Sprintf("deleted_entity_id = '%s'", entity)},
	} {
		s.exec(fmt.Sprintf(`UPDATE %s SET %s = $1 WHERE %s`, source.table, source.column, source.key), since.Add(time.Microsecond))
		assertActivity(source.table+" "+source.key, true)
		s.exec(fmt.Sprintf(`UPDATE %s SET %s = $1 WHERE %s`, source.table, source.column, source.key), since)
		assertActivity(source.table+" "+source.key+" at the boundary", false)
	}
	s.exec(`UPDATE pins SET update_date = $1 WHERE id = $2`, since.Add(time.Hour), foreign)
	assertActivity("pin of another user", false)
}
