package db

// This file is the application-facing repository for the additive admin and
// email-link storage.  SQL remains in queries/admin_foundation.sql and the
// generated package; this layer only owns transaction boundaries, validation,
// and conversion from pgtype values to the types used by services.

import (
	"context"
	"errors"
	"sort"
	"strings"
	"time"

	"github.com/google/uuid"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgtype"

	dbgen "github.com/lrprojects/monaserver/internal/gen/db"
)

// ---- common conversion helpers -------------------------------------------

func uuidPtrFromPG(v pgtype.UUID) *uuid.UUID {
	if !v.Valid {
		return nil
	}
	u := goUUID(v)
	return &u
}

func timeFromPG(v pgtype.Timestamptz) time.Time {
	if !v.Valid {
		return time.Time{}
	}
	return v.Time
}

func timePtrFromPG(v pgtype.Timestamptz) *time.Time {
	if !v.Valid {
		return nil
	}
	t := v.Time
	return &t
}

func textFromPG(v pgtype.Text) string {
	if !v.Valid {
		return ""
	}
	return v.String
}

func textPtrFromPG(v pgtype.Text) *string {
	if !v.Valid {
		return nil
	}
	s := v.String
	return &s
}

func cloneBytes(v []byte) []byte {
	if v == nil {
		return nil
	}
	return append([]byte(nil), v...)
}

func cloneJSON(v []byte) []byte {
	if len(v) == 0 {
		return []byte(`{}`)
	}
	return cloneBytes(v)
}

// ---- action tokens --------------------------------------------------------

type AccountActionToken struct {
	ID                uuid.UUID
	TokenHash         []byte
	Purpose           string
	AccountID         uuid.UUID
	EmailBinding      *string
	AuthGeneration    int64
	ExpiresAt         time.Time
	ConsumedAt        *time.Time
	RevokedAt         *time.Time
	DeliveryAttemptID *uuid.UUID
	CreatedAt         time.Time
	UpdatedAt         time.Time
}

type AccountActionTokenParams struct {
	ID                uuid.UUID
	TokenHash         []byte
	Purpose           string
	AccountID         uuid.UUID
	EmailBinding      *string
	AuthGeneration    int64
	ExpiresAt         time.Time
	DeliveryAttemptID *uuid.UUID
}

func accountActionTokenFromRow(r dbgen.AccountActionToken) AccountActionToken {
	return AccountActionToken{
		ID:                goUUID(r.ID),
		TokenHash:         cloneBytes(r.TokenHash),
		Purpose:           r.Purpose,
		AccountID:         goUUID(r.AccountID),
		EmailBinding:      textPtrFromPG(r.EmailBinding),
		AuthGeneration:    r.AuthGeneration,
		ExpiresAt:         timeFromPG(r.ExpiresAt),
		ConsumedAt:        timePtrFromPG(r.ConsumedAt),
		RevokedAt:         timePtrFromPG(r.RevokedAt),
		DeliveryAttemptID: uuidPtrFromPG(r.DeliveryAttemptID),
		CreatedAt:         timeFromPG(r.CreatedAt),
		UpdatedAt:         timeFromPG(r.UpdatedAt),
	}
}

func (q *Queries) CreateAccountActionToken(ctx context.Context, p AccountActionTokenParams) error {
	if p.ID == uuid.Nil || p.AccountID == uuid.Nil || len(p.TokenHash) == 0 || p.Purpose == "" || p.ExpiresAt.IsZero() || p.AuthGeneration < 0 {
		return ErrInvalidActionToken
	}
	if p.EmailBinding != nil {
		canonical := CanonicalEmail(*p.EmailBinding)
		if canonical == "" {
			return ErrInvalidActionToken
		}
		p.EmailBinding = &canonical
	}
	return q.g.CreateAccountActionToken(ctx, dbgen.CreateAccountActionTokenParams{
		ID:                pgUUID(p.ID),
		TokenHash:         cloneBytes(p.TokenHash),
		Purpose:           p.Purpose,
		AccountID:         pgUUID(p.AccountID),
		EmailBinding:      pgText(p.EmailBinding),
		AuthGeneration:    p.AuthGeneration,
		ExpiresAt:         pgTZ(&p.ExpiresAt),
		DeliveryAttemptID: pgUUIDPtr(p.DeliveryAttemptID),
	})
}

func (q *Queries) GetAccountActionTokenByHash(ctx context.Context, tokenHash []byte) (*AccountActionToken, error) {
	if len(tokenHash) == 0 {
		return nil, nil
	}
	r, err := q.g.GetAccountActionTokenByHash(ctx, cloneBytes(tokenHash))
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	v := accountActionTokenFromRow(r)
	return &v, nil
}

func (q *Queries) GetAccountActionTokenByID(ctx context.Context, id uuid.UUID) (*AccountActionToken, error) {
	if id == uuid.Nil {
		return nil, nil
	}
	r, err := q.g.GetAccountActionTokenByID(ctx, pgUUID(id))
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	v := accountActionTokenFromRow(r)
	return &v, nil
}

// LockAccountActionTokenByHash is a low-level primitive.  Callers must lock
// the account first (using LockUserSecurity) so every account/token mutation
// follows the shared lock order documented in admin_foundation.go.
func (q *Queries) LockAccountActionTokenByHash(ctx context.Context, tokenHash []byte) (*AccountActionToken, error) {
	if len(tokenHash) == 0 {
		return nil, nil
	}
	r, err := q.g.LockAccountActionTokenByHash(ctx, cloneBytes(tokenHash))
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	v := accountActionTokenFromRow(r)
	return &v, nil
}

// ConsumeAccountActionToken performs the token-only single-use update.  It
// intentionally validates account generation, current email binding, and
// security state while holding the account lock.  Invalid or already-used
// credentials return (nil, false, nil), allowing public handlers to retain a
// generic response.
func (q *Queries) ConsumeAccountActionToken(ctx context.Context, tokenHash []byte, purpose string, now time.Time) (*AccountActionToken, bool, error) {
	if len(tokenHash) == 0 || purpose == "" || now.IsZero() {
		return nil, false, nil
	}
	if !q.inTx {
		var token *AccountActionToken
		var consumed bool
		err := q.InTxRetry(ctx, func(tx *Queries) error {
			var err error
			token, consumed, err = tx.consumeAccountActionToken(ctx, tokenHash, purpose, now)
			return err
		})
		return token, consumed, err
	}
	return q.consumeAccountActionToken(ctx, tokenHash, purpose, now)
}

