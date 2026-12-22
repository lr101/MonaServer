package main

import (
	"fmt"
	"net/http"
	"testing"
	"time"
)

// Public group content is visible without membership on every read path that
// user and group profiles use.
func TestEndpointPublicGroupPinsForNonMember(t *testing.T) {
	srv, _ := buildTestServerWithPinStore(t, newMemoryPinObjectStore())
	defer srv.Close()
	anon := &apiClient{base: srv.URL}
	auth := anon.signup(t, "public_owner", "pw123")
	owner := &apiClient{base: srv.URL, bearer: auth.AccessToken}
	viewerAuth := anon.signup(t, "public_viewer", "pw123")
	viewer := &apiClient{base: srv.URL, bearer: viewerAuth.AccessToken}
	group := owner.createGroup(t, auth.UserID, "gallery_public", 0)
	resp := owner.do(t, "POST", "/api/v2/pins", map[string]any{"image": testImageBase64, "latitude": 48.137, "longitude": 11.576, "creationDate": time.Now().UTC().Format(time.RFC3339), "userId": auth.UserID, "groupId": group})
	if resp.StatusCode != http.StatusCreated {
		t.Fatalf("create: %d", resp.StatusCode)
	}
	var pin map[string]any
	decode(t, resp, &pin)
	resp.Body.Close()
	pinID := fmt.Sprint(pin["id"])

	for _, path := range []string{
		"/api/v2/gallery/photos?userId=" + auth.UserID,
		"/api/v2/gallery/photos?groupId=" + group,
		"/api/v2/pins?userId=" + auth.UserID,
		"/api/v2/pins?groupId=" + group,
	} {
		resp = viewer.do(t, "GET", path, nil)
		var page struct {
			Items []map[string]any `json:"items"`
		}
		if resp.StatusCode != http.StatusOK {
			t.Fatalf("%s: %d", path, resp.StatusCode)
		}
		decode(t, resp, &page)
		resp.Body.Close()
		if len(page.Items) != 1 {
			t.Fatalf("%s: got %d items, want 1", path, len(page.Items))
		}
	}
	for _, path := range []string{
		"/api/v2/groups/" + group,
		"/api/v2/pins/" + pinID,
		"/api/v2/pins/" + pinID + "/photos",
	} {
		resp = viewer.do(t, "GET", path, nil)
		resp.Body.Close()
		if resp.StatusCode != http.StatusOK {
			t.Fatalf("%s: %d", path, resp.StatusCode)
		}
	}
}
