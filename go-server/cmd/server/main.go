package main

import (
	"bytes"
	"context"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log/slog"
	"net"
	"net/http"
	"os"
	"strings"
	"sync"
	"time"

	"github.com/go-chi/chi/v5"
	"github.com/go-chi/cors"
	"github.com/google/uuid"

	"github.com/lrprojects/monaserver/internal/config"
	"github.com/lrprojects/monaserver/internal/db"
	genapi "github.com/lrprojects/monaserver/internal/gen/api"
	genserver "github.com/lrprojects/monaserver/internal/gen/server"
	"github.com/lrprojects/monaserver/internal/handler"
	"github.com/lrprojects/monaserver/internal/middleware"
	"github.com/lrprojects/monaserver/internal/safelog"
	"github.com/lrprojects/monaserver/internal/scheduler"
	"github.com/lrprojects/monaserver/internal/service"
	"github.com/lrprojects/monaserver/internal/token"
)

func main() {
	log := slog.New(slog.NewJSONHandler(os.Stdout, nil))
	slog.SetDefault(log)

	if len(os.Args) > 1 && os.Args[1] == "healthcheck" {
		if err := runHealthcheck(); err != nil {
			log.Error("healthcheck failed", safelog.Err(err))
			os.Exit(1)
		}
		return
	}

	cfg, err := config.Load()
	must(err, "load config")
	reportConfig, err := newReportServiceConfig(cfg)
	must(err, "report config")

	ctx := context.Background()
	must(db.RunMigrations(cfg.DatabaseURL), "migrations")

	pool, err := db.NewPool(ctx, cfg.DatabaseURL)
	must(err, "db pool")
	defer pool.Close()

	q := db.New(pool)
	tok, err := token.NewEphemeralHelper(cfg.AccessTokenExpiry)
	must(err, "generate JWT signing key")
	mailSvc := newMailService(cfg)
	authSvc := service.NewAuth(q, tok, cfg, mailSvc)
	emailLogin, emailWorker, err := newEmailLoginRuntime(cfg, q, authSvc.Security(), tok, mailSvc)
	must(err, "email login runtime")
	if emailWorker != nil {
		emailWorker.Start(ctx)
		defer func() {
			shutdownCtx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
			defer cancel()
			if err := emailWorker.Shutdown(shutdownCtx); err != nil {
				log.Error("email delivery worker shutdown", safelog.Err(err))
			}
		}()
	}

	objSvc := initObjectService(ctx, cfg, log, 30*time.Second)
	if objSvc != nil {
		go service.NewObjectCleanup(q, objSvc).Run(ctx, time.Minute)
	}
	notifSvc := service.NewNotification(ctx, cfg.FirebaseConfigPath)

	seasonSvc := service.NewSeason(q)

	sched := scheduler.New()
	_ = sched.AddWeeklyNotification(func(c context.Context) {
		targets, err := q.FindUsersWithNewPins(c)
		if err != nil {
			log.Error("weekly notification query", safelog.Err(err))
			return
		}
		failed := 0
		for _, t := range targets {
			if err := sendWeeklyNotification(c, notifSvc, q, t); err != nil {
				failed++
				log.Warn("weekly notification failed; token cleared", safelog.Err(err))
			}
		}
		log.Info("weekly notifications finished", "sent", len(targets)-failed, "failed", failed)
	})
	_ = sched.AddMonthlySeason(func(c context.Context) {
		now := time.Now()
		if now.Day() != daysInMonth(now) {
			return
		}
		result, err := seasonSvc.CreateMonth(c, now)
		if err != nil {
			log.Error("season: create", safelog.Err(err))
			return
		}
		log.Info("monthly season created", "season", result.Number, "users", result.Users, "groups", result.Groups)
	})
	sched.Start()
	defer sched.Stop()

	r := newPublicRouter(publicRouterDeps{
		cfg: cfg, log: log, q: q, tok: tok, auth: authSvc, mail: mailSvc,
		emailLogin: emailLogin, objects: objSvc, pinObjects: objSvc, reportConfig: reportConfig,
	})

	if cfg.WebAdminAPI {
		go serveAdmin(log, cfg.AdminListenAddr, newAdminRouter(log, q, emailLogin, mailSvc))
	}

	addr := ":" + cfg.Port
	log.Info("server listening", "addr", addr)
	srv := &http.Server{Addr: addr, Handler: r, ReadHeaderTimeout: 10 * time.Second, IdleTimeout: 120 * time.Second}
	if err := srv.ListenAndServe(); err != nil {
		log.Error("server", safelog.Err(err))
		os.Exit(1)
	}
}

