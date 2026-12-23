package config

import (
	"bytes"
	"log/slog"
	"os"
	"strings"
	"testing"
)

func TestLoadIgnoresLegacyMinioObjectStorageVariables(t *testing.T) {
	for _, name := range []string{
		"RUSTFS_ENDPOINT",
		"RUSTFS_EXTERNAL_ENDPOINT",
		"RUSTFS_ACCESS_KEY",
		"RUSTFS_SECRET_KEY",
		"RUSTFS_BUCKET",
		"RUSTFS_USE_SSL",
		"RUSTFS_EXTERNAL_USE_SSL",
	} {
		t.Setenv(name, "")
	}
	t.Setenv("MINIO_ENDPOINT", "minio.internal:9000")
	t.Setenv("MINIO_EXTERNAL_ENDPOINT", "objects.example.com")
	t.Setenv("MINIO_ACCESS_KEY", "legacy-access")
	t.Setenv("MINIO_SECRET_KEY", "legacy-secret")
	t.Setenv("MINIO_BUCKET", "legacy-bucket")
	t.Setenv("MINIO_USE_SSL", "true")
	t.Setenv("MINIO_EXTERNAL_USE_SSL", "false")

	cfg, err := Load()
	if err != nil {
		t.Fatalf("load config: %v", err)
	}
	if cfg.RustfsEndpoint != "" || cfg.RustfsExternalEndpoint != "" ||
		cfg.RustfsAccessKey != "" || cfg.RustfsSecretKey != "" || cfg.RustfsBucket != "monaserver" ||
		cfg.RustfsUseSSL || cfg.RustfsExternalUseSSL {
		t.Fatalf("legacy MINIO variables affected RustFS configuration: %+v", cfg)
	}
}

func TestPublicWebURLUsesWebHost(t *testing.T) {
	cases := []struct {
		name string
		host string
		want string
	}{
		{name: "hostname", host: " app.example.com/ ", want: "https://app.example.com"},
		{name: "full URL", host: " http://app.example.com/ ", want: "http://app.example.com"},
		{name: "unset", want: ""},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			cfg := &Config{WebHost: tc.host}
			if got := cfg.PublicWebURL(); got != tc.want {
				t.Fatalf("PublicWebURL() = %q, want %q", got, tc.want)
			}
		})
	}
}

func TestLoadUsesSeparateExternalObjectStorageTLS(t *testing.T) {
	t.Setenv("RUSTFS_USE_SSL", "false")
	t.Setenv("RUSTFS_EXTERNAL_USE_SSL", "true")

	cfg, err := Load()
	if err != nil {
		t.Fatalf("load config: %v", err)
	}
	if cfg.RustfsUseSSL {
		t.Fatal("expected internal RustFS TLS to remain disabled")
	}
	if !cfg.RustfsExternalUseSSL {
		t.Fatal("expected external RustFS TLS to be enabled independently")
	}
}

func TestLoadReadsRustfsObjectStorageVariables(t *testing.T) {
	t.Setenv("RUSTFS_ENDPOINT", "rustfs.internal:9000")
	t.Setenv("RUSTFS_EXTERNAL_ENDPOINT", "objects.example.com")
	t.Setenv("RUSTFS_ACCESS_KEY", "access")
	t.Setenv("RUSTFS_SECRET_KEY", "secret")
	t.Setenv("RUSTFS_BUCKET", "bucket")
	t.Setenv("RUSTFS_USE_SSL", "true")

	cfg, err := Load()
	if err != nil {
		t.Fatalf("load config: %v", err)
	}
	if cfg.RustfsEndpoint != "rustfs.internal:9000" || cfg.RustfsExternalEndpoint != "objects.example.com" || cfg.RustfsAccessKey != "access" || cfg.RustfsSecretKey != "secret" || cfg.RustfsBucket != "bucket" || !cfg.RustfsUseSSL {
		t.Fatalf("RustFS variables were not loaded: %+v", cfg)
	}
}

