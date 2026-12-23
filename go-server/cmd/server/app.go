package main

import (
	"log/slog"
	"net/http"
	"time"

	"github.com/go-chi/chi/v5"
	chimw "github.com/go-chi/chi/v5/middleware"

	"github.com/lrprojects/monaserver/internal/config"
	"github.com/lrprojects/monaserver/internal/db"
	genserver "github.com/lrprojects/monaserver/internal/gen/server"
	"github.com/lrprojects/monaserver/internal/handler"
	"github.com/lrprojects/monaserver/internal/middleware"
	"github.com/lrprojects/monaserver/internal/safelog"
	"github.com/lrprojects/monaserver/internal/service"
	"github.com/lrprojects/monaserver/internal/token"
)

type publicRouterDeps struct {
	cfg          *config.Config
	log          *slog.Logger
	q            *db.Queries
	tok          *token.Helper
	auth         *service.Auth
	mail         *service.Email
	emailLogin   *service.EmailLogin
	objects      *service.Object
	pinObjects   service.PinObjectStore
	reportConfig service.ReportServiceConfig
}

func newPublicRouter(d publicRouterDeps) http.Handler {
	cfg, q, tok, mailSvc, authSvc := d.cfg, d.q, d.tok, d.mail, d.auth
	guardSvc := service.NewGuard(q)
	userSvc := service.NewUser(q, d.objects, tok, authSvc, mailSvc)
	groupSvc := service.NewGroup(q, d.objects, userSvc)
	pinSvc := service.NewPin(q, d.pinObjects)
	memberSvc := service.NewMember(q, d.objects, groupSvc)
	likeSvc := service.NewLike(q)
	rankSvc := service.NewRanking(q)

	authServicer := handler.NewAuthServicer(authSvc, q, mailSvc)
	groupsServicer := handler.NewGroupsServicer(groupSvc, guardSvc)
	groupPinDesignCatalog := service.NewGroupPinDesignCatalogService(q)
	groupPinDesignsServicer := handler.NewGroupPinDesignsServicer(groupPinDesignCatalog, groupSvc, guardSvc)
	pinsServicer := handler.NewPinsServicer(pinSvc, groupSvc, guardSvc, q)
	membersServicer := handler.NewMembersServicer(memberSvc, guardSvc)
	likesServicer := handler.NewLikesServicer(likeSvc, guardSvc)
	rankingServicer := handler.NewRankingServicer(rankSvc)
	reportServicer := handler.NewReportServicer(mailSvc, q, d.reportConfig)
	usersServicer := handler.NewUsersServicer(userSvc, guardSvc, q)
	bootstrapServicer := handler.NewBootstrapServicer(userSvc, groupSvc, likeSvc, groupPinDesignCatalog, q)
	batchServicer := handler.NewBatchServicer(pinsServicer, usersServicer, groupsServicer, likesServicer, guardSvc)

	authCtrl := genserver.NewAuthAPIController(authServicer)
	groupsCtrl := genserver.NewGroupsAPIController(groupsServicer)
	groupPinDesignsCtrl := genserver.NewGroupPinDesignsAPIController(groupPinDesignsServicer, genserver.WithGroupPinDesignsAPIErrorHandler(handler.V3ErrorHandler))
	pinsCtrl := genserver.NewPinsAPIController(pinsServicer)
	galleryCtrl := genserver.NewGalleryAPIController(pinsServicer)
	membersCtrl := genserver.NewMembersAPIController(membersServicer)
	likesCtrl := genserver.NewLikesAPIController(likesServicer)
	rankingCtrl := genserver.NewRankingAPIController(rankingServicer)
	reportCtrl := genserver.NewReportAPIController(reportServicer)
	usersCtrl := genserver.NewUsersAPIController(usersServicer)
	bootstrapCtrl := genserver.NewBootstrapAPIController(bootstrapServicer)
	batchCtrl := genserver.NewBatchAPIController(batchServicer, genserver.WithBatchAPIErrorHandler(handler.BatchAPIErrorHandler))

	viewsH := handler.NewViews(q, tok, cfg.PublicWebURL(), authSvc.Security())

	r := chi.NewRouter()
	r.Use(safelog.RequestID)
	r.Use(middleware.TrustedRealIP(cfg.TrustedProxyCIDRs))
	r.Use(requestLogger(d.log))
	r.Use(recoverer(d.log))
	r.Use(chimw.Compress(5))
	r.Use(chimw.Timeout(30 * time.Second))
	r.Use(consumerCORS())

	r.Get("/public/api-docs", serveOpenAPISpec)
	r.Get("/public/api-docs/", serveOpenAPISpec)
	r.Get("/swagger-ui", serveSwaggerUI)

	r.Get("/", viewsH.Root)
	r.Get("/favicon.ico", viewsH.Favicon)
	r.Get("/public/favicon.ico", viewsH.Favicon)
	r.Get("/public/recover/{url}", viewsH.RecoverPassword)
	r.Get("/public/delete-account/code", viewsH.RequestDeleteCode)
	r.Get("/public/delete-account/{url}", viewsH.DeleteAccountView)
	r.Get("/public/email-confirmation/{url}", viewsH.EmailConfirmation)
	r.Get("/public/agb", viewsH.Agb)
	r.Get("/public/privacy-policy", viewsH.PrivacyPolicy)

	r.Group(func(r chi.Router) {
		registerRoutes(r, authCtrl, isPublicRoute)
		registerRoutes(r, authCtrl, isDeleteCodeRoute)
	})

	r.Group(func(r chi.Router) {
		r.Use(middleware.JWT(tok, authSvc))
		r.Use(middleware.RequireRole(middleware.RoleUser))
		r.Use(requireCompatibilityJSONFields)
		r.Use(validateCoupledQueryParameters)
		r.Use(unpagedWhenPageMissing)
		r.Use(validateBatchReadJSON)

		registerRoutes(r, groupsCtrl, alwaysTrue)
		registerRoutes(r, groupPinDesignsCtrl, alwaysTrue)
		registerRoutes(r.With(handler.CapturePinCreateIdempotency), pinsCtrl, alwaysTrue)
		registerRoutes(r, galleryCtrl, alwaysTrue)
		registerRoutes(r, membersCtrl, alwaysTrue)
		registerRoutes(r, likesCtrl, alwaysTrue)
		registerRoutes(r, rankingCtrl, alwaysTrue)
		registerRoutes(r.With(handler.CaptureReportRequest), reportCtrl, alwaysTrue)
		registerRoutes(r, usersCtrl, alwaysTrue)
		registerRoutes(r, bootstrapCtrl, alwaysTrue)
		registerRoutes(r, batchCtrl, alwaysTrue)
	})

	registerV3Routes(r, cfg, tok, authSvc, d.emailLogin, authSvc.Security(), service.NewAccountRecovery(q, authSvc.Security()))

	return r
}
