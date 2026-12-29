package service

import (
	"context"
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"errors"
	"net/http"
	"time"

	"github.com/google/uuid"
	"github.com/jackc/pgx/v5"

	"github.com/lrprojects/monaserver/internal/apperrors"
	"github.com/lrprojects/monaserver/internal/db"
	"github.com/lrprojects/monaserver/internal/password"
	"github.com/lrprojects/monaserver/internal/token"
)

var (
	ErrStaleGeneration   = apperrors.New(http.StatusUnauthorized, "invalid token")
	ErrAccountRestricted = apperrors.New(http.StatusUnauthorized, "invalid token")
	ErrInvalidAction     = apperrors.New(http.StatusBadRequest, "invalid action token")
)

const (
	maxContainmentReasonBytes   = 1024
	maxContainmentMetadataBytes = 16 * 1024
)

type ContainmentRequest struct {
	AccountID uuid.UUID
	ActorID   *uuid.UUID
	Reason    string
	Metadata  []byte
	Now       time.Time
}

type ContainmentResult struct {
	AccountID     uuid.UUID
	PreviousState string
	NewState      string
	Generation    int64
	Recovery      RecoveryEnqueueResult
}

type ActionToken struct {
	ID             uuid.UUID
	Token          string
	Purpose        string
	AccountID      uuid.UUID
	AuthGeneration int64
	ExpiresAt      time.Time
}

type AccountSecurity struct {
	q        *db.Queries
	enqueuer RecoveryEnqueuer
	now      func() time.Time
}

func NewAccountSecurity(q *db.Queries) *AccountSecurity {
	return &AccountSecurity{q: q, enqueuer: noOpRecoveryEnqueuer{}, now: time.Now}
}

func (s *AccountSecurity) SetClock(now func() time.Time) {
	if now != nil {
		s.now = now
	}
}

func (s *AccountSecurity) GetSecurityState(ctx context.Context, id uuid.UUID) (*db.UserSecurityState, error) {
	if s == nil || s.q == nil || id == uuid.Nil {
		return nil, nil
	}
	return s.q.GetUserSecurityState(ctx, id)
}

func (s *AccountSecurity) ValidateGeneration(ctx context.Context, id uuid.UUID, generation int64, generationPresent bool) error {
	state, err := s.GetSecurityState(ctx, id)
	if err != nil {
		return err
	}
	return ValidateGenerationAgainstState(state, generation, generationPresent)
}

func (s *AccountSecurity) AdvanceGenerationForMutation(ctx context.Context, q *db.Queries, id uuid.UUID) (int64, error) {
	if s == nil || q == nil || id == uuid.Nil {
		return 0, apperrors.ErrBadRequest
	}
	state, err := q.GetUserSecurityState(ctx, id)
	if err != nil {
		return 0, err
	}
	if state == nil || state.IsDeleted || state.SecurityState != db.SecurityStateNormal || state.PasswordDisabled || state.PasswordResetRequired {
		return 0, ErrAccountRestricted
	}
	verifiedEmail, err := canonicalVerifiedEmail(ctx, q, state)
	if err != nil {
		return 0, err
	}
	if err := invalidateLegacyActionValues(ctx, q, id, state.Email, verifiedEmail != nil, s.now()); err != nil {
		return 0, err
	}
	generation, err := q.AdvanceUserAuthGeneration(ctx, id)
	if err != nil {
		return 0, err
	}
	if err := q.InvalidateUserTokens(ctx, id); err != nil {
		return 0, err
	}
	if err := q.RevokeAccountActionTokens(ctx, id, ""); err != nil {
		return 0, err
	}
	if err := q.RevokeAdminSessionsForUser(ctx, id); err != nil {
		return 0, err
	}
	if err := q.RevokeAdminLoginChallengesForUser(ctx, id); err != nil {
		return 0, err
	}
	return generation, nil
}

