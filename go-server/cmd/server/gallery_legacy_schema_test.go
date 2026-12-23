package main

import (
	"context"
	"net/http"
	"testing"
	"time"
)

// Databases created by the former Spring server can lack the unused
// pins.image column. No gallery read may depend on it.
func TestEndpointGalleryWithoutLegacyPinImageColumn(t *testing.T) {
	srv, q := buildTestServerWithPinStore(t, newMemoryPinObjectStore())
	defer srv.Close()
	ctx := context.Background()
	if _, err := q.Pool().Exec(ctx, "ALTER TABLE pins DROP COLUMN IF EXISTS image"); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() {
		if _, err := q.Pool().Exec(ctx, "ALTER TABLE pins ADD COLUMN IF NOT EXISTS image oid"); err != nil {
			t.Error(err)
		}
	})
	anon := &apiClient{base: srv.URL}
	auth := anon.signup(t, "legacy_owner", "pw123")
	owner := &apiClient{base: srv.URL, bearer: auth.AccessToken}
	empty := owner.createGroup(t, auth.UserID, "legacy_empty", 0)
	group := owner.createGroup(t, auth.UserID, "legacy_gallery", 0)
	resp := owner.do(t, "POST", "/api/v2/pins", map[string]any{"image": testImageBase64, "latitude": 48.137, "longitude": 11.576, "creationDate": time.Now().UTC().Format(time.RFC3339), "userId": auth.UserID, "groupId": group})
	resp.Body.Close()
	if resp.StatusCode != http.StatusCreated {
		t.Fatalf("create: %d", resp.StatusCode)
	}
	for path, want := range map[string]int{
		"/api/v2/gallery/photos?groupId=" + empty:      0,
		"/api/v2/gallery/photos?groupId=" + group:      1,
		"/api/v2/gallery/photos?userId=" + auth.UserID: 1,
	} {
		resp := owner.do(t, "GET", path, nil)
		var page struct {
			Items []map[string]any `json:"items"`
		}
		if resp.StatusCode != http.StatusOK {
			resp.Body.Close()
			t.Errorf("%s: %d", path, resp.StatusCode)
			continue
		}
		decode(t, resp, &page)
		resp.Body.Close()
		if len(page.Items) != want {
			t.Errorf("%s: got %d items, want %d", path, len(page.Items), want)
		}
	}
}
