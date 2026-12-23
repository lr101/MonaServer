package main

import (
	"context"
	"io"
	"net/http"
	"net/url"
	"regexp"
	"testing"

	"github.com/google/uuid"
)

func TestEndpointPasswordResetFromEmailedLink(t *testing.T) {
	srv, q := buildTestServerWithQuery(t)
	anon := &apiClient{base: srv.URL}
	auth := anon.signup(t, "reset_owner", "old-password")
	if err := q.ConfirmUserEmail(context.Background(), uuid.MustParse(auth.UserID)); err != nil {
		t.Fatal(err)
	}

	requested := anon.do(t, "GET", "/api/v2/public/recover?"+url.Values{"username": {"reset_owner"}}.Encode(), nil)
	requested.Body.Close()
	if requested.StatusCode != http.StatusOK {
		t.Fatalf("request reset: %d", requested.StatusCode)
	}
	var link string
	if err := q.Pool().QueryRow(context.Background(), "SELECT reset_password_url FROM users WHERE id = $1", auth.UserID).Scan(&link); err != nil {
		t.Fatal(err)
	}

	page := anon.do(t, "GET", "/public/recover/"+link, nil)
	html, err := io.ReadAll(page.Body)
	page.Body.Close()
	if err != nil {
		t.Fatal(err)
	}
	token := regexp.MustCompile(`id="token" value="([^"]+)"`).FindSubmatch(html)
	action := regexp.MustCompile(`fetch\("([^"]+)"`).FindSubmatch(html)
	if token == nil || action == nil {
		t.Fatalf("reset page has no token or submit URL: %s", html)
	}

	saved := anon.do(t, "POST", string(action[1]), map[string]any{"token": string(token[1]), "password": "new-password"})
	saved.Body.Close()
	if saved.StatusCode != http.StatusNoContent {
		t.Fatalf("submit new password: %d, want 204", saved.StatusCode)
	}
	for password, want := range map[string]int{"new-password": http.StatusOK, "old-password": http.StatusBadRequest} {
		login := anon.do(t, "POST", "/api/v2/public/login", map[string]any{"username": "reset_owner", "password": password})
		login.Body.Close()
		if login.StatusCode != want {
			t.Errorf("login with %s: %d, want %d", password, login.StatusCode, want)
		}
	}
}
