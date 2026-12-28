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
	"github.com/lrprojects/monaserver/internal/safelog"
	"github.com/lrprojects/monaserver/internal/service"
)

func newAdminRouter(log *slog.Logger, q *db.Queries, emailLogin *service.EmailLogin, mail *service.Email) http.Handler {
	store := service.NewProductionAdminStore(q, mail)
	onError := handler.V3ErrorHandler

	r := chi.NewRouter()
	r.Use(safelog.RequestID)
	r.Use(requestLogger(log))
	r.Use(recoverer(log))
	r.Use(chimw.Compress(5))
	r.Use(chimw.Timeout(30 * time.Second))
	r.Use(http.NewCrossOriginProtection().Handler)

	registerRoutes(r, genserver.NewAdminMetricsAPIController(
		handler.NewAdminMetricsServicer(q), genserver.WithAdminMetricsAPIErrorHandler(onError)), alwaysTrue)
	registerRoutes(r.With(handler.CaptureAdminUsersQuery), genserver.NewAdminUsersAPIController(
		handler.NewAdminUsersServicer(service.NewAdminUserService(store), emailLogin, service.NewAdminPasswordRecovery(q, mail)),
		genserver.WithAdminUsersAPIErrorHandler(onError)), alwaysTrue)
	registerRoutes(r, genserver.NewAdminCampaignsAPIController(
		handler.NewAdminCampaignsServicer(service.NewCampaignService(service.NewProductionCampaignStore(q))),
		genserver.WithAdminCampaignsAPIErrorHandler(onError)), alwaysTrue)
	registerRoutes(r, genserver.NewAdminReportsAPIController(
		handler.NewAdminReportsServicer(q, service.NewReportService(q, service.ReportServiceConfig{})), genserver.WithAdminReportsAPIErrorHandler(onError)), alwaysTrue)
	registerRoutes(r, genserver.NewAdminAuditAPIController(
		handler.NewAdminAuditServicer(service.NewAdminAuditService(store)), genserver.WithAdminAuditAPIErrorHandler(onError)), alwaysTrue)
	return r
}

func serveAdmin(log *slog.Logger, addr string, admin http.Handler) {
	log.Info("admin server listening", "addr", addr)
	srv := &http.Server{Addr: addr, Handler: admin, ReadHeaderTimeout: 10 * time.Second, IdleTimeout: 120 * time.Second}
	if err := srv.ListenAndServe(); err != nil {
		log.Error("admin server", "addr", addr, safelog.Err(err))
	}
}