func (s *AccountSecurity) AdvanceGeneration(ctx context.Context, q *db.Queries, id uuid.UUID) (int64, error) {
	return s.AdvanceGenerationForMutation(ctx, q, id)
}

func ValidateGenerationAgainstState(state *db.UserSecurityState, generation int64, generationPresent bool) error {
	if state == nil || state.IsDeleted || state.SecurityState != db.SecurityStateNormal || state.PasswordDisabled || state.PasswordResetRequired {
		return ErrAccountRestricted
	}
	if generation < 0 {
		return ErrStaleGeneration
	}
	if generationPresent {
		if generation != state.AuthGeneration {
			return ErrStaleGeneration
		}
		return nil
	}
	if state.AuthGeneration != 0 {
		return ErrStaleGeneration
	}
	return nil
}

func (s *AccountSecurity) ContainAccount(ctx context.Context, req ContainmentRequest) (*ContainmentResult, error) {
	if s == nil || s.q == nil || req.AccountID == uuid.Nil {
		return nil, apperrors.ErrBadRequest
	}
	if req.Reason == "" {
		req.Reason = "account security containment"
	}
	if len(req.Reason) > maxContainmentReasonBytes || len(req.Metadata) > maxContainmentMetadataBytes {
		return nil, apperrors.ErrBadRequest
	}
	now := req.Now
	if now.IsZero() {
		now = s.now()
	}
	if now.IsZero() {
		now = time.Now()
	}
	if !json.Valid(req.Metadata) {
		req.Metadata = nil
	}
	var result *ContainmentResult
	err := s.q.InTxRetry(ctx, func(tx *db.Queries) error {
		state, err := tx.LockUserSecurity(ctx, req.AccountID)
		if err != nil {
			return err
		}
		if state == nil {
			return apperrors.ErrNotFound
		}
		result = &ContainmentResult{AccountID: req.AccountID, PreviousState: state.SecurityState}

		if state.IsDeleted || (state.PasswordDisabled && state.PasswordResetRequired &&
			(state.SecurityState == db.SecurityStateCompromised || state.SecurityState == db.SecurityStateSecuredManualRecovery)) {
			result.NewState = state.SecurityState
			result.Generation = state.AuthGeneration
			if state.IsDeleted {
				result.Recovery.Status = RecoveryEnqueueManualRecoveryRequired
				return nil
			}
			verifiedEmail, err := canonicalVerifiedEmail(ctx, tx, state)
			if err != nil {
				return err
			}
			if verifiedEmail == nil {
				result.Recovery.Status = RecoveryEnqueueManualRecoveryRequired
				return nil
			}
			queued, enqueueErr := s.enqueuer.EnqueueRecovery(ctx, tx, RecoveryEnqueueRequest{
				AccountID: req.AccountID, ActorID: req.ActorID, AuthGeneration: state.AuthGeneration,
				Reason: RecoveryReasonCompromise, VerifiedEmail: verifiedEmail,
			})
			queued = normalizeRecoveryEnqueueResult(queued, enqueueErr, verifiedEmail)
			result.Recovery = queued
			return nil
		}

		verifiedEmail, err := canonicalVerifiedEmail(ctx, tx, state)
		if err != nil {
			return err
		}
		newState := db.SecurityStateCompromised
		if verifiedEmail == nil {
			newState = db.SecurityStateSecuredManualRecovery
		}
		if err := invalidateLegacyActionValues(ctx, tx, req.AccountID, state.Email, verifiedEmail != nil, now); err != nil {
			return err
		}
		generation, err := tx.AdvanceUserAuthGeneration(ctx, req.AccountID)
		if err != nil {
			return err
		}
		if err := tx.SetUserSecurityState(ctx, req.AccountID, newState, true, true, &now); err != nil {
			return err
		}
		if err := tx.InvalidateUserTokens(ctx, req.AccountID); err != nil {
			return err
		}
		if err := tx.RevokeAccountActionTokens(ctx, req.AccountID, ""); err != nil {
			return err
		}
		if err := tx.RevokeAdminSessionsForUser(ctx, req.AccountID); err != nil {
			return err
		}
		if err := tx.RevokeAdminLoginChallengesForUser(ctx, req.AccountID); err != nil {
			return err
		}

		previous := state.SecurityState
		if previous == "" {
			previous = db.SecurityStateNormal
		}
		if err := tx.CreateSecurityIncident(ctx, db.SecurityIncidentParams{
			ID: uuid.New(), AccountID: req.AccountID, ActorID: req.ActorID,
			Reason: req.Reason, PreviousState: stringPtr(previous), NewState: newState,
			AuthGeneration: generation, Metadata: req.Metadata,
		}); err != nil {
			return err
		}

		queued, enqueueErr := s.enqueuer.EnqueueRecovery(ctx, tx, RecoveryEnqueueRequest{
			AccountID: req.AccountID, ActorID: req.ActorID, AuthGeneration: generation,
			Reason: RecoveryReasonCompromise, VerifiedEmail: verifiedEmail,
		})
		queued = normalizeRecoveryEnqueueResult(queued, enqueueErr, verifiedEmail)
		result.NewState = newState
		result.Generation = generation
		result.Recovery = queued

		reason := req.Reason
		outcome := string(queued.Status)
		return tx.CreateAuditEvent(ctx, db.AuditEventParams{
			ID: uuid.New(), ActorID: req.ActorID, TargetAccountID: &req.AccountID,
			Action: "account_containment", Reason: &reason, Outcome: &outcome, Metadata: req.Metadata,
		})
	})
	if err != nil {
		return nil, err
	}
	return result, nil
}

