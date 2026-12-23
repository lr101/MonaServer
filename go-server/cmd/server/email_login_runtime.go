package main

import (
	"net"
	"net/url"
	"strings"
	"time"

	"github.com/lrprojects/monaserver/internal/config"
	"github.com/lrprojects/monaserver/internal/db"
	"github.com/lrprojects/monaserver/internal/jobs"
	"github.com/lrprojects/monaserver/internal/safelog"
	"github.com/lrprojects/monaserver/internal/service"
	"github.com/lrprojects/monaserver/internal/token"
)

const (
	defaultEmailLoginTokenTTL = 15 * time.Minute
	maxEmailLoginTokenTTL     = 24 * time.Hour
)

func newEmailLoginRuntime(cfg *config.Config, q *db.Queries, security *service.AccountSecurity, tok *token.Helper, mail *service.Email) (*service.EmailLogin, *jobs.Worker, error) {
	if cfg == nil || !cfg.PublicEmailLogin {
		return nil, nil, nil
	}
	if q == nil || security == nil || tok == nil || mail == nil ||
		len(decodeKey(cfg.EmailLoginHMACKey)) < 32 || strings.TrimSpace(cfg.EmailLoginHMACKeyID) == "" ||
		strings.TrimSpace(cfg.EmailDeliveryKeyID) == "" || strings.TrimSpace(cfg.EmailLoginCallbackURL) == "" ||
		strings.TrimSpace(cfg.MailFrom) == "" || len(cfg.EmailLoginCallbackURL) > service.MaxEmailLoginCallbackURLBytes {
		return nil, nil, safelog.Message("email login requires database, SMTP, callback URL, and explicit keys")
	}
	callback, err := url.Parse(cfg.EmailLoginCallbackURL)
	if err != nil || callback.Hostname() == "" ||
		(callback.Scheme != "https" && (callback.Scheme != "http" || !isLoopbackHost(callback.Hostname()))) ||
		(callback.Fragment != "/email-login/callback" && callback.Fragment != "/email-login/callback?token=") {
		return nil, nil, safelog.Message("email login callback URL must be an HTTPS Flutter web callback")
	}
	tokenTTL := cfg.EmailLoginTokenTTL
	if tokenTTL == 0 {
		tokenTTL = defaultEmailLoginTokenTTL
	}
	if tokenTTL < 0 || tokenTTL > maxEmailLoginTokenTTL {
		return nil, nil, safelog.Message("email login token lifetime must be greater than zero and no more than 24 hours")
	}
	ring, err := service.NewDeliveryKeyRing(map[string][]byte{
		cfg.EmailDeliveryKeyID: decodeKey(cfg.EmailDeliveryKey),
	}, cfg.EmailDeliveryKeyID, maxEmailLoginTokenTTL)
	if err != nil {
		return nil, nil, err
	}
	login := service.NewEmailLogin(q, security, tok, service.EmailLoginConfig{
		HMACKeyID:          cfg.EmailLoginHMACKeyID,
		HMACKey:            decodeKey(cfg.EmailLoginHMACKey),
		LoginTokenTTL:      tokenTTL,
		DeliveryPayloadTTL: tokenTTL,
		CallbackURL:        cfg.EmailLoginCallbackURL,
		DeliveryKeyRing:    ring,
	}, nil)
	attempts := service.NewValidatedDeliveryAttemptStore(q, q, ring, nil)
	dispatcher := service.NewDeliveryDispatcher(attempts, ring, service.NewEmailDelivery(service.NewSMTPEmailProvider(mail)), nil)
	worker := jobs.NewWorker(q, jobs.Config{Kinds: []string{service.KindEmailDelivery}})
	if err := service.RegisterDeliveryHandlers(worker, dispatcher); err != nil {
		return nil, nil, err
	}
	return login, worker, nil
}

func isLoopbackHost(host string) bool {
	return host == "localhost" || (net.ParseIP(host) != nil && net.ParseIP(host).IsLoopback())
}