func (q *Queries) consumeAccountActionToken(ctx context.Context, tokenHash []byte, purpose string, now time.Time) (*AccountActionToken, bool, error) {
	// Read the account ID without locking first.  The account is then locked
	// before the token row, which prevents a token redemption racing a security
	// generation advance from observing a stale account state.
	initial, err := q.g.GetAccountActionTokenByHash(ctx, cloneBytes(tokenHash))
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, false, nil
	}
	if err != nil {
		return nil, false, err
	}
	// Purpose is checked before the account restriction so a recovery token
	// can be considered for the explicitly recoverable restricted states.
	// The locked token is checked again below before consumption.
	if initial.Purpose != purpose {
		return nil, false, nil
	}
	account, err := q.LockUserSecurity(ctx, goUUID(initial.AccountID))
	if err != nil {
		return nil, false, err
	}
	if account == nil || account.IsDeleted {
		return nil, false, nil
	}
	if account.SecurityState != SecurityStateNormal || account.PasswordResetRequired {
		recoverable := purpose == ActionTokenPurposeRecovery && account.PasswordResetRequired &&
			(account.SecurityState == SecurityStateNormal ||
				account.SecurityState == SecurityStatePasswordDisabled ||
				account.SecurityState == SecurityStateCompromised)
		if !recoverable {
			return nil, false, nil
		}
	}
	locked, err := q.LockAccountActionTokenByHash(ctx, tokenHash)
	if err != nil {
		return nil, false, err
	}
	if locked == nil || locked.Purpose != purpose || locked.ConsumedAt != nil || locked.RevokedAt != nil || !locked.ExpiresAt.After(now) {
		return nil, false, nil
	}
	if locked.AuthGeneration != account.AuthGeneration {
		return nil, false, nil
	}
	if locked.EmailBinding != nil {
		if (purpose == ActionTokenPurposeAdminLoginLink && !account.AccountActivated) || account.Email == nil || CanonicalEmail(*account.Email) != CanonicalEmail(*locked.EmailBinding) ||
			(!account.EmailConfirmed && purpose != ActionTokenPurposeAdminLoginLink) {
			return nil, false, nil
		}
	}
	consumed, err := q.g.ConsumeAccountActionToken(ctx, dbgen.ConsumeAccountActionTokenParams{
		TokenHash: cloneBytes(tokenHash), Purpose: purpose, ExpiresAt: pgTZ(&now),
	})
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, false, nil
	}
	if err != nil {
		return nil, false, err
	}
	if purpose == ActionTokenPurposeLoginLink || purpose == ActionTokenPurposeAdminLoginLink {
		for _, loginPurpose := range []string{ActionTokenPurposeLoginLink, ActionTokenPurposeAdminLoginLink} {
			if err := q.g.RevokeAccountActionTokens(ctx, dbgen.RevokeAccountActionTokensParams{AccountID: pgUUID(locked.AccountID), Column2: loginPurpose}); err != nil {
				return nil, false, err
			}
		}
	}
	v := accountActionTokenFromRow(consumed)
	return &v, true, nil
}

func (q *Queries) RevokeAccountActionTokens(ctx context.Context, accountID uuid.UUID, purpose string) error {
	if accountID == uuid.Nil {
		return nil
	}
	return q.g.RevokeAccountActionTokens(ctx, dbgen.RevokeAccountActionTokensParams{
		AccountID: pgUUID(accountID), Column2: purpose,
	})
}

// ---- durable jobs and outbox ---------------------------------------------

type DurableJob struct {
	ID             uuid.UUID
	Kind           string
	IdempotencyKey string
	Payload        []byte
	Priority       int32
	Status         string
	AvailableAt    time.Time
	AttemptCount   int32
	MaxAttempts    int32
	LeaseOwner     *string
	LeaseToken     uuid.UUID
	LeaseUntil     *time.Time
	LastError      *string
	CreatedAt      time.Time
	UpdatedAt      time.Time
	StartedAt      *time.Time
	CompletedAt    *time.Time
}

type DurableJobParams struct {
	ID             uuid.UUID
	Kind           string
	IdempotencyKey string
	Payload        []byte
	Priority       int32
	AvailableAt    time.Time
	MaxAttempts    int32
}

func durableJobFromRow(r dbgen.DurableJob) DurableJob {
	return DurableJob{
		ID:             goUUID(r.ID),
		Kind:           r.Kind,
		IdempotencyKey: r.IdempotencyKey,
		Payload:        cloneBytes(r.Payload),
		Priority:       r.Priority,
		Status:         r.Status,
		AvailableAt:    timeFromPG(r.AvailableAt),
		AttemptCount:   r.AttemptCount,
		MaxAttempts:    r.MaxAttempts,
		LeaseOwner:     textPtrFromPG(r.LeaseOwner),
		LeaseToken:     goUUID(r.LeaseToken),
		LeaseUntil:     timePtrFromPG(r.LeaseUntil),
		LastError:      textPtrFromPG(r.LastError),
		CreatedAt:      timeFromPG(r.CreatedAt),
		UpdatedAt:      timeFromPG(r.UpdatedAt),
		StartedAt:      timePtrFromPG(r.StartedAt),
		CompletedAt:    timePtrFromPG(r.CompletedAt),
	}
}

func (q *Queries) CreateDurableJob(ctx context.Context, p DurableJobParams) error {
	if p.ID == uuid.Nil || p.Kind == "" || p.IdempotencyKey == "" || p.AvailableAt.IsZero() || p.MaxAttempts <= 0 {
		return ErrInvalidJob
	}
	return q.g.CreateDurableJob(ctx, dbgen.CreateDurableJobParams{
		ID: pgUUID(p.ID), Kind: p.Kind, IdempotencyKey: p.IdempotencyKey,
		Payload: cloneJSON(p.Payload), Priority: p.Priority,
		AvailableAt: pgTZ(&p.AvailableAt), MaxAttempts: p.MaxAttempts,
	})
}

func (q *Queries) GetDurableJob(ctx context.Context, id uuid.UUID) (*DurableJob, error) {
	if id == uuid.Nil {
		return nil, nil
	}
	r, err := q.g.GetDurableJob(ctx, pgUUID(id))
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	v := durableJobFromRow(r)
	return &v, nil
}

func (q *Queries) ClaimDurableJobs(ctx context.Context, worker string, limit int, lease time.Duration) ([]DurableJob, error) {
	if worker == "" || limit <= 0 || lease <= 0 {
		return nil, ErrInvalidLease
	}
	// The SQL statement assigns one fresh token to each row.  Passing a token
	// from the caller would make all jobs in a batch share an acknowledgement
	// capability.
	rs, err := q.g.ClaimDurableJobs(ctx, dbgen.ClaimDurableJobsParams{
		Limit: int32(limit), LeaseOwner: pgTextS(worker), Column3: lease.Seconds(),
	})
	if err != nil {
		return nil, err
	}
	out := make([]DurableJob, 0, len(rs))
	for _, r := range rs {
		out = append(out, durableJobFromClaimRow(r))
	}
	return out, nil
}