func (s *AccountSecurity) Contains(ctx context.Context, accountID uuid.UUID, actorID *uuid.UUID, reason string) (*ContainmentResult, error) {
	return s.ContainAccount(ctx, ContainmentRequest{AccountID: accountID, ActorID: actorID, Reason: reason})
}

func (s *AccountSecurity) MarkCompromised(ctx context.Context, accountID uuid.UUID, actorID *uuid.UUID, reason string) (*ContainmentResult, error) {
	return s.Contains(ctx, accountID, actorID, reason)
}

func (s *AccountSecurity) RevokeOwnSession(ctx context.Context, callerID, refreshID uuid.UUID) error {
	if s == nil || s.q == nil || callerID == uuid.Nil || refreshID == uuid.Nil {
		return apperrors.ErrBadRequest
	}
	return s.q.InTxRetry(ctx, func(tx *db.Queries) error {
		state, err := tx.LockUserSecurity(ctx, callerID)
		if err != nil {
			return err
		}
		if state == nil || state.IsDeleted {
			return apperrors.ErrBadRequest
		}
		stored, err := tx.FindRefreshToken(ctx, refreshID)
		if err != nil {
			if errors.Is(err, pgx.ErrNoRows) {
				return nil
			}
			return err
		}
		if stored == nil || stored.UserID != callerID {
			return apperrors.ErrBadRequest
		}
		return tx.DeleteRefreshToken(ctx, refreshID)
	})
}

func (s *AccountSecurity) RevokeOwnRefreshToken(ctx context.Context, callerID, refreshID uuid.UUID) error {
	return s.RevokeOwnSession(ctx, callerID, refreshID)
}

func (s *AccountSecurity) IssueTokens(ctx context.Context, q *db.Queries, tok *token.Helper, uid uuid.UUID) (*TokenPair, error) {
	if q == nil {
		q = s.q
	}
	if q == nil || tok == nil || uid == uuid.Nil {
		return nil, apperrors.ErrBadRequest
	}
	state, err := q.GetUserSecurityState(ctx, uid)
	if err != nil {
		return nil, err
	}
	if state == nil {
		return nil, apperrors.ErrNotFound
	}
	if state.IsDeleted || state.PasswordDisabled || state.PasswordResetRequired || state.SecurityState != db.SecurityStateNormal {
		return nil, ErrAccountRestricted
	}
	access, err := tok.GenerateAccessTokenWithGeneration(uid, state.AuthGeneration)
	if err != nil {
		return nil, err
	}
	refresh, err := q.CreateRefreshToken(ctx, uid)
	if err != nil {
		return nil, err
	}
	return &TokenPair{AccessToken: access, RefreshToken: refresh, UserID: uid}, nil
}

