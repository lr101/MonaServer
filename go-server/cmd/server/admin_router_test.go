package main

import (
	"context"
	"encoding/json"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/go-chi/chi/v5"
	"github.com/google/uuid"

	"github.com/lrprojects/monaserver/internal/config"
	"github.com/lrprojects/monaserver/internal/db"
	genserver "github.com/lrprojects/monaserver/internal/gen/server"
	"github.com/lrprojects/monaserver/internal/service"
	"github.com/lrprojects/monaserver/internal/token"
)

type routerLoginLinkEnqueuer struct {
	requests []service.LoginLinkDeliveryRequest
}

func (e *routerLoginLinkEnqueuer) EnqueueLoginLink(_ context.Context, _ *db.Queries, request service.LoginLinkDeliveryRequest) (*uuid.UUID, error) {
	e.requests = append(e.requests, request)
	id := uuid.New()
	return &id, nil
}

// adminRoutePaths covers one route of every admin controller.
var adminRoutePaths = []struct{ method, path string }{
	{http.MethodGet, "/api/v3/admin/metrics"},
	{http.MethodGet, "/api/v3/admin/users"},
	{http.MethodGet, "/api/v3/admin/campaigns"},
	{http.MethodGet, "/api/v3/admin/reports"},
	{http.MethodGet, "/api/v3/admin/audit"},
	{http.MethodPost, "/api/v2/admin/mail"},
	{http.MethodPost, "/api/v2/admin/notification"},
}

func TestPublicRouterNeverServesAdminRoutes(t *testing.T) {
	r, consumerToken := newV3RuntimeRouter(t, &config.Config{WebAdminAPI: true, PublicEmailLogin: true})
	for _, route := range adminRoutePaths {
		request := httptest.NewRequest(route.method, route.path, strings.NewReader(`{}`))
		request.Header.Set("Authorization", "Bearer "+consumerToken)
		recorder := httptest.NewRecorder()
		r.ServeHTTP(recorder, request)
		if recorder.Code != http.StatusNotFound {
			t.Errorf("%s %s on the public router = %d, want 404", route.method, route.path, recorder.Code)
		}
	}
}

func TestAdminRouterRegistersEveryAdminController(t *testing.T) {
	admin := newAdminRouter(slog.New(slog.NewTextHandler(io.Discard, nil)), nil, nil, nil, nil)
	for _, route := range adminRoutePaths {
		if !admin.(chi.Router).Match(chi.NewRouteContext(), route.method, route.path) {
			t.Errorf("%s %s is not registered on the admin router", route.method, route.path)
		}
	}
}

func TestAdminRouterRejectsMutationsFromOtherWebsites(t *testing.T) {
	admin := newAdminRouter(slog.New(slog.NewTextHandler(io.Discard, nil)), nil, nil, nil, nil)
	send := func(headers map[string]string) *httptest.ResponseRecorder {
		request := httptest.NewRequest(http.MethodPost, "http://admin.example/api/v2/admin/mail",
			strings.NewReader(`{"mails":["person@example.com"],"subject":"subject","message":"message"}`))
		for name, value := range headers {
			request.Header.Set(name, value)
		}
		recorder := httptest.NewRecorder()
		admin.ServeHTTP(recorder, request)
		return recorder
	}
	for name, headers := range map[string]map[string]string{
		"fetch metadata": {"Sec-Fetch-Site": "cross-site", "Origin": "https://evil.example"},
		"sibling site":   {"Sec-Fetch-Site": "same-site", "Origin": "https://app.example"},
		"origin only":    {"Origin": "https://evil.example"},
	} {
		if recorder := send(headers); recorder.Code != http.StatusForbidden {
			t.Errorf("%s mutation = %d, want 403", name, recorder.Code)
		} else if recorder.Header().Get("Access-Control-Allow-Origin") != "" {
			t.Errorf("%s response allowed a cross-origin reader", name)
		}
	}
	// Mail is not configured here, so reaching the handler answers 503.
	if recorder := send(map[string]string{"Sec-Fetch-Site": "same-origin", "Origin": "https://admin.example"}); recorder.Code != http.StatusServiceUnavailable {
		t.Errorf("same-origin mutation = %d, want it to reach the handler", recorder.Code)
	}
}