// ClaimDurableJobsByKinds applies the queue-family allowlist inside the
// database claim statement.  The row lock and lease transition therefore
// cover only kinds this worker is responsible for; callers never need to
// claim another family's row and release it afterward.
func (q *Queries) ClaimDurableJobsByKinds(ctx context.Context, worker string, kinds []string, limit int, lease time.Duration) ([]DurableJob, error) {
	if worker == "" || limit <= 0 || lease <= 0 {
		return nil, ErrInvalidLease
	}
	normalizedKinds, err := normalizeDurableJobKinds(kinds)
	if err != nil {
		return nil, err
	}
	rs, err := q.g.ClaimDurableJobsByKinds(ctx, dbgen.ClaimDurableJobsByKindsParams{
		Limit: int32(limit), Column2: normalizedKinds, LeaseOwner: pgTextS(worker), Column4: lease.Seconds(),
	})
	if err != nil {
		return nil, err
	}
	out := make([]DurableJob, 0, len(rs))
	for _, r := range rs {
		out = append(out, durableJobFromKindClaimRow(r))
	}
	return out, nil
}

func normalizeDurableJobKinds(kinds []string) ([]string, error) {
	// An empty, non-nil slice is significant to PostgreSQL: it means all
	// kinds in the SQL predicate, while a NULL array would match none.
	normalized := make([]string, 0, len(kinds))
	seen := make(map[string]struct{}, len(kinds))
	for _, kind := range kinds {
		kind = strings.TrimSpace(kind)
		if kind == "" {
			return nil, ErrInvalidJob
		}
		if _, ok := seen[kind]; ok {
			continue
		}
		seen[kind] = struct{}{}
		normalized = append(normalized, kind)
	}
	return normalized, nil
}

func durableJobFromKindClaimRow(r dbgen.ClaimDurableJobsByKindsRow) DurableJob {
	return DurableJob{
		ID:             goUUID(r.ID),
		Kind:           r.Kind,
		IdempotencyKey: r.IdempotencyKey,
		Payload:        cloneBytes(r.Payload),
		Priority:       r.Priority,
		Status:         r.Status,
		AvailableAt:    timeFromPG(r.AvailableAt),
		AttemptCount:   r.AttemptCount,
		MaxAttempts:    r.MaxAttempts,
		LeaseOwner:     textPtrFromPG(r.LeaseOwner),
		LeaseToken:     goUUID(r.LeaseToken),
		LeaseUntil:     timePtrFromPG(r.LeaseUntil),
		LastError:      textPtrFromPG(r.LastError),
		CreatedAt:      timeFromPG(r.CreatedAt),
		UpdatedAt:      timeFromPG(r.UpdatedAt),
		StartedAt:      timePtrFromPG(r.StartedAt),
		CompletedAt:    timePtrFromPG(r.CompletedAt),
	}
}

func durableJobFromClaimRow(r dbgen.ClaimDurableJobsRow) DurableJob {
	return DurableJob{
		ID:             goUUID(r.ID),
		Kind:           r.Kind,
		IdempotencyKey: r.IdempotencyKey,
		Payload:        cloneBytes(r.Payload),
		Priority:       r.Priority,
		Status:         r.Status,
		AvailableAt:    timeFromPG(r.AvailableAt),
		AttemptCount:   r.AttemptCount,
		MaxAttempts:    r.MaxAttempts,
		LeaseOwner:     textPtrFromPG(r.LeaseOwner),
		LeaseToken:     goUUID(r.LeaseToken),
		LeaseUntil:     timePtrFromPG(r.LeaseUntil),
		LastError:      textPtrFromPG(r.LastError),
		CreatedAt:      timeFromPG(r.CreatedAt),
		UpdatedAt:      timeFromPG(r.UpdatedAt),
		StartedAt:      timePtrFromPG(r.StartedAt),
		CompletedAt:    timePtrFromPG(r.CompletedAt),
	}
}

func (q *Queries) ExtendDurableJobLease(ctx context.Context, id uuid.UUID, worker string, token uuid.UUID, lease time.Duration) (bool, error) {
	if id == uuid.Nil || worker == "" || token == uuid.Nil || lease <= 0 {
		return false, ErrInvalidLease
	}
	_, err := q.g.ExtendDurableJobLease(ctx, dbgen.ExtendDurableJobLeaseParams{
		ID: pgUUID(id), LeaseOwner: pgTextS(worker), LeaseToken: pgUUID(token), Column4: lease.Seconds(),
	})
	if errors.Is(err, pgx.ErrNoRows) {
		return false, nil
	}
	return err == nil, err
}

func (q *Queries) FinishDurableJob(ctx context.Context, id uuid.UUID, worker string, token uuid.UUID, status string) (bool, error) {
	if id == uuid.Nil || worker == "" || token == uuid.Nil || status == "" {
		return false, ErrInvalidLease
	}
	_, err := q.g.FinishDurableJob(ctx, dbgen.FinishDurableJobParams{
		ID: pgUUID(id), LeaseOwner: pgTextS(worker), LeaseToken: pgUUID(token), Status: status,
	})
	if errors.Is(err, pgx.ErrNoRows) {
		return false, nil
	}
	return err == nil, err
}

func (q *Queries) ReleaseDurableJobLease(ctx context.Context, id uuid.UUID, worker string, token uuid.UUID, availableAt time.Time) (bool, error) {
	if id == uuid.Nil || worker == "" || token == uuid.Nil || availableAt.IsZero() {
		return false, ErrInvalidLease
	}
	_, err := q.g.ReleaseDurableJobLease(ctx, dbgen.ReleaseDurableJobLeaseParams{
		ID: pgUUID(id), LeaseOwner: pgTextS(worker), LeaseToken: pgUUID(token), AvailableAt: pgTZ(&availableAt),
	})
	if errors.Is(err, pgx.ErrNoRows) {
		return false, nil
	}
	return err == nil, err
}

// ---- shared HMAC-keyed quota ---------------------------------------------

type SharedQuotaKey struct {
	Scope          string
	IdentifierHMAC []byte
	KeyID          string
	WindowStart    time.Time
	WindowEnd      time.Time
	Limit          int64
}