func initObjectService(ctx context.Context, cfg *config.Config, log *slog.Logger, retryInterval time.Duration) *service.Object {
	if cfg.RustfsEndpoint == "" {
		return nil
	}
	o, err := service.NewObject(cfg.RustfsEndpoint, cfg.RustfsExternalEndpoint,
		cfg.RustfsAccessKey, cfg.RustfsSecretKey,
		cfg.RustfsBucket, cfg.RustfsUseSSL, cfg.RustfsExternalUseSSL, cfg.RustfsURLExpiry)
	if err != nil {
		log.Error("rustfs init", safelog.Err(err))
		return nil
	}
	if retryInterval <= 0 {
		retryInterval = 30 * time.Second
	}
	go ensureObjectBucket(ctx, o, cfg.RustfsBucket, log, retryInterval)
	return o
}

func ensureObjectBucket(ctx context.Context, obj *service.Object, bucket string, log *slog.Logger, retryInterval time.Duration) {
	for {
		if err := obj.EnsureBucket(ctx); err == nil {
			log.Info("rustfs ready", "bucket", bucket)
			return
		} else {
			log.Warn("rustfs ensure bucket", safelog.Err(err))
		}

		timer := time.NewTimer(retryInterval)
		select {
		case <-ctx.Done():
			if !timer.Stop() {
				<-timer.C
			}
			return
		case <-timer.C:
		}
	}
}

func runHealthcheck() error {
	port := os.Getenv("PORT")
	if port == "" {
		port = "8080"
	}
	return checkHealth(&http.Client{Timeout: 2 * time.Second}, "http://127.0.0.1:"+port+"/public/api-docs")
}

func checkHealth(client *http.Client, target string) error {
	response, err := client.Get(target)
	if err != nil {
		return fmt.Errorf("healthcheck request failed: %w", err)
	}
	defer response.Body.Close()
	if response.StatusCode != http.StatusOK {
		return safelog.Message("the server did not answer with status 200")
	}
	return nil
}

func newMailService(cfg *config.Config) *service.Email {
	if cfg.MailHost == "" {
		return nil
	}
	return service.NewEmail(cfg, nil)
}

func decodeKey(raw string) []byte {
	raw = strings.TrimSpace(raw)
	if raw == "" {
		return nil
	}
	if decoded, err := hex.DecodeString(raw); err == nil && len(decoded) > 0 {
		return decoded
	}
	if decoded, err := base64.RawStdEncoding.DecodeString(raw); err == nil && len(decoded) > 0 {
		return decoded
	}
	if decoded, err := base64.StdEncoding.DecodeString(raw); err == nil && len(decoded) > 0 {
		return decoded
	}
	return []byte(raw)
}

func newReportServiceConfig(cfg *config.Config) (service.ReportServiceConfig, error) {
	if cfg == nil {
		return service.ReportServiceConfig{}, errors.New("config is nil")
	}
	reportConfig := service.ReportServiceConfig{
		HMACKey:   decodeKey(cfg.ReportHMACKey),
		HMACKeyID: cfg.ReportHMACKeyID,
	}
	if err := reportConfig.Validate(); err != nil {
		return service.ReportServiceConfig{}, err
	}
	return reportConfig, nil
}

func registerRoutes(r chi.Router, ctrl genserver.Router, pred func(string) bool) {
	for _, route := range ctrl.OrderedRoutes() {
		if pred(route.Pattern) {
			r.Method(route.Method, route.Pattern, route.HandlerFunc)
		}
	}
}

