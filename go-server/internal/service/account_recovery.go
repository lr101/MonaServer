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

// RecoveryCompletionRequest is the restricted POST-only recovery input.
// Completing recovery never returns a consumer credential.
type RecoveryCompletionRequest struct {
	Token    string
	Password string
}

// AccountRecovery consumes restricted recovery capabilities and clears the
// containment state only after a valid replacement password is available.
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

// CompleteRecovery validates password policy before consuming the one-use
// action. The account and current owned email claim are then rechecked under
// lock, old credentials and sibling capabilities are invalidated, and the
// restriction is cleared. A delivery outage cannot affect this completion.
func (s *AccountRecovery) CompleteRecovery(ctx context.Context, request RecoveryCompletionRequest) error {
	if s == nil || s.q == nil || s.security == nil || strings.TrimSpace(request.Token) == "" {
		return ErrInvalidRecoveryToken
	}
	if err := ValidateRecoveryPassword(request.Password); err != nil {
		return err
	}
	// T03 owns the account lock order, bound-token consumption, generation
	// advance, credential invalidation, and restriction transition. The shared
	// password helper transparently prehashes inputs over bcrypt's 72-byte
	// limit, so every contract-valid recovery password remains verifiable by
	// the normal login path.
	err := s.security.CompleteRecovery(ctx, request.Token, request.Password)
	if errors.Is(err, ErrInvalidAction) {
		return ErrInvalidRecoveryToken
	}
	return err
}

// ValidateRecoveryPassword mirrors the frozen v3 recovery schema: a valid
// UTF-8 string with 8 through 256 Unicode code points. The schema does not
// impose an ASCII allowlist or a narrower legacy-login length.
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

// recoveryEmailMatches applies the trusted-address binding required to leave
// containment. Recovery is deliberately allowed to run while the account is
// compromised/password-disabled; the normal login predicate would reject the
// very state that requires recovery. Deleted/manual-recovery accounts remain
// ineligible through the explicit state checks below and the claim owner.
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