type QuotaDecision struct {
	Allowed   bool
	Current   int64
	Limit     int64
	Requested int64
	Remaining int64
	RetryAt   time.Time
}

// CheckSharedQuota takes the same advisory lock and reads the aggregate quota
// without consuming it. Authentication callers use this as an atomic
// pre-verification admission gate so an already exhausted account/IP/global
// window rejects even correct credentials.
func (q *Queries) CheckSharedQuota(ctx context.Context, keys []SharedQuotaKey, amount int64) (QuotaDecision, error) {
	if amount <= 0 || len(keys) == 0 {
		return QuotaDecision{}, ErrInvalidQuota
	}
	if !q.inTx {
		var decision QuotaDecision
		err := q.InTxRetry(ctx, func(tx *Queries) error {
			var err error
			decision, err = tx.CheckSharedQuota(ctx, keys, amount)
			return err
		})
		return decision, err
	}
	return q.sharedQuotaDecision(ctx, keys, amount, false)
}

func (q *Queries) AcquireSharedQuota(ctx context.Context, keys []SharedQuotaKey, amount int64) (QuotaDecision, error) {
	if amount <= 0 || len(keys) == 0 {
		return QuotaDecision{}, ErrInvalidQuota
	}
	if !q.inTx {
		var decision QuotaDecision
		err := q.InTxRetry(ctx, func(tx *Queries) error {
			var err error
			decision, err = tx.AcquireSharedQuota(ctx, keys, amount)
			return err
		})
		return decision, err
	}
	return q.sharedQuotaDecision(ctx, keys, amount, true)
}

func (q *Queries) sharedQuotaDecision(ctx context.Context, keys []SharedQuotaKey, amount int64, consume bool) (QuotaDecision, error) {
	// Rotation keys represent aliases for one logical scope/window.  Require
	// one window and limit so callers cannot accidentally combine unrelated
	// quotas under one advisory lock.
	first := keys[0]
	if first.Scope == "" || len(first.IdentifierHMAC) == 0 || first.KeyID == "" || first.WindowStart.IsZero() || first.WindowEnd.IsZero() || !first.WindowEnd.After(first.WindowStart) || first.Limit <= 0 {
		return QuotaDecision{}, ErrInvalidQuota
	}
	limit := first.Limit
	identifiers := make([][]byte, 0, len(keys))
	seen := make(map[string]struct{}, len(keys))
	for _, key := range keys {
		if key.Scope != first.Scope || !key.WindowStart.Equal(first.WindowStart) || !key.WindowEnd.Equal(first.WindowEnd) || key.Limit != first.Limit || key.KeyID == "" || len(key.IdentifierHMAC) == 0 {
			return QuotaDecision{}, ErrInvalidQuota
		}
		id := string(key.IdentifierHMAC)
		if _, ok := seen[id]; ok {
			continue
		}
		seen[id] = struct{}{}
		identifiers = append(identifiers, cloneBytes(key.IdentifierHMAC))
	}
	sort.Slice(identifiers, func(i, j int) bool { return string(identifiers[i]) < string(identifiers[j]) })
	windowKey := first.WindowStart.UTC().Format(time.RFC3339Nano)
	if err := q.g.LockRateLimitWindow(ctx, dbgen.LockRateLimitWindowParams{Column1: pgTextS(first.Scope), Column2: windowKey}); err != nil {
		return QuotaDecision{}, err
	}
	current, err := q.g.SumRateLimitBuckets(ctx, dbgen.SumRateLimitBucketsParams{
		Scope: first.Scope, WindowStart: pgTZ(&first.WindowStart), Column3: identifiers,
	})
	if err != nil {
		return QuotaDecision{}, err
	}
	decision := QuotaDecision{Current: current, Limit: limit, Requested: amount, RetryAt: first.WindowEnd}
	if current > limit || amount > limit-current {
		decision.Remaining = maxInt64(0, limit-current)
		return decision, nil
	}
	if !consume {
		decision.Allowed = true
		return decision, nil
	}
	// Only the first (current) key is incremented.  The sum includes all
	// previous key IDs, so rotating the active key cannot reset the quota.
	if _, err := q.g.UpsertRateLimitBucket(ctx, dbgen.UpsertRateLimitBucketParams{
		Scope: first.Scope, IdentifierHmac: cloneBytes(first.IdentifierHMAC), KeyID: first.KeyID,
		WindowStart: pgTZ(&first.WindowStart), WindowEnd: pgTZ(&first.WindowEnd), HitCount: amount,
	}); err != nil {
		return QuotaDecision{}, err
	}
	decision.Current += amount
	decision.Remaining = limit - decision.Current
	decision.Allowed = true
	return decision, nil
}

func maxInt64(a, b int64) int64 {
	if a > b {
		return a
	}
	return b
}

// ---- audience snapshots --------------------------------------------------

func (q *Queries) AddAudienceSnapshotMember(ctx context.Context, snapshotID uuid.UUID, ordinal int64, resourceID uuid.UUID, eligible bool, exclusionCode *string) error {
	if snapshotID == uuid.Nil || resourceID == uuid.Nil || ordinal < 0 {
		return ErrInvalidSnapshot
	}
	if !q.inTx {
		return q.InTxRetry(ctx, func(tx *Queries) error {
			return tx.AddAudienceSnapshotMember(ctx, snapshotID, ordinal, resourceID, eligible, exclusionCode)
		})
	}
	if _, err := q.g.LockAudienceSnapshot(ctx, pgUUID(snapshotID)); errors.Is(err, pgx.ErrNoRows) {
		return ErrInvalidSnapshot
	} else if err != nil {
		return err
	}
	return q.g.AddAudienceSnapshotMember(ctx, dbgen.AddAudienceSnapshotMemberParams{
		SnapshotID: pgUUID(snapshotID), Ordinal: ordinal, ResourceID: pgUUID(resourceID), Eligible: eligible, ExclusionCode: pgText(exclusionCode),
	})
}

// ---- delivery attempts ---------------------------------------------------

type DeliveryAttempt struct {
	ID                uuid.UUID
	Channel           string
	AccountID         *uuid.UUID
	DeviceID          *uuid.UUID
	JobID             *uuid.UUID
	ItemID            *uuid.UUID
	Status            string
	AttemptNumber     int32
	ProviderReference *string
	ProviderOutcome   *string
	ErrorCode         *string
	EncryptedPayload  []byte
	DeliveryKeyID     *string
	PayloadExpiresAt  *time.Time
	AcceptedAt        *time.Time
	CreatedAt         time.Time
	UpdatedAt         time.Time
	LeaseOwner        *string
	LeaseToken        uuid.UUID
	LeaseUntil        *time.Time
}