func consumerCORS() func(http.Handler) http.Handler {
	return cors.Handler(cors.Options{
		AllowedOrigins:   []string{"*"},
		AllowedMethods:   []string{"GET", "POST", "PUT", "DELETE", "OPTIONS"},
		AllowedHeaders:   []string{"*"},
		AllowCredentials: false,
		MaxAge:           600,
	})
}

func registerV3Routes(r chi.Router, cfg *config.Config, tok *token.Helper, lookup middleware.UserLookup, emailLogin *service.EmailLogin, emailSecurity *service.AccountSecurity, recovery *service.AccountRecovery) {
	publicAuthCtrl := genserver.NewPublicAuthAPIController(handler.NewPublicAuthServicer(emailLogin, recovery), genserver.WithPublicAuthAPIErrorHandler(handler.PublicAuthV3ErrorHandler))
	sessionAuthCtrl := genserver.NewSessionAuthAPIController(handler.NewSessionAuthServicer(emailSecurity), genserver.WithSessionAuthAPIErrorHandler(handler.PublicAuthV3ErrorHandler))

	registerRoutes(r, publicAuthCtrl, isRecoveryRoute)

	r.Group(func(r chi.Router) {
		r.Use(v3FeatureFlag(cfg.PublicEmailLogin))
		r.Use(func(next http.Handler) http.Handler {
			return http.HandlerFunc(func(w http.ResponseWriter, request *http.Request) {
				clientIP := request.RemoteAddr
				if host, _, err := net.SplitHostPort(clientIP); err == nil {
					clientIP = host
				}
				next.ServeHTTP(w, request.WithContext(service.WithEmailLoginClientIP(request.Context(), clientIP)))
			})
		})
		registerRoutes(r, publicAuthCtrl, func(pattern string) bool { return !isRecoveryRoute(pattern) })
	})

	r.Group(func(r chi.Router) {
		r.Use(v3FeatureFlag(cfg.PublicEmailLogin))
		r.Use(middleware.JWT(tok, lookup))
		r.Use(middleware.RequireRole(middleware.RoleUser))
		registerRoutes(r, sessionAuthCtrl, alwaysTrue)
	})
}

func v3FeatureFlag(enabled bool) func(http.Handler) http.Handler {
	if enabled {
		return func(next http.Handler) http.Handler { return next }
	}
	return handler.UnavailableV3Middleware
}

func isPublicRoute(pattern string) bool {
	switch pattern {
	case "/api/v2/public/login",
		"/api/v2/public/signup",
		"/api/v2/public/refresh",
		"/api/v2/public/recover":
		return true
	}
	return false
}

func isRecoveryRoute(pattern string) bool {
	return pattern == "/api/v3/public/auth/recovery/complete"
}

func isDeleteCodeRoute(pattern string) bool {
	return strings.HasPrefix(pattern, "/api/v2/public/delete-code/")
}

func alwaysTrue(_ string) bool { return true }

func validateBatchReadJSON(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Method != http.MethodPost || r.URL.Path != "/api/v3/batch" {
			next.ServeHTTP(w, r)
			return
		}
		body, err := io.ReadAll(http.MaxBytesReader(w, r.Body, 1<<20))
		if err != nil || !json.Valid(body) {
			http.Error(w, http.StatusText(http.StatusBadRequest), http.StatusBadRequest)
			return
		}
		r.Body = io.NopCloser(bytes.NewReader(body))
		next.ServeHTTP(w, r)
	})
}

func unpagedWhenPageMissing(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		query := r.URL.Query()
		if !query.Has("page") {
			query.Set("size", "0")
			r.URL.RawQuery = query.Encode()
		}
		next.ServeHTTP(w, r)
	})
}

func validateCoupledQueryParameters(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		query := r.URL.Query()
		invalidGroupFilter := r.URL.Path == "/api/v2/groups" && query.Has("withUser") != query.Has("userId")
		invalidMapPoint := r.URL.Path == "/api/v2/map" && query.Has("latitude") != query.Has("longitude")
		invalidPinCursor := r.URL.Path == "/api/v2/pins" &&
			query.Has("beforeCreationDate") != query.Has("beforeId")
		if invalidGroupFilter || invalidMapPoint || invalidPinCursor {
			http.Error(w, "coupled query parameters must be provided together", http.StatusBadRequest)
			return
		}
		next.ServeHTTP(w, r)
	})
}

