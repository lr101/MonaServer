package main

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/go-chi/chi/v5"
	"github.com/google/uuid"

	"github.com/lrprojects/monaserver/internal/config"
	genserver "github.com/lrprojects/monaserver/internal/gen/server"
	"github.com/lrprojects/monaserver/internal/token"
)

type v3RouteLookup struct {
	usernames map[uuid.UUID]string
}

func (l v3RouteLookup) GetUsername(_ context.Context, id uuid.UUID) (string, error) {
	username, ok := l.usernames[id]
	if !ok {
		return "", http.ErrNoCookie
	}
	return username, nil
}

func newV3RuntimeRouter(t *testing.T, cfg *config.Config) (http.Handler, string) {
	t.Helper()
	consumerID := uuid.New()
	tok := token.NewHelper("runtime-test-secret", time.Minute)
	consumerToken, err := tok.GenerateAccessToken(consumerID)
	if err != nil {
		t.Fatalf("generate consumer token: %v", err)
	}
	lookup := v3RouteLookup{usernames: map[uuid.UUID]string{
		consumerID: "consumer",
	}}
	r := chi.NewRouter()
	registerV3Routes(r, cfg, tok, lookup, nil, nil, nil)
	return r, consumerToken
}

func TestV3DisabledFeaturesCannotExecutePlaceholderMutations(t *testing.T) {
	r, _ := newV3RuntimeRouter(t, &config.Config{})
	tests := []struct {
		name   string
		method string
		path   string
		body   string
	}{
		{
			name:   "public email link request",
			method: http.MethodPost,
			path:   "/api/v3/public/auth/email-link/request",
			body:   `{"email":"person@example.com"}`,
		},
		{
			name:   "own session revoke",
			method: http.MethodPost,
			path:   "/api/v3/auth/session/revoke",
			body:   `{"refreshToken":"opaque-refresh-token"}`,
		},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			req := httptest.NewRequest(tt.method, tt.path, strings.NewReader(tt.body))
			recorder := httptest.NewRecorder()
			r.ServeHTTP(recorder, req)
			assertV3RuntimeError(t, recorder, http.StatusServiceUnavailable, "feature_unavailable")
			if recorder.Code >= http.StatusOK && recorder.Code < http.StatusMultipleChoices {
				t.Fatalf("disabled route returned successful status %d", recorder.Code)
			}
		})
	}
}

func TestV3ValidationErrorsUseBadRequestEnvelope(t *testing.T) {
	t.Run("public malformed JSON", func(t *testing.T) {
		r, _ := newV3RuntimeRouter(t, &config.Config{PublicEmailLogin: true})
		request := httptest.NewRequest(http.MethodPost, "/api/v3/public/auth/email-link/request", strings.NewReader(`{"email":"person@example.com","secret":"raw-token"}`))
		recorder := httptest.NewRecorder()
		r.ServeHTTP(recorder, request)
		raw := recorder.Body.String()
		assertV3RuntimeError(t, recorder, http.StatusBadRequest, "invalid_request")
		assertNoSecretEcho(t, raw, "raw-token")
	})

	t.Run("public missing required field", func(t *testing.T) {
		r, _ := newV3RuntimeRouter(t, &config.Config{PublicEmailLogin: true})
		request := httptest.NewRequest(http.MethodPost, "/api/v3/public/auth/email-link/request", strings.NewReader(`{}`))
		recorder := httptest.NewRecorder()
		r.ServeHTTP(recorder, request)
		assertV3RuntimeError(t, recorder, http.StatusBadRequest, "invalid_request")
	})

	t.Run("own session malformed JSON", func(t *testing.T) {
		r, consumerToken := newV3RuntimeRouter(t, &config.Config{PublicEmailLogin: true})
		request := httptest.NewRequest(http.MethodPost, "/api/v3/auth/session/revoke", strings.NewReader(`{"refreshToken":"raw-refresh-token"`))
		request.Header.Set("Authorization", "Bearer "+consumerToken)
		recorder := httptest.NewRecorder()
		r.ServeHTTP(recorder, request)
		raw := recorder.Body.String()
		assertV3RuntimeError(t, recorder, http.StatusBadRequest, "invalid_request")
		assertNoSecretEcho(t, raw, "raw-refresh-token")
	})
}

func TestV3OwnSessionRequiresBearerAuthentication(t *testing.T) {
	r, consumerToken := newV3RuntimeRouter(t, &config.Config{PublicEmailLogin: true})

	req := httptest.NewRequest(http.MethodPost, "/api/v3/auth/session/revoke", strings.NewReader(`{"refreshToken":"opaque-refresh-token"}`))
	recorder := httptest.NewRecorder()
	r.ServeHTTP(recorder, req)
	assertLegacyRuntimeError(t, recorder, http.StatusUnauthorized, "missing bearer token")

	req = httptest.NewRequest(http.MethodPost, "/api/v3/auth/session/revoke", strings.NewReader(`{"refreshToken":"opaque-refresh-token"}`))
	req.Header.Set("Authorization", "Bearer "+consumerToken)
	recorder = httptest.NewRecorder()
	r.ServeHTTP(recorder, req)
	assertV3RuntimeError(t, recorder, http.StatusServiceUnavailable, "feature_unavailable")
}

func TestV3EmailLoginCodeExchangeIsPublicAndRegistered(t *testing.T) {
	r, _ := newV3RuntimeRouter(t, &config.Config{PublicEmailLogin: true})
	request := httptest.NewRequest(
		http.MethodPost,
		"/api/v3/public/auth/email-code/exchange",
		strings.NewReader(`{"email":"person@example.com","identifierType":"email","code":"A2B4C6"}`),
	)
	recorder := httptest.NewRecorder()
	r.ServeHTTP(recorder, request)
	assertV3RuntimeError(t, recorder, http.StatusServiceUnavailable, "feature_unavailable")
}

func assertV3RuntimeError(t *testing.T, recorder *httptest.ResponseRecorder, wantStatus int, wantCode string) {
	t.Helper()
	if recorder.Code != wantStatus {
		t.Fatalf("status = %d, want %d; body = %s", recorder.Code, wantStatus, recorder.Body.String())
	}
	var body genserver.ApiErrorDto
	if err := json.NewDecoder(recorder.Body).Decode(&body); err != nil {
		t.Fatalf("decode v3 error: %v", err)
	}
	if body.Code != wantCode {
		t.Fatalf("error code = %q, want %q", body.Code, wantCode)
	}
}

func assertLegacyRuntimeError(t *testing.T, recorder *httptest.ResponseRecorder, wantStatus int, wantMessage string) {
	t.Helper()
	if recorder.Code != wantStatus {
		t.Fatalf("status = %d, want %d; body = %s", recorder.Code, wantStatus, recorder.Body.String())
	}
	var body map[string]string
	if err := json.NewDecoder(recorder.Body).Decode(&body); err != nil {
		t.Fatalf("decode legacy error: %v", err)
	}
	if body["error"] != wantMessage {
		t.Fatalf("legacy error = %q, want %q", body["error"], wantMessage)
	}
}

func assertNoSecretEcho(t *testing.T, response, secret string) {
	t.Helper()
	if strings.Contains(response, secret) {
		t.Fatalf("v3 validation error echoed secret %q: %s", secret, response)
	}
}