type adminRouterFixture struct {
	t        *testing.T
	q        *db.Queries
	handler  http.Handler
	enqueuer *routerLoginLinkEnqueuer
}

func newAdminRouterFixture(t *testing.T) *adminRouterFixture {
	t.Helper()
	dsn := testDSN(t)
	if err := db.RunMigrations(dsn); err != nil {
		t.Fatalf("migrations: %v", err)
	}
	pool, err := db.NewPool(context.Background(), dsn)
	if err != nil {
		t.Fatalf("db pool: %v", err)
	}
	t.Cleanup(pool.Close)
	if _, err := pool.Exec(context.Background(), `TRUNCATE TABLE users, reports CASCADE`); err != nil {
		t.Fatalf("truncate: %v", err)
	}
	q := db.New(pool)
	enqueuer := &routerLoginLinkEnqueuer{}
	login := service.NewEmailLogin(q, service.NewAccountSecurity(q), token.NewHelper("admin-router-secret", time.Minute), service.EmailLoginConfig{
		HMACKeyID: "router-email-login-v1",
		HMACKey:   []byte("router-email-login-key"),
	}, enqueuer)
	return &adminRouterFixture{t: t, q: q, enqueuer: enqueuer,
		handler: newAdminRouter(slog.New(slog.NewTextHandler(io.Discard, nil)), q, login, nil, nil)}
}

func (f *adminRouterFixture) createUser(username, email string) uuid.UUID {
	f.t.Helper()
	id, err := f.q.CreateUser(context.Background(), username, "hash", nil, nil)
	if err != nil {
		f.t.Fatalf("create user: %v", err)
	}
	if _, err := f.q.Pool().Exec(context.Background(), `UPDATE users SET email = $1 WHERE id = $2`, email, id); err != nil {
		f.t.Fatalf("set email: %v", err)
	}
	return id
}

func (f *adminRouterFixture) send(method, path, body string, wantStatus int, into any) {
	f.t.Helper()
	recorder := httptest.NewRecorder()
	f.handler.ServeHTTP(recorder, httptest.NewRequest(method, path, strings.NewReader(body)))
	if recorder.Code != wantStatus {
		f.t.Fatalf("%s %s = %d, want %d; body = %s", method, path, recorder.Code, wantStatus, recorder.Body.String())
	}
	if into != nil {
		if err := json.Unmarshal(recorder.Body.Bytes(), into); err != nil {
			f.t.Fatalf("decode %s %s: %v; body = %s", method, path, err, recorder.Body.String())
		}
	}
}

