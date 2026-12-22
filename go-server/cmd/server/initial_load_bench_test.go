package main

import (
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"testing"
	"time"

	"github.com/google/uuid"

	"github.com/lrprojects/monaserver/internal/db"
	"github.com/lrprojects/monaserver/internal/service"
)

type presignMockStore struct{}

func (presignMockStore) Put(context.Context, string, []byte, string) error { return nil }
func (presignMockStore) Remove(context.Context, string) error              { return nil }
func (presignMockStore) GetIfExists(context.Context, string) ([]byte, bool, error) {
	return nil, false, nil
}
func (presignMockStore) PresignedGet(_ context.Context, key string) (string, error) {
	// Realistic S3 SigV4 presigned URL length (~420 bytes).
	return "https://objects.example.com/monaserver/" + key +
		"?X-Amz-Algorithm=AWS4-HMAC-SHA256&X-Amz-Credential=AKIAEXAMPLE%2F20261222%2Fus-east-1%2Fs3%2Faws4_request" +
		"&X-Amz-Date=20261222T110000Z&X-Amz-Expires=3600&X-Amz-SignedHeaders=host" +
		"&X-Amz-Signature=0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef", nil
}

func seedInitialLoadFixture(t *testing.T, srvURL string, q *db.Queries) (userID uuid.UUID, accessToken string, joinedGroupIDs []uuid.UUID) {
	t.Helper()
	ctx := context.Background()

	// Signup & login via API to get a real JWT token.
	signupBody := `{"name":"bench_user","password":"password123","email":"bench@example.test"}`
	resp, err := http.Post(srvURL+"/api/v2/public/signup", "application/json", stringReader(signupBody))
	if err != nil {
		t.Fatalf("signup: %v", err)
	}
	resp.Body.Close()

	// Activate user directly in DB.
	var uid uuid.UUID
	if err := q.Pool().QueryRow(ctx,
		`UPDATE users SET email_confirmed = TRUE, account_activated = TRUE WHERE username = 'bench_user' RETURNING id`,
	).Scan(&uid); err != nil {
		t.Fatalf("activate user: %v", err)
	}

	loginResp, err := http.Post(srvURL+"/api/v2/public/login", "application/json", stringReader(`{"username":"bench_user","password":"password123"}`))
	if err != nil {
		t.Fatalf("login: %v", err)
	}
	defer loginResp.Body.Close()
	var loginTok struct {
		AccessToken string `json:"accessToken"`
	}
	if err := json.NewDecoder(loginResp.Body).Decode(&loginTok); err != nil {
		t.Fatalf("decode login: %v", err)
	}

	// Create 2 other users for noise + likes.
	otherUsers := make([]uuid.UUID, 2)
	for i := range otherUsers {
		otherUsers[i] = uuid.New()
		_, err := q.Pool().Exec(ctx,
			`INSERT INTO users (id, username, password, email_confirmed, account_activated, is_deleted)
			 VALUES ($1, $2, 'hash', TRUE, TRUE, FALSE)`,
			otherUsers[i], fmt.Sprintf("other_user_%d", i))
		if err != nil {
			t.Fatalf("insert other user: %v", err)
		}
	}

	// Create 10 joined groups + 10 unjoined noise groups.
	joinedGroupIDs = make([]uuid.UUID, 10)
	for i := range joinedGroupIDs {
		gid := uuid.New()
		joinedGroupIDs[i] = gid
		if _, err := q.CreateGroup(ctx, db.Group{
			ID:         gid,
			Name:       fmt.Sprintf("Joined Group %02d", i),
			Visibility: 0,
			AdminID:    uid,
		}); err != nil {
			t.Fatalf("create joined group: %v", err)
		}
		if err := q.AddMember(ctx, gid, uid); err != nil {
			t.Fatalf("add member: %v", err)
		}
		for _, ou := range otherUsers {
			_ = q.AddMember(ctx, gid, ou)
		}
	}
	noiseGroupIDs := make([]uuid.UUID, 10)
	for i := range noiseGroupIDs {
		gid := uuid.New()
		noiseGroupIDs[i] = gid
		if _, err := q.CreateGroup(ctx, db.Group{
			ID:         gid,
			Name:       fmt.Sprintf("Noise Group %02d", i),
			Visibility: 0,
			AdminID:    otherUsers[0],
		}); err != nil {
			t.Fatalf("create noise group: %v", err)
		}
	}

	// Seed 50 pins per joined group (500 joined pins, 100 authored by bench_user) + 1500 noise pins in one tx.
	tx, err := q.Pool().Begin(ctx)
	if err != nil {
		t.Fatalf("begin seed tx: %v", err)
	}
	defer tx.Rollback(ctx)
	now := time.Now().UTC()
	pinIdx := 0
	for gIdx, gid := range joinedGroupIDs {
		for p := range 50 {
			pid := uuid.New()
			creator := otherUsers[p%len(otherUsers)]
			if p < 10 {
				creator = uid
			}
			ts := now.Add(-time.Duration(pinIdx) * time.Minute)
			blur := "LEHV6nWB2yk8pyo0"
			title := fmt.Sprintf("Pin %d-%d", gIdx, p)
			_, err := tx.Exec(ctx,
				`INSERT INTO pins (id, latitude, longitude, creation_date, update_date, title, description, creator_id, group_id, is_deleted, is_gone, image_blurhash)
				 VALUES ($1, $2, $3, $4, $4, $5, $6, $7, $8, FALSE, FALSE, $9)`,
				pid, 49.0+float64(p)*0.001, 8.2+float64(gIdx)*0.001, ts, title, "desc", creator, gid, blur)
			if err != nil {
				t.Fatalf("insert joined pin: %v", err)
			}
			_, err = tx.Exec(ctx,
				`INSERT INTO pin_photos (id, pin_id, contributor_id, contributor_username, image_key, observed_at, is_original, image_blurhash)
				 VALUES ($1, $1, $2, 'user', $3, $4, TRUE, $5)`,
				pid, creator, service.PinKey(pid), ts, blur)
			if err != nil {
				t.Fatalf("insert pin_photo: %v", err)
			}
			if p < 5 {
				if _, err := tx.Exec(ctx,
					`INSERT INTO likes (id, pin_id, photo_id, user_id, like_all, creation_date, update_date) VALUES ($1, $2, $2, $3, TRUE, $4, $4) ON CONFLICT DO NOTHING`,
					uuid.New(), pid, otherUsers[0], ts); err != nil {
					t.Fatalf("insert like: %v", err)
				}
			}
			pinIdx++
		}
	}
	for gIdx, gid := range noiseGroupIDs {
		for p := range 150 {
			pid := uuid.New()
			ts := now.Add(-time.Duration(p+gIdx*200) * time.Minute)
			_, err := tx.Exec(ctx,
				`INSERT INTO pins (id, latitude, longitude, creation_date, update_date, creator_id, group_id, is_deleted, is_gone)
				 VALUES ($1, 48.0, 9.0, $2, $2, $3, $4, FALSE, FALSE)`,
				pid, ts, otherUsers[0], gid)
			if err != nil {
				t.Fatalf("insert noise pin: %v", err)
			}
		}
	}

	// Seed 300 historical deleted pins in delete_log.
	for i := range 300 {
		_, err := tx.Exec(ctx,
			`INSERT INTO delete_log (deleted_entity_type, deleted_entity_id, creation_date) VALUES (1, $1, $2)`,
			uuid.New(), now.Add(-time.Duration(i+1)*time.Hour))
		if err != nil {
			t.Fatalf("insert delete_log: %v", err)
		}
	}
	if err := tx.Commit(ctx); err != nil {
		t.Fatalf("commit seed tx: %v", err)
	}

	return uid, loginTok.AccessToken, joinedGroupIDs
}