func requireCompatibilityJSONFields(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		var required []string
		if r.Method == http.MethodPost {
			switch r.URL.Path {
			case "/api/v2/groups":
				required = []string{"description", "name", "groupAdmin", "profileImage", "visibility"}
			case "/api/v2/pins":
				required = []string{"image", "latitude", "longitude", "userId", "groupId"}
			}
		}
		if len(required) == 0 {
			next.ServeHTTP(w, r)
			return
		}
		body, err := io.ReadAll(r.Body)
		if err != nil {
			http.Error(w, "invalid request body", http.StatusBadRequest)
			return
		}
		r.Body = io.NopCloser(bytes.NewReader(body))
		missing, ok := findMissingTopLevelJSONField(body, required)
		if !ok {
			next.ServeHTTP(w, r)
			return
		}
		if missing != "" {
			http.Error(w, "required field is missing: "+missing, http.StatusBadRequest)
			return
		}
		next.ServeHTTP(w, r)
	})
}

func findMissingTopLevelJSONField(body []byte, required []string) (string, bool) {
	i := skipJSONSpace(body, 0)
	if i >= len(body) || body[i] != '{' {
		return "", false
	}
	i = skipJSONSpace(body, i+1)
	found := make([]bool, len(required))
	if i < len(body) && body[i] == '}' {
		i = skipJSONSpace(body, i+1)
		if i != len(body) {
			return "", false
		}
		return required[0], true
	}
	for i < len(body) {
		if body[i] != '"' {
			return "", false
		}
		keyStart := i + 1
		keyEnd, hasEscape, ok := scanJSONStringEnd(body, i)
		if !ok {
			return "", false
		}
		var key string
		if !hasEscape {
			key = string(body[keyStart : keyEnd-1])
		} else if err := json.Unmarshal(body[i:keyEnd], &key); err != nil {
			return "", false
		}
		for idx, req := range required {
			if key == req {
				found[idx] = true
				break
			}
		}
		i = skipJSONSpace(body, keyEnd)
		if i >= len(body) || body[i] != ':' {
			return "", false
		}
		i = skipJSONSpace(body, i+1)
		next, ok := skipJSONValue(body, i)
		if !ok {
			return "", false
		}
		i = skipJSONSpace(body, next)
		if i >= len(body) {
			return "", false
		}
		if body[i] == ',' {
			i = skipJSONSpace(body, i+1)
			continue
		}
		if body[i] == '}' {
			i = skipJSONSpace(body, i+1)
			if i != len(body) {
				return "", false
			}
			for idx, req := range required {
				if !found[idx] {
					return req, true
				}
			}
			return "", true
		}
		return "", false
	}
	return "", false
}

func skipJSONSpace(b []byte, i int) int {
	for i < len(b) {
		switch b[i] {
		case ' ', '\t', '\r', '\n':
			i++
		default:
			return i
		}
	}
	return i
}

func scanJSONStringEnd(b []byte, start int) (int, bool, bool) {
	hasEscape := false
	for i := start + 1; i < len(b); i++ {
		c := b[i]
		if c == '"' {
			return i + 1, hasEscape, true
		}
		if c == '\\' {
			hasEscape = true
			i++
			if i >= len(b) {
				return 0, false, false
			}
		} else if c < 0x20 {
			return 0, false, false
		}
	}
	return 0, false, false
}

func skipJSONValue(b []byte, i int) (int, bool) {
	if i >= len(b) {
		return 0, false
	}
	switch b[i] {
	case '"':
		end, _, ok := scanJSONStringEnd(b, i)
		return end, ok
	case '{', '[':
		depth := 0
		for j := i; j < len(b); j++ {
			switch b[j] {
			case '"':
				end, _, ok := scanJSONStringEnd(b, j)
				if !ok {
					return 0, false
				}
				j = end - 1
			case '{', '[':
				depth++
			case '}', ']':
				depth--
				if depth == 0 {
					return j + 1, true
				}
			}
		}
		return 0, false
	default:
		j := i
		for j < len(b) {
			switch b[j] {
			case ',', '}', ']', ' ', '\t', '\r', '\n':
				if j == i {
					return 0, false
				}
				return j, true
			}
			j++
		}
		return j, j > i
	}
}