type DeliveryAttemptParams struct {
	ID               uuid.UUID
	Channel          string
	AccountID        *uuid.UUID
	DeviceID         *uuid.UUID
	JobID            *uuid.UUID
	ItemID           *uuid.UUID
	Status           string
	AttemptNumber    int32
	EncryptedPayload []byte
	DeliveryKeyID    *string
	PayloadExpiresAt *time.Time
}

func deliveryAttemptFromRow(r dbgen.DeliveryAttempt) DeliveryAttempt {
	return DeliveryAttempt{
		ID: goUUID(r.ID), Channel: r.Channel, AccountID: uuidPtrFromPG(r.AccountID), DeviceID: uuidPtrFromPG(r.DeviceID),
		JobID: uuidPtrFromPG(r.JobID), ItemID: uuidPtrFromPG(r.ItemID), Status: r.Status, AttemptNumber: r.AttemptNumber,
		ProviderReference: textPtrFromPG(r.ProviderReference), ProviderOutcome: textPtrFromPG(r.ProviderOutcome), ErrorCode: textPtrFromPG(r.ErrorCode),
		EncryptedPayload: cloneBytes(r.EncryptedPayload), DeliveryKeyID: textPtrFromPG(r.DeliveryKeyID), PayloadExpiresAt: timePtrFromPG(r.PayloadExpiresAt),
		AcceptedAt: timePtrFromPG(r.AcceptedAt), CreatedAt: timeFromPG(r.CreatedAt), UpdatedAt: timeFromPG(r.UpdatedAt),
		LeaseOwner: textPtrFromPG(r.LeaseOwner), LeaseToken: goUUID(r.LeaseToken), LeaseUntil: timePtrFromPG(r.LeaseUntil),
	}
}

func (q *Queries) CreateDeliveryAttempt(ctx context.Context, p DeliveryAttemptParams) error {
	if p.ID == uuid.Nil || p.Channel == "" || p.Status == "" || p.AttemptNumber < 0 {
		return ErrInvalidDeliveryAttempt
	}
	return q.g.CreateDeliveryAttempt(ctx, dbgen.CreateDeliveryAttemptParams{
		ID: pgUUID(p.ID), Channel: p.Channel, AccountID: pgUUIDPtr(p.AccountID), DeviceID: pgUUIDPtr(p.DeviceID),
		JobID: pgUUIDPtr(p.JobID), ItemID: pgUUIDPtr(p.ItemID), Status: p.Status, AttemptNumber: p.AttemptNumber,
		EncryptedPayload: cloneBytes(p.EncryptedPayload), DeliveryKeyID: pgText(p.DeliveryKeyID), PayloadExpiresAt: pgTZ(p.PayloadExpiresAt),
	})
}

func (q *Queries) GetDeliveryAttempt(ctx context.Context, id uuid.UUID) (*DeliveryAttempt, error) {
	if id == uuid.Nil {
		return nil, nil
	}
	r, err := q.g.GetDeliveryAttempt(ctx, pgUUID(id))
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	v := deliveryAttemptFromRow(r)
	return &v, nil
}

func (q *Queries) UpdateDeliveryAttemptOutcome(ctx context.Context, id uuid.UUID, status string, providerReference, providerOutcome, errorCode *string, acceptedAt *time.Time) error {
	if id == uuid.Nil || status == "" {
		return ErrInvalidDeliveryAttempt
	}
	return q.g.UpdateDeliveryAttemptOutcome(ctx, dbgen.UpdateDeliveryAttemptOutcomeParams{
		ID: pgUUID(id), Status: status, ProviderReference: pgText(providerReference), ProviderOutcome: pgText(providerOutcome),
		ErrorCode: pgText(errorCode), AcceptedAt: pgTZ(acceptedAt),
	})
}

// ClearDeliveryAttemptPayload atomically removes the encrypted delivery
// secret and its key identifier once the attempt is terminal or its payload
// has expired.  Retryable statuses do not satisfy the predicate, so a
// cleanup racing an outcome update cannot erase a payload needed for retry.
func (q *Queries) ClearDeliveryAttemptPayload(ctx context.Context, id uuid.UUID, now time.Time) (bool, error) {
	if id == uuid.Nil {
		return false, ErrInvalidDeliveryAttempt
	}
	if now.IsZero() {
		return false, ErrInvalidRetentionWindow
	}
	clearedID, err := q.g.ClearDeliveryAttemptPayload(ctx, dbgen.ClearDeliveryAttemptPayloadParams{
		ID: pgUUID(id), PayloadExpiresAt: pgTZ(&now),
	})
	if errors.Is(err, pgx.ErrNoRows) {
		return false, nil
	}
	if err != nil {
		return false, err
	}
	return clearedID.Valid, nil
}

// ---- admin memberships, sessions, and challenges ------------------------

type AdminMembership struct {
	ID                   uuid.UUID
	UserID               uuid.UUID
	Permissions          []string
	Active               bool
	TotpSecretCiphertext []byte
	TotpKeyID            *string
	TotpEnrolledAt       *time.Time
	CreatedAt            time.Time
	UpdatedAt            time.Time
	RevokedAt            *time.Time
}

type AdminMembershipParams struct {
	ID                   uuid.UUID
	UserID               uuid.UUID
	Permissions          []string
	Active               bool
	TotpSecretCiphertext []byte
	TotpKeyID            *string
	TotpEnrolledAt       *time.Time
	RevokedAt            *time.Time
}

func adminMembershipFromRow(r dbgen.AdminMembership) AdminMembership {
	return AdminMembership{
		ID: goUUID(r.ID), UserID: goUUID(r.UserID), Permissions: append([]string(nil), r.Permissions...), Active: r.Active,
		TotpSecretCiphertext: cloneBytes(r.TotpSecretCiphertext), TotpKeyID: textPtrFromPG(r.TotpKeyID), TotpEnrolledAt: timePtrFromPG(r.TotpEnrolledAt),
		CreatedAt: timeFromPG(r.CreatedAt), UpdatedAt: timeFromPG(r.UpdatedAt), RevokedAt: timePtrFromPG(r.RevokedAt),
	}
}

func (q *Queries) GetAdminMembership(ctx context.Context, userID uuid.UUID) (*AdminMembership, error) {
	if userID == uuid.Nil {
		return nil, nil
	}
	r, err := q.g.GetAdminMembership(ctx, pgUUID(userID))
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	v := adminMembershipFromRow(r)
	return &v, nil
}

