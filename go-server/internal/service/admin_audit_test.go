package service

import (
	"context"
	"encoding/json"
	"testing"
	"time"

	"github.com/google/uuid"
)

func TestAdminAuditRedactsSecretsAndMultilineReasons(t *testing.T) {
	reason := "operator\naction"
	event := redactAuditEvent(AdminAuditEvent{
		ID: uuid.New(), Action: "mark_compromised", Outcome: "secured", Reason: &reason,
		Details: map[string]string{"generation": "3", "token": "opaque-secret", "password": "never", "note": "bearer abc"},
	})
	for _, key := range []string{"token", "password", "note"} {
		if event.Details[key] != "[redacted]" {
			t.Fatalf("detail %q = %q, want redacted", key, event.Details[key])
		}
	}
	if event.Details["generation"] != "3" || event.Reason != nil {
		t.Fatalf("redacted event = %#v", event)
	}
}

func TestAdminAuditListsNewestFirstAcrossPagesAndFilters(t *testing.T) {
	_, q := setupPool(t)
	ctx := context.Background()
	if _, err := q.Pool().Exec(ctx, `TRUNCATE TABLE audit_events`); err != nil {
		t.Fatalf("truncate audit: %v", err)
	}
	now := time.Now().UTC().Truncate(time.Second)
	metadata, _ := json.Marshal(map[string]any{"fields": []string{"email", "username"}})
	// Two events share a timestamp, so paging also has to respect the tie-break.
	for _, event := range []struct {
		action string
		at     time.Time
	}{{"oldest", now.Add(-time.Hour)}, {"tied", now.Add(-time.Minute)}, {"tied", now.Add(-time.Minute)}, {"newest", now}} {
		if _, err := q.Pool().Exec(ctx, `INSERT INTO audit_events (id, action, outcome, metadata, created_at) VALUES ($1, $2, 'success', $3, $4)`,
			uuid.New(), event.action, metadata, event.at); err != nil {
			t.Fatalf("insert audit event: %v", err)
		}
	}
	audit := NewAdminAuditService(NewProductionAdminStore(q, nil))

	var actions []string
	seen := map[uuid.UUID]bool{}
	cursor := ""
	for {
		page, err := audit.List(ctx, cursor, 1, "", "")
		if err != nil {
			t.Fatalf("list audit: %v", err)
		}
		for _, item := range page.Items {
			if seen[item.ID] {
				t.Fatalf("event %s was listed twice", item.ID)
			}
			seen[item.ID] = true
			actions = append(actions, item.Action)
			if item.Details["fields"] != "email, username" {
				t.Fatalf("details = %#v", item.Details)
			}
		}
		if page.Next == nil {
			break
		}
		cursor = *page.Next
	}
	if len(actions) != 4 || actions[0] != "newest" || actions[3] != "oldest" {
		t.Fatalf("audit order = %v, want newest first", actions)
	}

	filtered, err := audit.List(ctx, "", 25, "", "tied")
	if err != nil || len(filtered.Items) != 2 {
		t.Fatalf("filtered audit = %#v, %v", filtered, err)
	}
}

func TestAdminMetricsCountsActivityWithinWindows(t *testing.T) {
	_, q := setupPool(t)
	ctx := context.Background()
	if _, err := q.Pool().Exec(ctx, `TRUNCATE TABLE users, delivery_attempts, reports CASCADE`); err != nil {
		t.Fatalf("truncate: %v", err)
	}
	now := time.Date(2026, 6, 15, 12, 0, 0, 0, time.UTC)
	addUser := func(name string, created time.Time, verified, deleted, activated bool) uuid.UUID {
		id := uuid.New()
		if _, err := q.Pool().Exec(ctx, `
			INSERT INTO users (id, username, password, email_confirmed, is_deleted, account_activated, creation_date, update_date)
			VALUES ($1, $2, 'hash', $3, $4, $5, $6, $6)`, id, name, verified, deleted, activated, created); err != nil {
			t.Fatalf("insert user %s: %v", name, err)
		}
		return id
	}
	recent := addUser("metrics-recent", now.Add(-24*time.Hour), true, false, true)
	previous := addUser("metrics-previous", now.Add(-10*24*time.Hour), false, false, true)
	addUser("metrics-old", now.Add(-90*24*time.Hour), true, false, true)
	addUser("metrics-deleted", now.Add(-time.Hour), true, true, true)
	addUser("metrics-pending", now.Add(-time.Hour), false, false, false)

	// Two sessions of one account are one active user.
	for _, session := range []struct {
		user uuid.UUID
		last time.Time
	}{{recent, now.Add(-time.Hour)}, {recent, now.Add(-2 * time.Hour)}, {previous, now.Add(-20 * 24 * time.Hour)}} {
		if _, err := q.Pool().Exec(ctx, `INSERT INTO refresh_token (id, user_id, token, creation_date, last_active_date) VALUES (gen_random_uuid(), $1, $2, $3, $3)`,
			session.user, uuid.New(), session.last); err != nil {
			t.Fatalf("insert session: %v", err)
		}
	}

	metrics, err := q.GetAdminMetrics(ctx, now)
	if err != nil {
		t.Fatalf("metrics: %v", err)
	}
	if metrics.TotalUsers != 3 || metrics.VerifiedUsers != 2 || metrics.NewUsers != 1 || metrics.NewUsersPrevious != 1 {
		t.Fatalf("user counts = %+v", metrics.GetAdminMetricsRow)
	}
	if metrics.DailyActiveUsers != 1 || metrics.WeeklyActiveUsers != 1 || metrics.MonthlyActiveUsers != 2 {
		t.Fatalf("active counts = %+v", metrics.GetAdminMetricsRow)
	}
	if len(metrics.Days) != 30 || !metrics.Days[29].Date.Equal(time.Date(2026, 6, 15, 0, 0, 0, 0, time.UTC)) {
		t.Fatalf("daily series = %+v", metrics.Days)
	}
	var series int64
	for _, day := range metrics.Days {
		series += day.NewUsers
	}
	if series != 2 || metrics.Days[28].NewUsers != 1 {
		t.Fatalf("daily sign-ups = %+v", metrics.Days)
	}
}
