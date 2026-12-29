package main

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/lrprojects/monaserver/internal/config"
	"github.com/lrprojects/monaserver/internal/db"
	"github.com/lrprojects/monaserver/internal/service"
	"github.com/lrprojects/monaserver/internal/token"
)

const loggedSecret = "synthetic-secret"

func captureLogs(t *testing.T) *bytes.Buffer {
	t.Helper()
	logs := &bytes.Buffer{}
	original := slog.Default()
	slog.SetDefault(slog.New(slog.NewJSONHandler(logs, nil)))
	t.Cleanup(func() { slog.SetDefault(original) })
	return logs
}

func routersWithoutDatabase(t *testing.T) (public, admin http.Handler) {
	t.Helper()
	pool, err := db.NewPool(context.Background(), "postgres://tester@127.0.0.1:1/none?connect_timeout=1")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(pool.Close)
	q := db.New(pool)
	cfg := &config.Config{AccessTokenExpiry: time.Minute}
	tok := token.NewHelper("test-secret", time.Minute)
	public = newPublicRouter(publicRouterDeps{
		cfg: cfg, log: slog.Default(), q: q, tok: tok, auth: service.NewAuth(q, tok, cfg, nil),
	})
	return public, newAdminRouter(slog.Default(), q, nil, nil)
}

func TestRequestLogsNameTheRouteWithoutClientValues(t *testing.T) {
	logs := captureLogs(t)
	public, admin := routersWithoutDatabase(t)
	for _, test := range []struct {
		router             http.Handler
		method, path, want string
	}{
		{public, http.MethodGet, "/public/recover/" + loggedSecret, "GET /public/recover/{url}"},
		{public, http.MethodGet, "/public/email-confirmation/" + loggedSecret, "GET /public/email-confirmation/{url}"},
		{public, http.MethodGet, "/public/delete-account/" + loggedSecret, "GET /public/delete-account/{url}"},
		{public, http.MethodGet, "/api/v2/public/delete-code/" + loggedSecret, "GET /api/v2/public/delete-code/{username}"},
		{public, http.MethodGet, "/Public/recover/" + loggedSecret, "unmatched"},
		{public, http.MethodGet, "//public/recover/" + loggedSecret, "unmatched"},
		{public, "SYNTHETIC-SECRET", "/", "unmatched"},
		{admin, http.MethodGet, "/" + loggedSecret, "unmatched"},
		{admin, http.MethodGet, "/api/v3/admin/metrics", "GET /api/v3/admin/metrics"},
	} {
		logs.Reset()
		request := httptest.NewRequest(test.method, test.path+"?token="+loggedSecret, nil)
		request.Header.Set("X-Request-Id", loggedSecret)
		request.Header.Set("Referer", "https://example.com/"+loggedSecret)
		recorder := httptest.NewRecorder()
		test.router.ServeHTTP(recorder, request)

		if strings.Contains(strings.ToLower(logs.String()), loggedSecret) {
			t.Errorf("%s: the log contains a client value: %s", test.want, logs)
		}
		entries := logEntries(t, logs)
		entry := entries[len(entries)-1]
		if entry["msg"] != "request" || entry["operation"] != test.want || entry["status"] != float64(recorder.Code) ||
			entry["duration_ms"] == nil || entry["request_id"] == "" || entry["request_id"] == nil {
			t.Errorf("request entry = %v, want operation %q and status %d", entry, test.want, recorder.Code)
		}
	}
}

func TestRoutersLogPanicsWithoutTheirValue(t *testing.T) {
	logs := captureLogs(t)
	cfg := &config.Config{AccessTokenExpiry: time.Minute}
	tok := token.NewHelper("test-secret", time.Minute)
	for _, test := range []struct {
		router          http.Handler
		path, operation string
	}{
		{newPublicRouter(publicRouterDeps{cfg: cfg, log: slog.Default(), tok: tok, auth: service.NewAuth(nil, tok, cfg, nil)}),
			"/public/recover/" + loggedSecret, "GET /public/recover/{url}"},
		{newAdminRouter(slog.Default(), &db.Queries{}, nil, nil), "/api/v3/admin/metrics", "GET /api/v3/admin/metrics"},
	} {
		logs.Reset()
		recorder := httptest.NewRecorder()
		test.router.ServeHTTP(recorder, httptest.NewRequest(http.MethodGet, test.path, nil))
		if recorder.Code != http.StatusInternalServerError || strings.Contains(logs.String(), loggedSecret) {
			t.Errorf("%s: status = %d, log = %s", test.operation, recorder.Code, logs)
		}
		entries := logEntries(t, logs)
		if len(entries) != 2 || entries[0]["msg"] != "request panicked" || entries[0]["operation"] != test.operation ||
			!strings.Contains(logs.String(), "internal/") || entries[1]["status"] != float64(http.StatusInternalServerError) {
			t.Errorf("%s: log = %s, want the panic with its stack and then the request", test.operation, logs)
		}
	}
}

func TestRecovererHidesPanicValues(t *testing.T) {
	logs := captureLogs(t)
	for _, value := range []any{errors.New(loggedSecret), loggedSecret} {
		logs.Reset()
		recorder := httptest.NewRecorder()
		recoverer(slog.Default())(http.HandlerFunc(func(http.ResponseWriter, *http.Request) {
			panic(value)
		})).ServeHTTP(recorder, httptest.NewRequest(http.MethodGet, "/", nil))
		if recorder.Code != http.StatusInternalServerError || logs.Len() == 0 || strings.Contains(logs.String(), loggedSecret) {
			t.Errorf("status = %d, log = %s", recorder.Code, logs)
		}
	}
}

func TestRecovererLetsAbortedResponsesAbort(t *testing.T) {
	defer func() {
		if recovered := recover(); recovered != http.ErrAbortHandler {
			t.Fatalf("recovered = %v, want http.ErrAbortHandler", recovered)
		}
	}()
	recoverer(slog.Default())(http.HandlerFunc(func(http.ResponseWriter, *http.Request) {
		panic(http.ErrAbortHandler)
	})).ServeHTTP(httptest.NewRecorder(), httptest.NewRequest(http.MethodGet, "/", nil))
}

func logEntries(t *testing.T, logs *bytes.Buffer) []map[string]any {
	t.Helper()
	var entries []map[string]any
	for _, line := range bytes.Split(bytes.TrimSpace(logs.Bytes()), []byte("\n")) {
		var entry map[string]any
		if err := json.Unmarshal(line, &entry); err != nil {
			t.Fatalf("decode log line %q: %v", line, err)
		}
		entries = append(entries, entry)
	}
	return entries
}