func (q *Queries) UpsertAdminMembership(ctx context.Context, p AdminMembershipParams) error {
	if p.ID == uuid.Nil || p.UserID == uuid.Nil {
		return ErrInvalidMembership
	}
	permissions := append([]string(nil), p.Permissions...)
	if permissions == nil {
		permissions = []string{}
	}
	return q.g.UpsertAdminMembership(ctx, dbgen.UpsertAdminMembershipParams{
		ID: pgUUID(p.ID), UserID: pgUUID(p.UserID), Permissions: permissions, Active: p.Active,
		TotpSecretCiphertext: cloneBytes(p.TotpSecretCiphertext), TotpKeyID: pgText(p.TotpKeyID), TotpEnrolledAt: pgTZ(p.TotpEnrolledAt), RevokedAt: pgTZ(p.RevokedAt),
	})
}

func (q *Queries) RevokeAdminMembership(ctx context.Context, userID uuid.UUID) error {
	if userID == uuid.Nil {
		return nil
	}
	return q.g.RevokeAdminMembership(ctx, pgUUID(userID))
}

func (q *Queries) RevokeAdminSessionsForUser(ctx context.Context, userID uuid.UUID) error {
	if userID == uuid.Nil {
		return nil
	}
	return q.g.RevokeAdminSessionsForUser(ctx, pgUUID(userID))
}

func (q *Queries) RevokeAdminLoginChallengesForUser(ctx context.Context, userID uuid.UUID) error {
	if userID == uuid.Nil {
		return nil
	}
	return q.g.RevokeAdminLoginChallengesForUser(ctx, pgUUID(userID))
}

// ---- administrative jobs and recipient items -----------------------------

var ErrIdempotencyConflict = errors.New("idempotency key belongs to a different operation")

func optionalUUIDEqual(a, b *uuid.UUID) bool {
	if a == nil || b == nil {
		return a == nil && b == nil
	}
	return *a == *b
}

func optionalStringEqual(a, b *string) bool {
	if a == nil || b == nil {
		return a == nil && b == nil
	}
	return *a == *b
}

// ---- reports and report notes ---------------------------------------------

type Report struct {
	ID             uuid.UUID
	ReporterUserID *uuid.UUID
	TargetID       *uuid.UUID
	TargetKind     *string
	TargetName     *string
	TargetDeleted  bool
	Body           string
	LegacyText     *string
	Status         string
	AssigneeUserID *uuid.UUID
	Revision       int64
	RequestID      *string
	CreatedAt      time.Time
	UpdatedAt      time.Time
	ResolvedAt     *time.Time
}

type ReportParams struct {
	ID             uuid.UUID
	ReporterUserID *uuid.UUID
	TargetID       *uuid.UUID
	TargetKind     *string
	TargetName     *string
	TargetDeleted  bool
	Body           string
	LegacyText     *string
	RequestID      *string
}

type ReportTargetSnapshot struct {
	ID      uuid.UUID
	Name    string
	Deleted bool
}

func reportFromRow(r dbgen.Report) Report {
	return Report{
		ID:             goUUID(r.ID),
		ReporterUserID: uuidPtrFromPG(r.ReporterUserID),
		TargetID:       uuidPtrFromPG(r.TargetID),
		TargetKind:     textPtrFromPG(r.TargetKind),
		TargetName:     textPtrFromPG(r.TargetName),
		TargetDeleted:  r.TargetDeleted,
		Body:           r.Body,
		LegacyText:     textPtrFromPG(r.LegacyText),
		Status:         r.Status,
		AssigneeUserID: uuidPtrFromPG(r.AssigneeUserID),
		Revision:       r.Revision,
		RequestID:      textPtrFromPG(r.RequestID),
		CreatedAt:      timeFromPG(r.CreatedAt),
		UpdatedAt:      timeFromPG(r.UpdatedAt),
		ResolvedAt:     timePtrFromPG(r.ResolvedAt),
	}
}

func ReportMatches(p ReportParams, existing Report) bool {
	// target_name and target_deleted may be filled from the current user row
	// while the report is inserted. A retry of the same structured submission
	// omits those server-derived snapshot fields. The deletion bit is also
	// server-owned: a replay can observe a target after it was deleted, so a
	// user-target match must remain idempotent even when that bit changed.
	userTargetMatch := p.TargetID != nil && optionalUUIDEqual(p.TargetID, existing.TargetID) &&
		(p.TargetKind == nil || *p.TargetKind == "user" || *p.TargetKind == "account")
	targetSnapshotMatches := userTargetMatch && p.TargetName == nil
	targetFieldsMatch := optionalStringEqual(p.TargetName, existing.TargetName) &&
		(userTargetMatch || p.TargetDeleted == existing.TargetDeleted)
	return optionalUUIDEqual(p.ReporterUserID, existing.ReporterUserID) &&
		optionalUUIDEqual(p.TargetID, existing.TargetID) &&
		optionalStringEqual(p.TargetKind, existing.TargetKind) &&
		(targetSnapshotMatches || targetFieldsMatch) && p.Body == existing.Body &&
		optionalStringEqual(p.LegacyText, existing.LegacyText)
}

func reportMatches(p ReportParams, existing Report) bool {
	return ReportMatches(p, existing)
}

func (q *Queries) CreateReport(ctx context.Context, p ReportParams) (*Report, error) {
	if p.ID == uuid.Nil || p.Body == "" {
		return nil, ErrInvalidJob
	}
	r, err := q.g.CreateReport(ctx, dbgen.CreateReportParams{
		ID: pgUUID(p.ID), ReporterUserID: pgUUIDPtr(p.ReporterUserID), TargetID: pgUUIDPtr(p.TargetID),
		TargetKind: pgText(p.TargetKind), TargetName: pgText(p.TargetName), TargetDeleted: p.TargetDeleted,
		Body: p.Body, LegacyText: pgText(p.LegacyText), RequestID: pgText(p.RequestID),
	})
	if err != nil {
		return nil, err
	}
	v := reportFromRow(r)
	if p.RequestID != nil && !reportMatches(p, v) {
		return nil, ErrIdempotencyConflict
	}
	return &v, nil
}

// LockReportTarget serializes report target snapshots with the user deletion
// paths. The lock is transaction-scoped and has no durable state of its own.
func (q *Queries) LockReportTarget(ctx context.Context, id uuid.UUID) error {
	if id == uuid.Nil {
		return ErrInvalidJob
	}
	return q.g.LockReportTarget(ctx, id.String())
}