func TestAdminRouterManagesUsersWithoutLogin(t *testing.T) {
	f := newAdminRouterFixture(t)
	alice := f.createUser("alice", "alice@example.com")
	f.createUser("bob", "bob@example.com")
	alicePath := "/api/v3/admin/users/" + alice.String()

	var details genserver.AdminUserDetailsDto
	f.send(http.MethodPost, alicePath+"/verify-email", "", http.StatusOK, &details)
	if !details.EmailVerified {
		t.Fatalf("verified user = %#v", details)
	}

	// An explicit false filter differs from an omitted one.
	var unverified, everyone genserver.AdminUserPageDto
	f.send(http.MethodGet, "/api/v3/admin/users?verifiedEmail=false", "", http.StatusOK, &unverified)
	f.send(http.MethodGet, "/api/v3/admin/users", "", http.StatusOK, &everyone)
	if len(unverified.Items) != 1 || unverified.Items[0].Username != "bob" || len(everyone.Items) != 2 {
		t.Fatalf("unverified = %#v, everyone = %#v", unverified.Items, everyone.Items)
	}

	var first, second genserver.AdminUserPageDto
	f.send(http.MethodGet, "/api/v3/admin/users?limit=1", "", http.StatusOK, &first)
	if len(first.Items) != 1 || first.NextCursor == nil {
		t.Fatalf("first page = %#v", first)
	}
	f.send(http.MethodGet, "/api/v3/admin/users?limit=1&cursor="+*first.NextCursor, "", http.StatusOK, &second)
	if len(second.Items) != 1 || second.Items[0].Id == first.Items[0].Id || second.NextCursor != nil {
		t.Fatalf("second page = %#v", second)
	}
	f.send(http.MethodGet, "/api/v3/admin/users?limit=101", "", http.StatusBadRequest, nil)

	f.send(http.MethodPost, alicePath+"/login-link", "", http.StatusAccepted, nil)
	if len(f.enqueuer.requests) != 1 || f.enqueuer.requests[0].AccountID != alice || f.enqueuer.requests[0].To != "alice@example.com" || len(f.enqueuer.requests[0].Code) != 6 {
		t.Fatalf("login link deliveries = %d, want one to alice", len(f.enqueuer.requests))
	}

	f.send(http.MethodGet, alicePath, "", http.StatusOK, &details)
	body, _ := json.Marshal(map[string]any{"expectedAuthGeneration": details.AuthGeneration, "username": "alice-renamed", "isAdmin": true, "pushOptedOut": true})
	f.send(http.MethodPatch, alicePath, string(body), http.StatusOK, &details)
	if details.Id != alice.String() || details.Username != "alice-renamed" || !details.IsAdmin || !details.PushOptedOut {
		t.Fatalf("updated user = %#v", details)
	}
	f.send(http.MethodPatch, alicePath, `{"expectedAuthGeneration":99,"username":"stale"}`, http.StatusConflict, nil)
	f.send(http.MethodGet, "/api/v3/admin/users/"+uuid.NewString(), "", http.StatusNotFound, nil)

	var metrics genserver.AdminMetricsDto
	f.send(http.MethodGet, "/api/v3/admin/metrics", "", http.StatusOK, &metrics)
	if metrics.TotalUsers != 2 || metrics.VerifiedUsers != 1 || len(metrics.Daily) != 30 {
		t.Fatalf("metrics = %#v", metrics)
	}
	var audit genserver.AdminAuditPageDto
	f.send(http.MethodGet, "/api/v3/admin/audit?targetUserId="+alice.String(), "", http.StatusOK, &audit)
	if len(audit.Items) < 2 || audit.Items[0].Action != "admin_user_updated" {
		t.Fatalf("audit = %#v, want the latest edit first", audit.Items)
	}
}

func TestAdminRouterManagesCampaignsAndReports(t *testing.T) {
	f := newAdminRouterFixture(t)
	reporter := f.createUser("reporter", "reporter@example.com")

	var campaign genserver.AdminCampaignDto
	f.send(http.MethodPost, "/api/v3/admin/campaigns", `{"name":"Router campaign","channel":"email","subject":"Hello","body":"Message","status":"draft"}`, http.StatusCreated, &campaign)
	if campaign.Revision != 1 || campaign.Name != "Router campaign" {
		t.Fatalf("created campaign = %#v", campaign)
	}
	f.send(http.MethodPost, "/api/v3/admin/campaigns", `{}`, http.StatusBadRequest, nil)
	f.send(http.MethodDelete, "/api/v3/admin/campaigns/"+campaign.Id, `{"expectedRevision":1}`, http.StatusNoContent, nil)

	report, err := service.NewReportService(f.q).Submit(context.Background(), service.ReportSubmission{ReporterID: reporter, Body: "router report"})
	if err != nil {
		t.Fatalf("submit report: %v", err)
	}
	var reports genserver.AdminReportPageDto
	f.send(http.MethodGet, "/api/v3/admin/reports?limit=1", "", http.StatusOK, &reports)
	if len(reports.Items) != 1 || reports.Items[0].Text != "router report" {
		t.Fatalf("reports = %#v", reports.Items)
	}
	var updated genserver.AdminReportDto
	f.send(http.MethodPatch, "/api/v3/admin/reports/"+report.ID.String(), `{"expectedRevision":1,"status":"resolved","note":"handled"}`, http.StatusOK, &updated)
	if updated.Status != genserver.RESOLVED || len(updated.Notes) != 1 {
		t.Fatalf("updated report = %#v", updated)
	}
}