func (s *AccountSecurity) IssueActionToken(ctx context.Context, q *db.Queries, uid uuid.UUID, purpose string, emailBinding *string, ttl time.Duration) (*ActionToken, error) {
	if s == nil || s.q == nil || uid == uuid.Nil || ttl <= 0 || !validActionPurpose(purpose) {
		return nil, ErrInvalidAction
	}
	if q == nil {
		q = s.q
	}
	var issued *ActionToken
	issue := func(tx *db.Queries) error {
		state, err := tx.LockUserSecurity(ctx, uid)
		if err != nil {
			return err
		}
		if purpose == db.ActionTokenPurposeRecovery && (state == nil || !state.PasswordResetRequired) {
			return ErrInvalidAction
		}
		issued, err = s.issueActionTokenLocked(ctx, tx, state, purpose, emailBinding, ttl)
		return err
	}
	var err error
	if q.Pool() == nil {
		err = issue(q)
	} else {
		err = q.InTxRetry(ctx, issue)
	}
	if err != nil {
		return nil, err
	}
	return issued, nil
}

func (s *AccountSecurity) IssueLegacyActionToken(ctx context.Context, rawURL, purpose string, ttl time.Duration) (*ActionToken, error) {
	if s == nil || s.q == nil || rawURL == "" || ttl <= 0 ||
		(purpose != db.ActionTokenPurposeRecovery && purpose != db.ActionTokenPurposeDeleteAccount) {
		return nil, ErrInvalidAction
	}
	var issued *ActionToken
	now := s.now()
	if now.IsZero() {
		now = time.Now()
	}
	issue := func(tx *db.Queries) error {
		var lookup *db.UserURLLookup
		var err error
		switch purpose {
		case db.ActionTokenPurposeRecovery:
			lookup, err = tx.GetUserByResetPasswordUrl(ctx, rawURL)
		case db.ActionTokenPurposeDeleteAccount:
			lookup, err = tx.GetUserByDeletionUrl(ctx, rawURL)
		}
		if err != nil {
			return err
		}
		if lookup == nil {
			return ErrInvalidAction
		}
		state, err := tx.LockUserSecurity(ctx, lookup.ID)
		if err != nil {
			return err
		}
		if state == nil || state.IsDeleted {
			return ErrInvalidAction
		}
		u, err := tx.GetUserByID(ctx, lookup.ID)
		if err != nil {
			return err
		}
		if u == nil {
			return ErrInvalidAction
		}
		var currentURL *string
		var expiresAt *time.Time
		switch purpose {
		case db.ActionTokenPurposeRecovery:
			currentURL, expiresAt = u.ResetPasswordUrl, u.ResetPasswordExpiration
		case db.ActionTokenPurposeDeleteAccount:
			currentURL, expiresAt = u.DeletionUrl, u.CodeExpiration
		}
		if currentURL == nil || *currentURL != rawURL || expiresAt == nil || !expiresAt.After(now) {
			return ErrInvalidAction
		}
		var emailBinding *string
		if purpose == db.ActionTokenPurposeRecovery {
			emailBinding, err = canonicalVerifiedEmail(ctx, tx, state)
			if err != nil {
				return err
			}
			if emailBinding == nil {
				return ErrInvalidAction
			}
		}
		actionExpiresAt := now.Add(ttl)
		if expiresAt.Before(actionExpiresAt) {
			actionExpiresAt = *expiresAt
		}
		if !actionExpiresAt.After(now) {
			return ErrInvalidAction
		}
		issued, err = s.issueActionTokenUntilLocked(ctx, tx, state, purpose, emailBinding, actionExpiresAt, uuid.Nil)
		if err != nil {
			return err
		}
		if purpose == db.ActionTokenPurposeDeleteAccount {
			return versionLegacyActionURL(ctx, tx, lookup.ID, purpose, now)
		}
		return nil
	}
	var err error
	if s.q.Pool() == nil {
		err = issue(s.q)
	} else {
		err = s.q.InTxRetry(ctx, issue)
	}
	if err != nil {
		return nil, err
	}
	return issued, nil
}

