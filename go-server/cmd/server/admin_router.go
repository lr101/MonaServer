package main

import (
	"log/slog"
	"net/http"
	"time"

	"github.com/go-chi/chi/v5"
	chimw "github.com/go-chi/chi/v5/middleware"

	"github.com/lrprojects/monaserver/internal/db"
	genserver "github.com/lrprojects/monaserver/internal/gen/server"
	"github.com/lrprojects/monaserver/internal/handler"
	"github.com/lrprojects/monaserver/internal/service"
)

// newAdminRouter serves the admin API on its own listener. It has no login:
// whoever can reach the listener is an administrator, so it must only ever be
// exposed to the VPN. Keeping it off the public router means a proxy mistake
// on the public hostname cannot reach these routes.
//
// CrossOriginProtection stops other websites from sending mutations through an
// administrator's browser. No CORS headers are set, so they cannot read
// responses either.
func newAdminRouter(log *slog.Logger, q *db.Queries, emailLogin *service.EmailLogin, mail *service.Email, notifications *service.Notification) http.Handler {
	store := service.NewProductionAdminStore(q, mail)
	onError := handler.V3ErrorHandler

	r := chi.NewRouter()
	r.Use(chimw.RequestID)
	r.Use(chimw.Recoverer)
	r.Use(chimw.Timeout(30 * time.Second))
	r.Use(requestLogger(log))
	r.Use(http.NewCrossOriginProtection().Handler)

	registerRoutes(r, genserver.NewAdminAPIController(handler.NewAdminServicer(q, mail, notifications)), alwaysTrue)
	registerRoutes(r, genserver.NewAdminMetricsAPIController(
		handler.NewAdminMetricsServicer(q), genserver.WithAdminMetricsAPIErrorHandler(onError)), alwaysTrue)
	registerRoutes(r.With(handler.CaptureAdminUsersQuery), genserver.NewAdminUsersAPIController(
		handler.NewAdminUsersServicer(service.NewAdminUserService(store), emailLogin, service.NewAdminPasswordRecovery(q, mail)),
		genserver.WithAdminUsersAPIErrorHandler(onError)), alwaysTrue)
	registerRoutes(r, genserver.NewAdminCampaignsAPIController(
		handler.NewAdminCampaignsServicer(service.NewCampaignService(service.NewProductionCampaignStore(q))),
		genserver.WithAdminCampaignsAPIErrorHandler(onError)), alwaysTrue)
	registerRoutes(r, genserver.NewAdminReportsAPIController(
		handler.NewAdminReportsServicer(q), genserver.WithAdminReportsAPIErrorHandler(onError)), alwaysTrue)
	registerRoutes(r, genserver.NewAdminAuditAPIController(
		handler.NewAdminAuditServicer(service.NewAdminAuditService(store)), genserver.WithAdminAuditAPIErrorHandler(onError)), alwaysTrue)
	return r
}

// serveAdmin runs the admin listener. A failure is logged rather than fatal so
// it cannot take the consumer API down with it.
func serveAdmin(log *slog.Logger, addr string, admin http.Handler) {
	log.Info("admin server listening", "addr", addr)
	srv := &http.Server{Addr: addr, Handler: admin, ReadHeaderTimeout: 10 * time.Second}
	if err := srv.ListenAndServe(); err != nil {
		log.Error("admin server", "addr", addr, "err", err)
	}
}
