package service

import (
	"net/http"
	"strings"
	"time"
	"unicode/utf8"

	"github.com/lrprojects/monaserver/internal/apperrors"
)

// The admin services carry no actor or permission checks. They are reachable
// only through the private admin listener, which the deployment exposes to the
// VPN alone.

const (
	defaultPageLimit = 25
	maxPageLimit     = 100
)

var (
	ErrInvalidAdminID        = apperrors.New(http.StatusBadRequest, "invalid admin resource id")
	ErrAdminRepositoryAbsent = apperrors.New(http.StatusServiceUnavailable, "admin storage is unavailable")
)

func hasText(value string, max int) bool {
	return utf8.ValidString(value) && len(value) <= max
}

func nonEmptyText(value string, max int) bool {
	return strings.TrimSpace(value) != "" && hasText(value, max)
}

func actionTextValid(value string, max int, allowNewlines bool) bool {
	if !hasText(value, max) || strings.ContainsRune(value, '\x00') {
		return false
	}
	return allowNewlines || !strings.ContainsAny(value, "\r\n")
}

func validSecurityState(value string) bool {
	switch value {
	case "normal", "password_disabled", "compromised", "secured_manual_recovery_required", "deleted":
		return true
	default:
		return false
	}
}

// safeOptionalReason keeps short single-line classifications and drops
// anything else.
func safeOptionalReason(value string) string {
	value = strings.TrimSpace(value)
	if len(value) > 64 || !utf8.ValidString(value) || strings.ContainsAny(value, "\r\n\x00") {
		return ""
	}
	return value
}

func cloneTime(value *time.Time) *time.Time {
	if value == nil {
		return nil
	}
	copy := *value
	return &copy
}