func (s *AccountSecurity) ConfirmLegacyEmail(ctx context.Context, rawURL string) (string, error) {
	if s == nil || s.q == nil || rawURL == "" {
		return "", ErrInvalidAction
	}
	var username string
	err := s.q.InTxRetry(ctx, func(tx *db.Queries) error {
		lookup, err := tx.GetUserByEmailConfirmationUrl(ctx, rawURL)
		if err != nil {
			return err
		}
		if lookup == nil {
			return ErrInvalidAction
		}
		state, err := tx.LockUserSecurity(ctx, lookup.ID)
		if err != nil {
			return err
		}
		if state == nil || state.IsDeleted || state.SecurityState != db.SecurityStateNormal || state.PasswordResetRequired {
			return ErrInvalidAction
		}
		u, err := tx.GetUserByID(ctx, lookup.ID)
		if err != nil {
			return err
		}
		if u == nil || u.EmailConfirmationUrl == nil || *u.EmailConfirmationUrl != rawURL {
			return ErrInvalidAction
		}
		confirmed, err := tx.ConfirmUserEmailWithClaim(ctx, lookup.ID)
		if err != nil {
			return err
		}
		if !confirmed {
			return ErrInvalidAction
		}
		username = u.Username
		return nil
	})
	return username, err
}

func (s *AccountSecurity) issueActionTokenLocked(ctx context.Context, q *db.Queries, state *db.UserSecurityState, purpose string, emailBinding *string, ttl time.Duration) (*ActionToken, error) {
	return s.issueActionTokenWithIDLocked(ctx, q, state, purpose, emailBinding, ttl, uuid.Nil)
}

func (s *AccountSecurity) issueActionTokenWithIDLocked(ctx context.Context, q *db.Queries, state *db.UserSecurityState, purpose string, emailBinding *string, ttl time.Duration, tokenID uuid.UUID) (*ActionToken, error) {
	if s == nil || q == nil || ttl <= 0 {
		return nil, ErrInvalidAction
	}
	now := s.now()
	if now.IsZero() {
		now = time.Now()
	}
	return s.issueActionTokenUntilLocked(ctx, q, state, purpose, emailBinding, now.Add(ttl), tokenID)
}

func (s *AccountSecurity) issueActionTokenUntilLocked(ctx context.Context, q *db.Queries, state *db.UserSecurityState, purpose string, emailBinding *string, expires time.Time, tokenID uuid.UUID) (*ActionToken, error) {
	if s == nil || q == nil || state == nil || state.IsDeleted || !validActionPurpose(purpose) {
		return nil, ErrInvalidAction
	}
	now := s.now()
	if now.IsZero() {
		now = time.Now()
	}
	if !expires.After(now) {
		return nil, ErrInvalidAction
	}
	if purpose == db.ActionTokenPurposeRecovery {
		if !canUseRecoveryAction(state) {
			return nil, ErrInvalidAction
		}
	} else if state.SecurityState != db.SecurityStateNormal || state.PasswordDisabled || state.PasswordResetRequired {
		return nil, ErrInvalidAction
	}
	if emailBinding != nil {
		canonical := db.CanonicalEmail(*emailBinding)
		if purpose == db.ActionTokenPurposeAdminLoginLink {
			if !state.AccountActivated || state.Email == nil || canonical == "" || canonical != db.CanonicalEmail(*state.Email) {
				return nil, ErrInvalidAction
			}
			emailBinding = &canonical
		} else {
			trusted, err := canonicalVerifiedEmail(ctx, q, state)
			if err != nil {
				return nil, err
			}
			if trusted == nil || canonical == "" || canonical != *trusted {
				return nil, ErrInvalidAction
			}
			emailBinding = trusted
		}
	} else if purpose == db.ActionTokenPurposeRecovery {
		return nil, ErrInvalidAction
	}
	raw, err := randomOpaqueToken()
	if err != nil {
		return nil, err
	}
	hash := sha256.Sum256([]byte(raw))
	id := tokenID
	if id == uuid.Nil {
		id = uuid.New()
	}
	if err := q.CreateAccountActionToken(ctx, db.AccountActionTokenParams{
		ID: id, TokenHash: hash[:], Purpose: purpose, AccountID: state.ID,
		EmailBinding: emailBinding, AuthGeneration: state.AuthGeneration, ExpiresAt: expires,
	}); err != nil {
		return nil, err
	}
	return &ActionToken{ID: id, Token: raw, Purpose: purpose, AccountID: state.ID, AuthGeneration: state.AuthGeneration, ExpiresAt: expires}, nil
}