func TestLoadReadsWebHost(t *testing.T) {
	t.Setenv("WEB_HOST", "app.example.com")

	cfg, err := Load()
	if err != nil {
		t.Fatalf("load config: %v", err)
	}
	if cfg.WebHost != "app.example.com" {
		t.Fatalf("WEB_HOST = %q, want app.example.com", cfg.WebHost)
	}
}

func TestLoadReadsV3FeatureFlags(t *testing.T) {
	t.Setenv("PUBLIC_EMAIL_LOGIN", "true")
	t.Setenv("WEB_ADMIN_API", "true")

	cfg, err := Load()
	if err != nil {
		t.Fatalf("load config: %v", err)
	}
	if !cfg.PublicEmailLogin || !cfg.WebAdminAPI {
		t.Fatalf("v3 feature flags were not loaded: %+v", cfg)
	}
}

func TestLoadDisablesWebAdminAPIFromEnvironment(t *testing.T) {
	t.Setenv("WEB_ADMIN_API", "false")

	cfg, err := Load()
	if err != nil {
		t.Fatalf("load config: %v", err)
	}
	if cfg.WebAdminAPI {
		t.Fatal("WEB_ADMIN_API=false was not preserved")
	}
}

func TestLoadEnablesPrivateAdminListenerByDefault(t *testing.T) {
	previous, present := os.LookupEnv("WEB_ADMIN_API")
	if err := os.Unsetenv("WEB_ADMIN_API"); err != nil {
		t.Fatalf("unset WEB_ADMIN_API: %v", err)
	}
	t.Cleanup(func() {
		if present {
			_ = os.Setenv("WEB_ADMIN_API", previous)
		} else {
			_ = os.Unsetenv("WEB_ADMIN_API")
		}
	})

	cfg, err := Load()
	if err != nil {
		t.Fatalf("load config: %v", err)
	}
	if !cfg.WebAdminAPI {
		t.Fatal("WEB_ADMIN_API default disabled the admin listener")
	}
	if cfg.AdminListenAddr != "127.0.0.1:8090" {
		t.Fatalf("admin listener default = %q, want loopback only", cfg.AdminListenAddr)
	}
}

func TestLoadReadsReportHMACKeyWithLegacyFallback(t *testing.T) {
	t.Setenv("ADMIN_SESSION_HMAC_KEY", "legacy-key")
	t.Setenv("ADMIN_SESSION_HMAC_KEY_ID", "legacy-id")
	cfg, err := Load()
	if err != nil {
		t.Fatalf("load legacy config: %v", err)
	}
	if cfg.ReportHMACKey != "legacy-key" || cfg.ReportHMACKeyID != "legacy-id" {
		t.Fatalf("legacy report key was not used: key=%q id=%q", cfg.ReportHMACKey, cfg.ReportHMACKeyID)
	}

	t.Setenv("REPORT_HMAC_KEY", "report-key")
	t.Setenv("REPORT_HMAC_KEY_ID", "report-id")
	if cfg, err = Load(); err != nil {
		t.Fatalf("load config: %v", err)
	}
	if cfg.ReportHMACKey != "report-key" || cfg.ReportHMACKeyID != "report-id" {
		t.Fatalf("REPORT_HMAC_KEY did not win: key=%q id=%q", cfg.ReportHMACKey, cfg.ReportHMACKeyID)
	}
}

func TestLoadNamesAnInvalidVariableWithoutItsValue(t *testing.T) {
	var logs bytes.Buffer
	original := slog.Default()
	slog.SetDefault(slog.New(slog.NewJSONHandler(&logs, nil)))
	t.Cleanup(func() { slog.SetDefault(original) })
	t.Setenv("MAIL_PORT", "synthetic-secret")

	if _, err := Load(); err == nil {
		t.Fatal("Load accepted a mail port that is not a number")
	}
	if !strings.Contains(logs.String(), "MAIL_PORT") || strings.Contains(logs.String(), "synthetic-secret") {
		t.Fatalf("log = %s, want the variable name without its value", &logs)
	}
}