// InsertReport returns inserted=false when another transaction already won
// the request-key race. Callers can then replay that row without consuming a
// quota unit or emitting a duplicate audit event.
func (q *Queries) InsertReport(ctx context.Context, p ReportParams) (*Report, bool, error) {
	if p.ID == uuid.Nil || p.Body == "" {
		return nil, false, ErrInvalidJob
	}
	r, err := q.g.InsertReport(ctx, dbgen.InsertReportParams{
		ID: pgUUID(p.ID), ReporterUserID: pgUUIDPtr(p.ReporterUserID), TargetID: pgUUIDPtr(p.TargetID),
		TargetKind: pgText(p.TargetKind), TargetName: pgText(p.TargetName), TargetDeleted: p.TargetDeleted,
		Body: p.Body, LegacyText: pgText(p.LegacyText), RequestID: pgText(p.RequestID),
	})
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, false, nil
	}
	if err != nil {
		return nil, false, err
	}
	v := reportFromRow(r)
	return &v, true, nil
}

func (q *Queries) GetReport(ctx context.Context, id uuid.UUID) (*Report, error) {
	if id == uuid.Nil {
		return nil, nil
	}
	r, err := q.g.GetReport(ctx, pgUUID(id))
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	v := reportFromRow(r)
	return &v, nil
}

func (q *Queries) GetReportByRequestID(ctx context.Context, requestID string) (*Report, error) {
	requestID = strings.TrimSpace(requestID)
	if requestID == "" {
		return nil, nil
	}
	r, err := q.g.GetReportByRequestID(ctx, pgTextS(requestID))
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	v := reportFromRow(r)
	return &v, nil
}

func (q *Queries) GetReportTargetSnapshot(ctx context.Context, id uuid.UUID) (*ReportTargetSnapshot, error) {
	if id == uuid.Nil {
		return nil, nil
	}
	r, err := q.g.GetReportTargetSnapshot(ctx, pgUUID(id))
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	return &ReportTargetSnapshot{ID: goUUID(r.ID), Name: r.Username.String, Deleted: r.IsDeleted}, nil
}

// ListReportsPage applies a stable (created_at, id) keyset cursor and an
// optional substring search. The cursor values are exclusive, so inserting a
// report while an inbox is being paged cannot duplicate an existing item.
func (q *Queries) ListReportsPage(ctx context.Context, status, search string, beforeCreated *time.Time, beforeID *uuid.UUID, limit int) ([]Report, error) {
	if limit <= 0 {
		return nil, ErrInvalidJob
	}
	if beforeCreated == nil {
		beforeID = nil
	}
	var cursorID pgtype.UUID
	if beforeID != nil {
		cursorID = pgUUID(*beforeID)
	}
	rs, err := q.g.ListReportsPage(ctx, dbgen.ListReportsPageParams{
		Column1: strings.TrimSpace(status), Column2: pgTZ(beforeCreated), Column3: cursorID,
		Column4: strings.TrimSpace(search), Limit: int32(limit),
	})
	if err != nil {
		return nil, err
	}
	out := make([]Report, 0, len(rs))
	for _, r := range rs {
		out = append(out, reportFromRow(r))
	}
	return out, nil
}

func (q *Queries) UpdateReportIfRevision(ctx context.Context, id uuid.UUID, revision int64, status string, assigneeUserID *uuid.UUID, assigneeSet ...bool) (*Report, bool, error) {
	if id == uuid.Nil || revision <= 0 {
		return nil, false, ErrInvalidJob
	}
	if status != "" && status != "open" && status != "resolved" && status != "dismissed" {
		return nil, false, ErrInvalidJob
	}
	setAssignee := assigneeUserID != nil
	if len(assigneeSet) > 0 {
		setAssignee = assigneeSet[0]
	}
	r, err := q.g.UpdateReportIfRevision(ctx, dbgen.UpdateReportIfRevisionParams{
		ID: pgUUID(id), Column2: status, AssigneeUserID: pgUUIDPtr(assigneeUserID), Revision: revision, AssigneeSet: setAssignee,
	})
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, false, nil
	}
	if err != nil {
		return nil, false, err
	}
	v := reportFromRow(r)
	return &v, true, nil
}

type ReportNote struct {
	ID           uuid.UUID
	ReportID     uuid.UUID
	AuthorUserID *uuid.UUID
	Body         string
	CreatedAt    time.Time
}

type ReportNoteParams struct {
	ID           uuid.UUID
	ReportID     uuid.UUID
	AuthorUserID *uuid.UUID
	Body         string
}

func reportNoteFromRow(r dbgen.ReportNote) ReportNote {
	return ReportNote{ID: goUUID(r.ID), ReportID: goUUID(r.ReportID), AuthorUserID: uuidPtrFromPG(r.AuthorUserID), Body: r.Body, CreatedAt: timeFromPG(r.CreatedAt)}
}

func (q *Queries) CreateReportNote(ctx context.Context, p ReportNoteParams) (*ReportNote, error) {
	if p.ID == uuid.Nil || p.ReportID == uuid.Nil || p.Body == "" {
		return nil, ErrInvalidJob
	}
	r, err := q.g.CreateReportNote(ctx, dbgen.CreateReportNoteParams{ID: pgUUID(p.ID), ReportID: pgUUID(p.ReportID), AuthorUserID: pgUUIDPtr(p.AuthorUserID), Body: p.Body})
	if err != nil {
		return nil, err
	}
	v := reportNoteFromRow(r)
	return &v, nil
}

func (q *Queries) ListReportNotes(ctx context.Context, reportID uuid.UUID, limit int) ([]ReportNote, error) {
	if reportID == uuid.Nil || limit <= 0 {
		return nil, ErrInvalidJob
	}
	rs, err := q.g.ListReportNotes(ctx, dbgen.ListReportNotesParams{ReportID: pgUUID(reportID), Limit: int32(limit)})
	if err != nil {
		return nil, err
	}
	out := make([]ReportNote, 0, len(rs))
	for _, r := range rs {
		out = append(out, reportNoteFromRow(r))
	}
	return out, nil
}

func (q *Queries) ListReportNotesPage(ctx context.Context, reportID uuid.UUID, beforeCreated *time.Time, beforeID *uuid.UUID, limit int) ([]ReportNote, error) {
	if reportID == uuid.Nil || limit <= 0 {
		return nil, ErrInvalidJob
	}
	if beforeCreated == nil {
		beforeID = nil
	}
	var cursorID pgtype.UUID
	if beforeID != nil {
		cursorID = pgUUID(*beforeID)
	}
	rs, err := q.g.ListReportNotesPage(ctx, dbgen.ListReportNotesPageParams{
		ReportID: pgUUID(reportID), Column2: pgTZ(beforeCreated), Column3: cursorID, Limit: int32(limit),
	})
	if err != nil {
		return nil, err
	}
	out := make([]ReportNote, 0, len(rs))
	for _, r := range rs {
		out = append(out, reportNoteFromRow(r))
	}
	return out, nil
}