func versionLegacyActionURL(ctx context.Context, q *db.Queries, id uuid.UUID, purpose string, now time.Time) error {
	url := uuid.NewString()
	switch purpose {
	case db.ActionTokenPurposeRecovery:
		return q.SetUserResetPasswordUrl(ctx, id, url, now)
	case db.ActionTokenPurposeDeleteAccount:
		return q.SetUserDeletionUrl(ctx, id, url, now)
	default:
		return ErrInvalidAction
	}
}

func (s *AccountSecurity) CompleteRecovery(ctx context.Context, rawToken, newPassword string) error {
	if s == nil || s.q == nil || rawToken == "" || newPassword == "" {
		return ErrInvalidAction
	}
	hash := sha256.Sum256([]byte(rawToken))
	now := s.now()
	return s.q.InTxRetry(ctx, func(tx *db.Queries) error {
		consumed, ok, err := consumeBoundRecoveryToken(ctx, tx, hash[:], now)
		if err != nil {
			return err
		}
		if !ok || consumed == nil {
			return ErrInvalidAction
		}
		passwordHash, err := password.Hash(newPassword)
		if err != nil {
			return err
		}
		if _, err := tx.AdvanceUserAuthGeneration(ctx, consumed.AccountID); err != nil {
			return err
		}
		if err := tx.ClearUserRecoveryRestriction(ctx, consumed.AccountID); err != nil {
			return err
		}
		if err := invalidateLegacyActionValues(ctx, tx, consumed.AccountID, consumed.EmailBinding, true, now); err != nil {
			return err
		}
		if err := tx.UpdateUserPassword(ctx, consumed.AccountID, passwordHash); err != nil {
			return err
		}
		if err := tx.InvalidateUserTokens(ctx, consumed.AccountID); err != nil {
			return err
		}
		if err := tx.RevokeAccountActionTokens(ctx, consumed.AccountID, ""); err != nil {
			return err
		}
		reason := "recovery completed"
		outcome := "completed"
		return tx.CreateAuditEvent(ctx, db.AuditEventParams{
			ID: uuid.New(), TargetAccountID: &consumed.AccountID,
			Action: "account_recovery_completed", Reason: &reason, Outcome: &outcome,
		})
	})
}

func (s *AccountSecurity) CompleteRecoveryToken(ctx context.Context, rawToken, newPassword string) error {
	return s.CompleteRecovery(ctx, rawToken, newPassword)
}

func canonicalVerifiedEmail(ctx context.Context, q *db.Queries, state *db.UserSecurityState) (*string, error) {
	if state == nil || q == nil || !state.EmailConfirmed || state.Email == nil {
		return nil, nil
	}
	canonical := db.CanonicalEmail(*state.Email)
	if canonical == "" {
		return nil, nil
	}
	claim, err := q.LockEmailLoginClaim(ctx, canonical)
	if err != nil {
		return nil, err
	}
	if claim == nil || claim.State != db.EmailClaimOwned || claim.OwnerUserID == nil || *claim.OwnerUserID != state.ID {
		return nil, nil
	}
	return &canonical, nil
}

