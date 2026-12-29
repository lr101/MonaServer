package main

import (
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"strings"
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
	return "https://objects.example.com/monaserver/" + key +
		"?X-Amz-Algorithm=AWS4-HMAC-SHA256&X-Amz-Credential=AKIAEXAMPLE%2F20261222%2Fus-east-1%2Fs3%2Faws4_request" +
		"&X-Amz-Date=20261222T110000Z&X-Amz-Expires=3600&X-Amz-SignedHeaders=host" +
		"&X-Amz-Signature=0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef", nil
}

func seedBootstrapFixture(t *testing.T, srvURL string, q *db.Queries) (userID uuid.UUID, accessToken string, joinedGroupIDs []uuid.UUID) {
	t.Helper()
	ctx := context.Background()

	signupBody := `{"name":"bench_user","password":"password123","email":"bench@example.test"}`
	resp, err := http.Post(srvURL+"/api/v2/public/signup", "application/json", strings.NewReader(signupBody))
	if err != nil {
		t.Fatalf("signup: %v", err)
	}
	resp.Body.Close()

	var uid uuid.UUID
	if err := q.Pool().QueryRow(ctx,
		`UPDATE users SET email_confirmed = TRUE, account_activated = TRUE WHERE username = 'bench_user' RETURNING id`,
	).Scan(&uid); err != nil {
		t.Fatalf("activate user: %v", err)
	}

	loginResp, err := http.Post(srvURL+"/api/v2/public/login", "application/json", strings.NewReader(`{"username":"bench_user","password":"password123"}`))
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

func TestBootstrapInitialLoad(t *testing.T) {
	srv, q := buildTestServerWithPinStore(t, presignMockStore{})
	defer srv.Close()

	uid, tok, groupIDs := seedBootstrapFixture(t, srv.URL, q)

	rawClient := &http.Client{
		Timeout:   30 * time.Second,
		Transport: &http.Transport{DisableCompression: true},
	}

	unauthResp, err := rawClient.Get(srv.URL + "/api/v3/sync/bootstrap")
	if err != nil {
		t.Fatalf("unauth request: %v", err)
	}
	unauthResp.Body.Close()
	if unauthResp.StatusCode != http.StatusUnauthorized {
		t.Fatalf("unauthenticated status = %d, want 401", unauthResp.StatusCode)
	}

	req, err := http.NewRequest("GET", srv.URL+"/api/v3/sync/bootstrap", nil)
	if err != nil {
		t.Fatalf("new req: %v", err)
	}
	req.Header.Set("Authorization", "Bearer "+tok)
	req.Header.Set("Accept-Encoding", "gzip")

	resp, err := rawClient.Do(req)
	if err != nil {
		t.Fatalf("bootstrap request: %v", err)
	}
	wireBytes, err := io.ReadAll(resp.Body)
	resp.Body.Close()
	if err != nil {
		t.Fatalf("read body: %v", err)
	}
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("bootstrap status = %d: %s", resp.StatusCode, string(wireBytes))
	}
	if resp.Header.Get("Content-Encoding") != "gzip" {
		t.Fatalf("Content-Encoding = %q, want gzip", resp.Header.Get("Content-Encoding"))
	}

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
		Pins          []struct {
			Id             string `json:"id"`
			Image          string `json:"image"`
			ImageThumbnail string `json:"imageThumbnail"`
		} `json:"pins"`
		ProfilePinIds []string `json:"profilePinIds"`
		DeletedPins   []string `json:"deletedPins"`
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
	for i := range 30 {
		if dto.Pins[i].Image == "" || dto.Pins[i].ImageThumbnail == "" {
			t.Fatalf("pin[%d] missing presigned image/thumbnail URLs: %+v", i, dto.Pins[i])
		}
	}
	if dto.Pins[30].Image != "" || dto.Pins[30].ImageThumbnail != "" {
		t.Fatalf("pin[30] should omit presigned URLs beyond bootstrap limit: %+v", dto.Pins[30])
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

	deltaReq, _ := http.NewRequest("GET", srv.URL+"/api/v3/sync/bootstrap?since="+dto.SyncCursor.Format(time.RFC3339Nano), nil)
	deltaReq.Header.Set("Authorization", "Bearer "+tok)
	deltaReq.Header.Set("Accept-Encoding", "gzip")
	deltaResp, err := rawClient.Do(deltaReq)
	if err != nil {
		t.Fatalf("delta bootstrap: %v", err)
	}
	deltaResp.Body.Close()
	if deltaResp.StatusCode != http.StatusOK {
		t.Fatalf("delta bootstrap status = %d", deltaResp.StatusCode)
	}
}