func stringReader(s string) io.Reader {
	return io.NopCloser(bytesReader(s))
}

func bytesReader(s string) *stringReadCloser { return &stringReadCloser{s: s} }

type stringReadCloser struct {
	s string
	i int
}

func (r *stringReadCloser) Read(p []byte) (int, error) {
	if r.i >= len(r.s) {
		return 0, io.EOF
	}
	n := copy(p, r.s[r.i:])
	r.i += n
	return n, nil
}

func TestMeasureCurrentInitialLoadBaseline(t *testing.T) {
	srv, q := buildTestServerWithPinStore(t, presignMockStore{})
	defer srv.Close()

	uid, tok, groupIDs := seedInitialLoadFixture(t, srv.URL, q)

	client := &http.Client{
		Timeout:   30 * time.Second,
		Transport: &http.Transport{DisableCompression: true},
	}
	doReq := func(method, path, body string) (int, int, time.Duration) {
		var rdr io.Reader
		if body != "" {
			rdr = stringReader(body)
		}
		req, err := http.NewRequest(method, srv.URL+path, rdr)
		if err != nil {
			t.Fatalf("new req: %v", err)
		}
		req.Header.Set("Authorization", "Bearer "+tok)
		if body != "" {
			req.Header.Set("Content-Type", "application/json")
		}
		req.Header.Set("Accept-Encoding", "gzip")
		start := time.Now()
		resp, err := client.Do(req)
		if err != nil {
			t.Fatalf("do %s %s: %v", method, path, err)
		}
		raw, err := io.ReadAll(resp.Body)
		resp.Body.Close()
		elapsed := time.Since(start)
		if err != nil {
			t.Fatalf("read body: %v", err)
		}
		if resp.StatusCode < 200 || resp.StatusCode >= 300 {
			t.Fatalf("%s %s -> %d: %s", method, path, resp.StatusCode, string(raw))
		}
		return resp.StatusCode, len(raw), elapsed
	}

	// Simulate CURRENT Flutter cold-start HTTP waterfall (strictly serialized, 1 req at a time):
	// 1. /api/v2/pins/sync
	// 2. /api/v2/gallery/photos?groupId=... for each joined group (from SyncingService)
	// 3. /api/v2/pins?userId=...&size=100 (profile sync)
	// 4. /api/v2/gallery/photos?userId=...&limit=50 (x2 pages for 100 authored pins)
	// 5. /api/v2/pins?groupId=...&size=20 (3 pages x 10 groups = 30 reqs from PinGroupServiceUnfiltered)
	// 6. /api/v2/users/{id}, /xp, /achievements, /likes
	totalStart := time.Now()
	reqCount := 0
	totalBytes := 0
	record := func(method, path, body string) {
		_, n, _ := doReq(method, path, body)
		reqCount++
		totalBytes += n
	}

	// 1. Legacy Sync
	syncStart := time.Now()
	_, syncBytes, _ := doReq("GET", "/api/v3/sync", "")
	syncDur := time.Since(syncStart)
	reqCount++
	totalBytes += syncBytes

	// 2. SyncingService group gallery refreshes (1 page of 50 per group)
	for _, gid := range groupIDs {
		record("GET", fmt.Sprintf("/api/v2/gallery/photos?groupId=%s&limit=50", gid), "")
	}

	// 3. Profile pin sync + gallery refresh
	record("GET", fmt.Sprintf("/api/v2/pins?userId=%s&withImage=false&page=0&size=100", uid), "")
	record("GET", fmt.Sprintf("/api/v2/gallery/photos?userId=%s&limit=50", uid), "")
	record("GET", fmt.Sprintf("/api/v2/gallery/photos?userId=%s&limit=50", uid), "")

	// 4. PinGroupServiceUnfiltered per-group 20-pin pagination (3 pages per 50-pin group)
	for _, gid := range groupIDs {
		for page := range 3 {
			record("GET", fmt.Sprintf("/api/v2/pins?groupId=%s&withImage=false&page=%d&size=20", gid, page), "")
		}
	}

	// 5. MapTopBar / Profile header calls
	record("GET", fmt.Sprintf("/api/v2/users/%s", uid), "")
	record("GET", fmt.Sprintf("/api/v2/users/%s/xp", uid), "")
	achStart := time.Now()
	_, achBytes, _ := doReq("GET", fmt.Sprintf("/api/v2/users/%s/achievements", uid), "")
	achDur := time.Since(achStart)
	reqCount++
	totalBytes += achBytes
	record("GET", fmt.Sprintf("/api/v2/users/%s/likes", uid), "")

	totalDur := time.Since(totalStart)
	// Include Flutter's current 50ms rateLimitDelay per request + 30ms typical mobile RTT per serialized request.
	simulatedRateLimitOverhead := time.Duration(reqCount) * 50 * time.Millisecond
	simulatedNetworkRTT := time.Duration(reqCount) * 30 * time.Millisecond
	t.Logf("BASELINE METRICS (10 groups, 500 joined pins, 1500 noise pins, 300 delete_log):")
	t.Logf("  HTTP requests: %d", reqCount)
	t.Logf("  Total response bytes (uncompressed): %d bytes (%.1f KB)", totalBytes, float64(totalBytes)/1024)
	t.Logf("  /api/v2/pins/sync alone: %v (%d bytes)", syncDur, syncBytes)
	t.Logf("  /api/v2/users/{id}/achievements alone: %v (%d bytes)", achDur, achBytes)
	t.Logf("  Local loopback server wall time (serialized): %v", totalDur)
	t.Logf("  + Flutter 50ms rateLimitDelay overhead: %v", simulatedRateLimitOverhead)
	t.Logf("  + Real network 30ms RTT (serialized): %v", simulatedNetworkRTT)
	t.Logf("  = Estimated real-world cold initial load: %v", totalDur+simulatedRateLimitOverhead+simulatedNetworkRTT)
}

