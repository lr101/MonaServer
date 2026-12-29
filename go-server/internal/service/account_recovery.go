package service

import (
	"context"
	"errors"
	"net/http"
	"strings"
	"time"
	"unicode/utf8"

	"github.com/google/uuid"

	"github.com/lrprojects/monaserver/internal/apperrors"
	"github.com/lrprojects/monaserver/internal/db"
)

var (
	ErrInvalidRecoveryToken    = apperrors.New(http.StatusBadRequest, "invalid recovery token")
	ErrInvalidRecoveryPassword = apperrors.New(http.StatusBadRequest, "invalid recovery password")
)

type RecoveryCompletionRequest struct {
	Token    string
	Password string
}

type AccountRecovery struct {
	q        *db.Queries
	security *AccountSecurity
	now      func() time.Time
}

func NewAccountRecovery(q *db.Queries, security *AccountSecurity) *AccountRecovery {
	if security == nil {
		security = NewAccountSecurity(q)
	}
	return &AccountRecovery{q: q, security: security, now: time.Now}
}

func (s *AccountRecovery) SetClock(now func() time.Time) {
	if s == nil || now == nil {
		return
	}
	s.now = now
	if s.security != nil {
		s.security.SetClock(now)
	}
}

func (s *AccountRecovery) CompleteRecovery(ctx context.Context, request RecoveryCompletionRequest) error {
	if s == nil || s.q == nil || s.security == nil || strings.TrimSpace(request.Token) == "" {
		return ErrInvalidRecoveryToken
	}
	if err := ValidateRecoveryPassword(request.Password); err != nil {
		return err
	}
	err := s.security.CompleteRecovery(ctx, request.Token, request.Password)
	if errors.Is(err, ErrInvalidAction) {
		return ErrInvalidRecoveryToken
	}
	return err
}

func ValidateRecoveryPassword(value string) error {
	if !utf8.ValidString(value) {
		return ErrInvalidRecoveryPassword
	}
	length := utf8.RuneCountInString(value)
	if length < 8 || length > 256 {
		return ErrInvalidRecoveryPassword
	}
	return nil
}

func recoveryEmailMatches(state *db.UserSecurityState, claim *db.EmailLoginClaim, canonical string, owner uuid.UUID) bool {
	if state == nil || claim == nil || canonical == "" || claim.State != db.EmailClaimOwned || claim.IsAmbiguous ||
		claim.OwnerUserID == nil || *claim.OwnerUserID != owner || owner != state.ID ||
		state.IsDeleted || !state.EmailConfirmed || state.Email == nil ||
		db.CanonicalEmail(*state.Email) != canonical {
		return false
	}
	switch state.SecurityState {
	case db.SecurityStateNormal, db.SecurityStatePasswordDisabled, db.SecurityStateCompromised:
		return state.PasswordResetRequired
	default:
		return false
	}
}
