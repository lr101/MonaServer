package service

import (
	"strings"
	"testing"

	"github.com/lrprojects/monaserver/internal/config"
)

// TestViewLinkNoDoubleDomain verifies email links are built directly from the
// canonical public web host, without a wrapper or duplicate domain.
func TestViewLinkNoDoubleDomain(t *testing.T) {
	cases := []struct {
		host, route, token, want string
	}{
		{"https://app.example.com", "/public/recover/", "abc123",
			"https://app.example.com/public/recover/abc123"},
		{"https://app.example.com/", "/public/delete-account/", "tok", // trailing slash trimmed
			"https://app.example.com/public/delete-account/tok"},
		{"https://app.example.com", "/public/email-confirmation/", "xyz",
			"https://app.example.com/public/email-confirmation/xyz"},
	}
	for _, c := range cases {
		e := NewEmail(&config.Config{WebHost: c.host}, nil)
		got := e.viewLink(c.route, c.token)
		if got != c.want {
			t.Errorf("viewLink(%q, %q) = %q, want %q", c.host, c.token, got, c.want)
		}
		if strings.Contains(got, "?c=") {
			t.Errorf("link must not contain the ?c= wrapper: %q", got)
		}
		if strings.Count(got, "://") != 1 {
			t.Errorf("domain must appear exactly once: %q", got)
		}
	}
}

func TestViewLinkIgnoresLegacyAppURLs(t *testing.T) {
	t.Setenv("WEB_HOST", "")
	t.Setenv("APP_URL", "https://legacy-api.example.com")
	t.Setenv("APP_REDIRECT_URL", "https://legacy-redirect.example.com")
	cfg, err := config.Load()
	if err != nil {
		t.Fatalf("load config: %v", err)
	}
	e := NewEmail(cfg, nil)
	got := e.viewLink("/public/recover/", "abc123")
	want := "/public/recover/abc123"
	if got != want {
		t.Fatalf("view link = %q, want %q", got, want)
	}
}

func TestViewLinkAddsHTTPSForBareWebHost(t *testing.T) {
	e := NewEmail(&config.Config{WebHost: "app.example.com/"}, nil)
	got := e.viewLink("/public/recover/", "abc123")
	want := "https://app.example.com/public/recover/abc123"
	if got != want {
		t.Fatalf("view link = %q, want %q", got, want)
	}
}

// TestActionEmailRendersDirectLink verifies the layout embeds the direct link
// (button + fallback) and greets the user, with no ?c= wrapper.
func TestActionEmailRendersDirectLink(t *testing.T) {
	const url = "https://app.example.com/public/recover/tok"
	document := actionEmail(actionEmailData{
		Heading: "Reset your password", Name: "alice",
		Intro: "intro text", Button: "Reset password", URL: url, Note: "note",
	})
	html := renderDocument(t, document)
	if got := strings.Count(html, `href="`+url+`"`); got != 2 {
		t.Fatalf("email links to the page %d times, want a button and a fallback", got)
	}
	for _, body := range []string{html, document.PlainText()} {
		if strings.Contains(body, "?c=") {
			t.Fatal("email must not contain the ?c= double-domain wrapper")
		}
		for _, want := range []string{url, "Hi alice,", "Reset password", "intro text", "note"} {
			if !strings.Contains(body, want) {
				t.Fatalf("email has no %q: %s", want, body)
			}
		}
	}
}

// TestActionEmailUsesAppOrange checks destructive emails use the shared app
// accent and can surface an optional code.
func TestActionEmailUsesAppOrange(t *testing.T) {
	document := actionEmail(actionEmailData{
		Heading: "Delete your account", Name: "bob",
		Intro: "intro", Button: "Delete account",
		URL:  "https://app.example.com/public/delete-account/tok",
		Code: "123456", Note: "note",
	})
	html := renderDocument(t, document)
	if !strings.Contains(html, "background-color:"+emailButton) {
		t.Fatal("destructive email should use the app orange accent colour")
	}
	if !strings.Contains(html, "123456") || !strings.Contains(document.PlainText(), "123456") {
		t.Fatal("email should display the provided code")
	}
}