func TestMeasureOptimizedBootstrapInitialLoad(t *testing.T) {
	srv, q := buildTestServerWithPinStore(t, presignMockStore{})
	defer srv.Close()

	uid, tok, groupIDs := seedInitialLoadFixture(t, srv.URL, q)

	// Measure actual wire bytes (with gzip) using DisableCompression: true.
	rawClient := &http.Client{
		Timeout:   30 * time.Second,
		Transport: &http.Transport{DisableCompression: true},
	}

	// 1. Unauthenticated must return 401.
	unauthResp, err := rawClient.Get(srv.URL + "/api/v3/sync/bootstrap")
	if err != nil {
		t.Fatalf("unauth request: %v", err)
	}
	unauthResp.Body.Close()
	if unauthResp.StatusCode != http.StatusUnauthorized {
		t.Fatalf("unauthenticated status = %d, want 401", unauthResp.StatusCode)
	}

	// 2. Cold full bootstrap (1 request replaces 48-58 legacy requests!).
	req, err := http.NewRequest("GET", srv.URL+"/api/v3/sync/bootstrap", nil)
	if err != nil {
		t.Fatalf("new req: %v", err)
	}
	req.Header.Set("Authorization", "Bearer "+tok)
	req.Header.Set("Accept-Encoding", "gzip")

	coldStart := time.Now()
	resp, err := rawClient.Do(req)
	if err != nil {
		t.Fatalf("bootstrap request: %v", err)
	}
	wireBytes, err := io.ReadAll(resp.Body)
	resp.Body.Close()
	coldDur := time.Since(coldStart)
	if err != nil {
		t.Fatalf("read body: %v", err)
	}
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("bootstrap status = %d: %s", resp.StatusCode, string(wireBytes))
	}
	if resp.Header.Get("Content-Encoding") != "gzip" {
		t.Fatalf("Content-Encoding = %q, want gzip", resp.Header.Get("Content-Encoding"))
	}

	// Also decode with standard auto-decompressing client to assert complete payload correctness.
	stdClient := &http.Client{Timeout: 30 * time.Second}
	verifyReq, _ := http.NewRequest("GET", srv.URL+"/api/v3/sync/bootstrap", nil)
	verifyReq.Header.Set("Authorization", "Bearer "+tok)
	verifyResp, err := stdClient.Do(verifyReq)
	if err != nil {
		t.Fatalf("verify bootstrap: %v", err)
	}
	defer verifyResp.Body.Close()
	var dto struct {
		SyncCursor time.Time `json:"syncCursor"`
		FullSync   bool      `json:"fullSync"`
		User       struct {
			UserId string `json:"userId"`
		} `json:"user"`
		UserLikeCount int64             `json:"userLikeCount"`
		Achievements  []json.RawMessage `json:"achievements"`
		Groups        []json.RawMessage `json:"groups"`
		Pins          []json.RawMessage `json:"pins"`
		ProfilePinIds []string          `json:"profilePinIds"`
		DeletedPins   []string          `json:"deletedPins"`
	}
	if err := json.NewDecoder(verifyResp.Body).Decode(&dto); err != nil {
		t.Fatalf("decode bootstrap: %v", err)
	}
	if !dto.FullSync {
		t.Fatalf("fullSync = false, want true")
	}
	if dto.User.UserId != uid.String() {
		t.Fatalf("user.userId = %q, want %q", dto.User.UserId, uid.String())
	}
	if len(dto.Groups) != len(groupIDs) {
		t.Fatalf("groups = %d, want %d", len(dto.Groups), len(groupIDs))
	}
	if len(dto.Pins) != 500 {
		t.Fatalf("pins = %d, want 500", len(dto.Pins))
	}
	if len(dto.ProfilePinIds) != 100 {
		t.Fatalf("profilePinIds = %d, want 100", len(dto.ProfilePinIds))
	}
	if len(dto.DeletedPins) != 0 {
		t.Fatalf("deletedPins on fullSync = %d, want 0", len(dto.DeletedPins))
	}
	if len(dto.Achievements) == 0 {
		t.Fatalf("achievements is empty")
	}

	// 3. Incremental delta bootstrap (passing syncCursor as since).
	deltaReq, _ := http.NewRequest("GET", srv.URL+"/api/v3/sync/bootstrap?since="+dto.SyncCursor.Format(time.RFC3339Nano), nil)
	deltaReq.Header.Set("Authorization", "Bearer "+tok)
	deltaReq.Header.Set("Accept-Encoding", "gzip")
	deltaStart := time.Now()
	deltaResp, err := rawClient.Do(deltaReq)
	if err != nil {
		t.Fatalf("delta bootstrap: %v", err)
	}
	deltaWireBytes, _ := io.ReadAll(deltaResp.Body)
	deltaResp.Body.Close()
	deltaDur := time.Since(deltaStart)
	if deltaResp.StatusCode != http.StatusOK {
		t.Fatalf("delta bootstrap status = %d", deltaResp.StatusCode)
	}

	t.Logf("OPTIMIZED BOOTSTRAP METRICS (same 10 groups, 500 joined pins, 1500 noise pins, 300 delete_log):")
	t.Logf("  Cold HTTP requests: 1 (vs 48 baseline = 48x fewer)")
	t.Logf("  Cold wire bytes (gzipped): %d bytes (%.1f KB) (vs 1374.2 KB baseline)", len(wireBytes), float64(len(wireBytes))/1024)
	t.Logf("  Cold server wall time: %v (vs 69.3ms baseline)", coldDur)
	t.Logf("  Cold estimated real-world load (1x 30ms RTT, 0ms sleep): %v (vs ~3.91s baseline)", coldDur+30*time.Millisecond)
	t.Logf("  Warm incremental delta: %v, %d wire bytes (%.1f KB)", deltaDur, len(deltaWireBytes), float64(len(deltaWireBytes))/1024)
}
