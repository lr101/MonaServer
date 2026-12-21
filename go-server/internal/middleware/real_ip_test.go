package middleware

import (
	"net/http"
	"net/http/httptest"
	"testing"
)

func TestTrustedRealIPRejectsSpoofedForwardedHeaders(t *testing.T) {
	var got string
	next := http.HandlerFunc(func(_ http.ResponseWriter, r *http.Request) {
		got = remoteHost(r.RemoteAddr)
	})
	h := TrustedRealIP("10.0.0.0/8")(next)

	untrusted := httptest.NewRequest(http.MethodGet, "/", nil)
	untrusted.RemoteAddr = "192.0.2.40:1234"
	untrusted.Header.Set("X-Forwarded-For", "198.51.100.7")
	h.ServeHTTP(httptest.NewRecorder(), untrusted)
	if got != "192.0.2.40" {
		t.Fatalf("untrusted forwarded client = %q, want direct peer", got)
	}

	trusted := httptest.NewRequest(http.MethodGet, "/", nil)
	trusted.RemoteAddr = "10.0.0.8:1234"
	trusted.Header.Set("X-Forwarded-For", "198.51.100.7, 10.0.0.8")
	h.ServeHTTP(httptest.NewRecorder(), trusted)
	if got != "198.51.100.7" {
		t.Fatalf("trusted forwarded client = %q, want client address", got)
	}

	trustedRealIP := httptest.NewRequest(http.MethodGet, "/", nil)
	trustedRealIP.RemoteAddr = "10.0.0.8:1234"
	trustedRealIP.Header.Set("X-Real-IP", "198.51.100.8")
	h.ServeHTTP(httptest.NewRecorder(), trustedRealIP)
	if got != "198.51.100.8" {
		t.Fatalf("trusted X-Real-IP client = %q, want client address", got)
	}

	directRealIPSpoof := httptest.NewRequest(http.MethodGet, "/", nil)
	directRealIPSpoof.RemoteAddr = "192.0.2.41:1234"
	directRealIPSpoof.Header.Set("X-Real-IP", "198.51.100.9")
	h.ServeHTTP(httptest.NewRecorder(), directRealIPSpoof)
	if got != "192.0.2.41" {
		t.Fatalf("direct X-Real-IP client = %q, want direct peer", got)
	}

	malformed := httptest.NewRequest(http.MethodGet, "/", nil)
	malformed.RemoteAddr = "10.0.0.8:1234"
	malformed.Header.Set("X-Forwarded-For", "not-an-ip")
	h.ServeHTTP(httptest.NewRecorder(), malformed)
	if got != "10.0.0.8" {
		t.Fatalf("malformed forwarded client = %q, want direct peer", got)
	}
}
