package config

import (
	"strings"
	"time"

	"github.com/spf13/viper"
)

type Config struct {
	// Server
	Port    string `mapstructure:"PORT"`
	WebHost string `mapstructure:"WEB_HOST"`

	// Database
	DatabaseURL string `mapstructure:"DATABASE_URL"`

	// JWT
	AccessTokenExpiry     time.Duration `mapstructure:"TOKEN_ACCESS_EXPIRY"`
	RefreshTokenExpiry    time.Duration `mapstructure:"TOKEN_REFRESH_EXPIRY"`
	MaxLoginAttempts      int           `mapstructure:"APP_MAX_LOGIN_ATTEMPTS"`
	PublicEmailLogin      bool          `mapstructure:"PUBLIC_EMAIL_LOGIN"`
	EmailLoginTokenTTL    time.Duration `mapstructure:"EMAIL_LOGIN_TOKEN_TTL"`
	EmailLoginHMACKey     string        `mapstructure:"EMAIL_LOGIN_HMAC_KEY"`
	EmailLoginHMACKeyID   string        `mapstructure:"EMAIL_LOGIN_HMAC_KEY_ID"`
	EmailDeliveryKey      string        `mapstructure:"EMAIL_DELIVERY_KEY"`
	EmailDeliveryKeyID    string        `mapstructure:"EMAIL_DELIVERY_KEY_ID"`
	EmailLoginCallbackURL string        `mapstructure:"EMAIL_LOGIN_CALLBACK_URL"`
	WebAdminAPI           bool          `mapstructure:"WEB_ADMIN_API"`

	// AdminListenAddr is the private admin listener. It has no login, so it
	// must only be reachable from the VPN.
	AdminListenAddr string `mapstructure:"ADMIN_LISTEN_ADDR"`

	// ReportHMACKey keys the report submission quotas.
	ReportHMACKey   string `mapstructure:"REPORT_HMAC_KEY"`
	ReportHMACKeyID string `mapstructure:"REPORT_HMAC_KEY_ID"`

	TrustedProxyCIDRs string `mapstructure:"TRUSTED_PROXY_CIDRS"`

	// RustFS / object storage
	RustfsEndpoint         string        `mapstructure:"RUSTFS_ENDPOINT"`
	RustfsExternalEndpoint string        `mapstructure:"RUSTFS_EXTERNAL_ENDPOINT"`
	RustfsAccessKey        string        `mapstructure:"RUSTFS_ACCESS_KEY"`
	RustfsSecretKey        string        `mapstructure:"RUSTFS_SECRET_KEY"`
	RustfsBucket           string        `mapstructure:"RUSTFS_BUCKET"`
	RustfsUseSSL           bool          `mapstructure:"RUSTFS_USE_SSL"`
	RustfsExternalUseSSL   bool          `mapstructure:"RUSTFS_EXTERNAL_USE_SSL"`
	RustfsURLExpiry        time.Duration `mapstructure:"RUSTFS_URL_EXPIRY"`

	// Mail
	MailHost     string `mapstructure:"MAIL_HOST"`
	MailPort     int    `mapstructure:"MAIL_PORT"`
	MailUsername string `mapstructure:"MAIL_USERNAME"`
	MailPassword string `mapstructure:"MAIL_PASSWORD"`
	MailFrom     string `mapstructure:"MAIL_FROM"`

	// Firebase
	FirebaseConfigPath string `mapstructure:"FIREBASE_CONFIG_PATH"`
}

func Load() (*Config, error) {
	v := viper.New()
	v.AutomaticEnv()

	// Viper's Unmarshal does not consult AutomaticEnv unless keys have been
	// bound or seeded; explicitly bind every tag used below.
	for _, k := range []string{
		"PORT", "WEB_HOST", "DATABASE_URL",
		"TOKEN_ACCESS_EXPIRY", "TOKEN_REFRESH_EXPIRY",
		"APP_MAX_LOGIN_ATTEMPTS",
		"PUBLIC_EMAIL_LOGIN", "EMAIL_LOGIN_TOKEN_TTL", "EMAIL_LOGIN_HMAC_KEY", "EMAIL_LOGIN_HMAC_KEY_ID",
		"EMAIL_DELIVERY_KEY", "EMAIL_DELIVERY_KEY_ID", "EMAIL_LOGIN_CALLBACK_URL", "WEB_ADMIN_API",
		"ADMIN_LISTEN_ADDR", "TRUSTED_PROXY_CIDRS",
		"RUSTFS_ENDPOINT", "RUSTFS_EXTERNAL_ENDPOINT",
		"RUSTFS_ACCESS_KEY", "RUSTFS_SECRET_KEY",
		"RUSTFS_BUCKET", "RUSTFS_USE_SSL", "RUSTFS_EXTERNAL_USE_SSL", "RUSTFS_URL_EXPIRY",
		"MAIL_HOST", "MAIL_PORT", "MAIL_USERNAME", "MAIL_PASSWORD", "MAIL_FROM",
		"FIREBASE_CONFIG_PATH",
	} {
		_ = v.BindEnv(k)
	}
	// Deployments created before the admin login was removed supply the report
	// key under its old name.
	_ = v.BindEnv("REPORT_HMAC_KEY", "REPORT_HMAC_KEY", "ADMIN_SESSION_HMAC_KEY")
	_ = v.BindEnv("REPORT_HMAC_KEY_ID", "REPORT_HMAC_KEY_ID", "ADMIN_SESSION_HMAC_KEY_ID")

	v.SetDefault("PORT", "8080")
	v.SetDefault("TOKEN_ACCESS_EXPIRY", 15*time.Minute)
	v.SetDefault("TOKEN_REFRESH_EXPIRY", 365*24*time.Hour)
	v.SetDefault("APP_MAX_LOGIN_ATTEMPTS", 10)
	v.SetDefault("PUBLIC_EMAIL_LOGIN", false)
	v.SetDefault("EMAIL_LOGIN_TOKEN_TTL", 15*time.Minute)
	v.SetDefault("WEB_ADMIN_API", true)
	v.SetDefault("ADMIN_LISTEN_ADDR", "127.0.0.1:8090")
	v.SetDefault("RUSTFS_BUCKET", "monaserver")
	v.SetDefault("RUSTFS_USE_SSL", false)
	v.SetDefault("RUSTFS_URL_EXPIRY", 60*time.Minute)
	v.SetDefault("MAIL_PORT", 587)

	var cfg Config
	if err := v.Unmarshal(&cfg); err != nil {
		return nil, err
	}
	if !v.IsSet("RUSTFS_EXTERNAL_USE_SSL") {
		cfg.RustfsExternalUseSSL = cfg.RustfsUseSSL
	}
	return &cfg, nil
}

// PublicWebURL returns WEB_HOST as a URL, defaulting bare hostnames to HTTPS.
func (c *Config) PublicWebURL() string {
	if c == nil {
		return ""
	}
	webURL := strings.TrimSpace(c.WebHost)
	if webURL == "" {
		return ""
	}
	if !strings.Contains(webURL, "://") {
		webURL = "https://" + strings.Trim(webURL, "/")
	}
	return strings.TrimRight(strings.TrimSpace(webURL), "/")
}