// ---- security incidents and audit events ---------------------------------

type SecurityIncident struct {
	ID             uuid.UUID
	AccountID      uuid.UUID
	ActorID        *uuid.UUID
	Reason         string
	PreviousState  *string
	NewState       string
	AuthGeneration int64
	Metadata       []byte
	CreatedAt      time.Time
}

type SecurityIncidentParams struct {
	ID             uuid.UUID
	AccountID      uuid.UUID
	ActorID        *uuid.UUID
	Reason         string
	PreviousState  *string
	NewState       string
	AuthGeneration int64
	Metadata       []byte
}

func securityIncidentFromRow(r dbgen.SecurityIncident) SecurityIncident {
	return SecurityIncident{ID: goUUID(r.ID), AccountID: goUUID(r.AccountID), ActorID: uuidPtrFromPG(r.ActorID), Reason: r.Reason, PreviousState: textPtrFromPG(r.PreviousState), NewState: r.NewState, AuthGeneration: r.AuthGeneration, Metadata: cloneBytes(r.Metadata), CreatedAt: timeFromPG(r.CreatedAt)}
}

func (q *Queries) CreateSecurityIncident(ctx context.Context, p SecurityIncidentParams) error {
	if p.ID == uuid.Nil || p.AccountID == uuid.Nil || p.Reason == "" || p.NewState == "" || p.AuthGeneration < 0 {
		return ErrInvalidJob
	}
	return q.g.CreateSecurityIncident(ctx, dbgen.CreateSecurityIncidentParams{ID: pgUUID(p.ID), AccountID: pgUUID(p.AccountID), ActorID: pgUUIDPtr(p.ActorID), Reason: p.Reason, PreviousState: pgText(p.PreviousState), NewState: p.NewState, AuthGeneration: p.AuthGeneration, Metadata: cloneJSON(p.Metadata)})
}

func (q *Queries) ListSecurityIncidentsForAccount(ctx context.Context, accountID uuid.UUID, limit int) ([]SecurityIncident, error) {
	if accountID == uuid.Nil || limit <= 0 {
		return nil, ErrInvalidJob
	}
	rs, err := q.g.ListSecurityIncidentsForAccount(ctx, dbgen.ListSecurityIncidentsForAccountParams{AccountID: pgUUID(accountID), Limit: int32(limit)})
	if err != nil {
		return nil, err
	}
	out := make([]SecurityIncident, 0, len(rs))
	for _, r := range rs {
		out = append(out, securityIncidentFromRow(r))
	}
	return out, nil
}

type AuditEvent struct {
	ID              uuid.UUID
	ActorID         *uuid.UUID
	TargetAccountID *uuid.UUID
	Action          string
	Reason          *string
	Outcome         *string
	Metadata        []byte
	CreatedAt       time.Time
}

type AuditEventParams struct {
	ID              uuid.UUID
	ActorID         *uuid.UUID
	TargetAccountID *uuid.UUID
	Action          string
	Reason          *string
	Outcome         *string
	Metadata        []byte
}

func auditEventFromRow(r dbgen.AuditEvent) AuditEvent {
	return AuditEvent{ID: goUUID(r.ID), ActorID: uuidPtrFromPG(r.ActorID), TargetAccountID: uuidPtrFromPG(r.TargetAccountID), Action: r.Action, Reason: textPtrFromPG(r.Reason), Outcome: textPtrFromPG(r.Outcome), Metadata: cloneBytes(r.Metadata), CreatedAt: timeFromPG(r.CreatedAt)}
}

func (q *Queries) CreateAuditEvent(ctx context.Context, p AuditEventParams) error {
	if p.ID == uuid.Nil || p.Action == "" {
		return ErrInvalidJob
	}
	return q.g.CreateAuditEvent(ctx, dbgen.CreateAuditEventParams{ID: pgUUID(p.ID), ActorID: pgUUIDPtr(p.ActorID), TargetAccountID: pgUUIDPtr(p.TargetAccountID), Action: p.Action, Reason: pgText(p.Reason), Outcome: pgText(p.Outcome), Metadata: cloneJSON(p.Metadata)})
}

func (q *Queries) ListAuditEvents(ctx context.Context, before *time.Time, limit int) ([]AuditEvent, error) {
	if limit <= 0 {
		return nil, ErrInvalidJob
	}
	rs, err := q.g.ListAuditEvents(ctx, dbgen.ListAuditEventsParams{Column1: pgTZ(before), Limit: int32(limit)})
	if err != nil {
		return nil, err
	}
	out := make([]AuditEvent, 0, len(rs))
	for _, r := range rs {
		out = append(out, auditEventFromRow(r))
	}
	return out, nil
}

// ---- device registrations and communication preferences ------------------

type CommunicationPreferences struct {
	UserID               uuid.UUID
	SecurityEmailEnabled bool
	GeneralEmailEnabled  bool
	PushEnabled          bool
	UpdatedAt            time.Time
}

func communicationPreferencesFromRow(r dbgen.CommunicationPreference) CommunicationPreferences {
	return CommunicationPreferences{UserID: goUUID(r.UserID), SecurityEmailEnabled: r.SecurityEmailEnabled, GeneralEmailEnabled: r.GeneralEmailEnabled, PushEnabled: r.PushEnabled, UpdatedAt: timeFromPG(r.UpdatedAt)}
}

func (q *Queries) GetCommunicationPreferences(ctx context.Context, userID uuid.UUID) (*CommunicationPreferences, error) {
	if userID == uuid.Nil {
		return nil, nil
	}
	r, err := q.g.GetCommunicationPreferences(ctx, pgUUID(userID))
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	v := communicationPreferencesFromRow(r)
	return &v, nil
}

func (q *Queries) UpsertCommunicationPreferences(ctx context.Context, userID uuid.UUID, securityEmailEnabled, generalEmailEnabled, pushEnabled bool) (*CommunicationPreferences, error) {
	if userID == uuid.Nil {
		return nil, ErrInvalidJob
	}
	r, err := q.g.UpsertCommunicationPreferences(ctx, dbgen.UpsertCommunicationPreferencesParams{UserID: pgUUID(userID), SecurityEmailEnabled: securityEmailEnabled, GeneralEmailEnabled: generalEmailEnabled, PushEnabled: pushEnabled})
	if err != nil {
		return nil, err
	}
	v := communicationPreferencesFromRow(r)
	return &v, nil
}