func invalidateLegacyActionValues(ctx context.Context, q *db.Queries, id uuid.UUID, email *string, restoreConfirmed bool, now time.Time) error {
	if now.IsZero() {
		now = time.Now()
	}
	if err := q.SetUserRecoveryCode(ctx, id, "", now); err != nil {
		return err
	}
	reset := uuid.NewString()
	if err := q.SetUserResetPasswordUrl(ctx, id, reset, now); err != nil {
		return err
	}
	deletion := uuid.NewString()
	if err := q.SetUserDeletionUrl(ctx, id, deletion, now); err != nil {
		return err
	}
	if err := q.ChangeUserEmail(ctx, id, email, nil); err != nil {
		return err
	}
	if restoreConfirmed {
		confirmed, err := q.ConfirmUserEmailWithClaim(ctx, id)
		if err != nil {
			return err
		}
		if !confirmed {
			return db.ErrEmailClaimUnavailable
		}
	}
	return nil
}

func consumeBoundRecoveryToken(ctx context.Context, q *db.Queries, tokenHash []byte, now time.Time) (*db.AccountActionToken, bool, error) {
	initial, err := q.GetAccountActionTokenByHash(ctx, tokenHash)
	if err != nil || initial == nil || initial.Purpose != db.ActionTokenPurposeRecovery || initial.EmailBinding == nil {
		return nil, false, err
	}
	state, err := q.LockUserSecurity(ctx, initial.AccountID)
	if err != nil || state == nil || state.IsDeleted {
		return nil, false, err
	}
	if !canUseRecoveryAction(state) {
		return nil, false, nil
	}
	trusted, err := canonicalVerifiedEmail(ctx, q, state)
	if err != nil || trusted == nil || db.CanonicalEmail(*initial.EmailBinding) != *trusted {
		return nil, false, err
	}
	return q.ConsumeAccountActionToken(ctx, tokenHash, db.ActionTokenPurposeRecovery, now)
}

func canUseRecoveryAction(state *db.UserSecurityState) bool {
	if state == nil || state.IsDeleted {
		return false
	}
	if state.SecurityState == db.SecurityStateNormal {
		return !state.PasswordDisabled || state.PasswordResetRequired
	}
	return state.PasswordResetRequired &&
		(state.SecurityState == db.SecurityStatePasswordDisabled || state.SecurityState == db.SecurityStateCompromised)
}

func validActionPurpose(purpose string) bool {
	switch purpose {
	case db.ActionTokenPurposeLoginLink, db.ActionTokenPurposeRecovery,
		db.ActionTokenPurposeAdminLoginLink, db.ActionTokenPurposeEmailConfirmation,
		db.ActionTokenPurposeDeleteAccount:
		return true
	default:
		return false
	}
}

func randomOpaqueToken() (string, error) {
	b := make([]byte, 32)
	if _, err := rand.Read(b); err != nil {
		return "", err
	}
	return base64.RawURLEncoding.EncodeToString(b), nil
}

func stringPtr(s string) *string { return &s }

type noOpRecoveryEnqueuer struct{}

func (noOpRecoveryEnqueuer) EnqueueRecovery(_ context.Context, _ *db.Queries, _ RecoveryEnqueueRequest) (RecoveryEnqueueResult, error) {
	return RecoveryEnqueueResult{Status: RecoveryEnqueueManualRecoveryRequired}, nil
}

func normalizeRecoveryEnqueueResult(result RecoveryEnqueueResult, enqueueErr error, verifiedEmail *string) RecoveryEnqueueResult {
	if enqueueErr != nil || verifiedEmail == nil || result.Status != RecoveryEnqueueQueued {
		result.Status = RecoveryEnqueueManualRecoveryRequired
	}
	return result
}