type notificationSender interface {
	SendToToken(context.Context, string, string, string) error
}

type firebaseTokenClearer interface {
	UpdateUserFirebaseToken(context.Context, uuid.UUID, *string) error
}

func sendWeeklyNotification(ctx context.Context, sender notificationSender, clearer firebaseTokenClearer, target db.NotificationTarget) error {
	body := fmt.Sprintf("You are missing out on %d new post(s) since you were gone!", target.PinCount)
	if err := sender.SendToToken(ctx, target.FirebaseToken, "See what you have missed", body); err != nil {
		return errors.Join(err, clearer.UpdateUserFirebaseToken(ctx, target.UserID, nil))
	}
	return nil
}

var (
	openAPISpecOnce sync.Once
	openAPISpecJSON []byte
	openAPISpecErr  error
)

func serveOpenAPISpec(w http.ResponseWriter, _ *http.Request) {
	openAPISpecOnce.Do(func() {
		spec, err := genapi.GetSpec()
		if err != nil {
			openAPISpecErr = err
			return
		}
		openAPISpecJSON, openAPISpecErr = spec.MarshalJSON()
	})
	if openAPISpecErr != nil {
		http.Error(w, openAPISpecErr.Error(), http.StatusInternalServerError)
		return
	}
	w.Header().Set("Content-Type", "application/json")
	_, _ = w.Write(openAPISpecJSON)
}

func serveSwaggerUI(w http.ResponseWriter, _ *http.Request) {
	w.Header().Set("Content-Type", "text/html; charset=utf-8")
	_, _ = w.Write([]byte(`<!DOCTYPE html>
<html><head><title>Stick-It API</title>
<link rel="stylesheet" href="https://unpkg.com/swagger-ui-dist@5/swagger-ui.css">
</head><body>
<div id="swagger-ui"></div>
<script src="https://unpkg.com/swagger-ui-dist@5/swagger-ui-bundle.js"></script>
<script>
  window.ui = SwaggerUIBundle({ url: "/public/api-docs", dom_id: "#swagger-ui" });
</script>
</body></html>`))
}

func daysInMonth(t time.Time) int {
	return time.Date(t.Year(), t.Month()+1, 0, 0, 0, 0, 0, t.Location()).Day()
}

func must(err error, step safelog.Message) {
	if err != nil {
		slog.Error("server startup failed", "step", step, safelog.Err(err))
		os.Exit(1)
	}
}

func requestLogger(log *slog.Logger) func(http.Handler) http.Handler {
	return func(next http.Handler) http.Handler {
		return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			start := time.Now()
			ww := &statusWriter{ResponseWriter: w, status: http.StatusOK}
			next.ServeHTTP(ww, r)
			log.Info("request", safelog.Request(r.Context()),
				"status", ww.status, "duration_ms", time.Since(start).Milliseconds())
		})
	}
}

func recoverer(log *slog.Logger) func(http.Handler) http.Handler {
	return func(next http.Handler) http.Handler {
		return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			defer func() {
				recovered := recover()
				if recovered == nil {
					return
				}
				if recovered == http.ErrAbortHandler {
					panic(recovered)
				}
				log.Error("request panicked", safelog.Request(r.Context()), safelog.Panic(recovered))
				if r.Header.Get("Connection") != "Upgrade" {
					w.WriteHeader(http.StatusInternalServerError)
				}
			}()
			next.ServeHTTP(w, r)
		})
	}
}

type statusWriter struct {
	http.ResponseWriter
	status int
}

func (sw *statusWriter) WriteHeader(code int) {
	sw.status = code
	sw.ResponseWriter.WriteHeader(code)
}
