-- Additive storage queries for web administration and email-link auth.
-- Callers use the db.Queries facade below these generated methods so service
-- code does not duplicate SQL or accidentally escape a caller transaction.

-- Canonical email claims -----------------------------------------------------

-- name: BackfillEmailLoginClaims :exec
INSERT INTO email_login_claims
    (canonical_email, owner_user_id, state, is_ambiguous, blocked_reason)
SELECT
    lower(btrim(email)),
    CASE WHEN count(*) = 1 THEN (array_agg(id ORDER BY id))[1] ELSE NULL END,
    CASE WHEN count(*) = 1 THEN 'owned' ELSE 'blocked' END,
    count(*) > 1,
    CASE WHEN count(*) > 1 THEN 'duplicate_verified_accounts' ELSE NULL END
FROM users
WHERE is_deleted = FALSE
  AND email_confirmed = TRUE
  AND email IS NOT NULL
  AND btrim(email) <> ''
GROUP BY lower(btrim(email))
ON CONFLICT (canonical_email) DO UPDATE
SET owner_user_id = EXCLUDED.owner_user_id,
    state = EXCLUDED.state,
    is_ambiguous = EXCLUDED.is_ambiguous,
    blocked_reason = EXCLUDED.blocked_reason,
    updated_at = now();

-- name: GetEmailLoginClaim :one
SELECT canonical_email, owner_user_id, state, is_ambiguous, blocked_reason,
       created_at, updated_at
FROM email_login_claims
WHERE canonical_email = $1;

-- name: LockEmailLoginClaim :one
SELECT canonical_email, owner_user_id, state, is_ambiguous, blocked_reason,
       created_at, updated_at
FROM email_login_claims
WHERE canonical_email = $1
FOR UPDATE;

-- name: ClaimEmailLoginClaim :one
INSERT INTO email_login_claims
    (canonical_email, owner_user_id, state, is_ambiguous, blocked_reason)
VALUES ($1, $2, 'owned', FALSE, NULL)
ON CONFLICT (canonical_email) DO UPDATE
SET owner_user_id = EXCLUDED.owner_user_id,
    state = 'owned',
    is_ambiguous = FALSE,
    blocked_reason = NULL,
    updated_at = now()
WHERE email_login_claims.state = 'available'
   OR email_login_claims.owner_user_id = EXCLUDED.owner_user_id
RETURNING canonical_email, owner_user_id, state, is_ambiguous, blocked_reason,
          created_at, updated_at;

-- name: SetEmailLoginClaim :exec
UPDATE email_login_claims
SET owner_user_id = $2,
    state = $3,
    is_ambiguous = $4,
    blocked_reason = $5,
    updated_at = now()
WHERE canonical_email = $1;

-- name: ListVerifiedUsersForEmailClaim :many
SELECT id
FROM users
WHERE lower(btrim(email)) = $1
  AND email_confirmed = TRUE
  AND is_deleted = FALSE
ORDER BY id;

-- User security state --------------------------------------------------------
-- name: GetUserSecurityState :one
SELECT id, email, email_confirmed, account_activated, is_deleted, auth_generation, security_state,
       password_disabled, password_reset_required, compromised_at
FROM users
WHERE id = $1;

-- name: LockUserSecurityState :one
SELECT id, email, email_confirmed, account_activated, is_deleted, auth_generation, security_state,
       password_disabled, password_reset_required, compromised_at
FROM users
WHERE id = $1
FOR UPDATE;

-- name: AdvanceUserAuthGeneration :one
UPDATE users
SET auth_generation = auth_generation + 1,
    update_date = now()
WHERE id = $1
RETURNING auth_generation;

-- name: SetUserSecurityState :exec
UPDATE users
SET security_state = $2,
    password_disabled = $3,
    password_reset_required = $4,
    compromised_at = $5,
    update_date = now()
WHERE id = $1;

-- Soft deletion is a containment boundary.  It advances the generation only
-- once, clears legacy action URLs/codes, and disables password use while the
-- caller holds the user row lock.
-- name: ContainUser :one
UPDATE users
SET is_deleted = TRUE,
    security_state = 'deleted',
    password_disabled = TRUE,
    password_reset_required = TRUE,
    auth_generation = auth_generation + 1,
    code = NULL,
    code_expiration = NULL,
    reset_password_url = NULL,
    reset_password_expiration = NULL,
    deletion_url = NULL,
    email_confirmation_url = NULL,
    email_confirmation_expires_at = NULL,
    update_date = now()
WHERE id = $1 AND is_deleted = FALSE
RETURNING auth_generation;

-- name: ClearUserRecoveryRestriction :exec
UPDATE users
SET security_state = 'normal',
    password_disabled = FALSE,
    password_reset_required = FALSE,
    compromised_at = NULL,
    failed_login_attempts = 0,
    update_date = now()
WHERE id = $1;

-- Action tokens -------------------------------------------------------------

-- name: CreateAccountActionToken :exec
INSERT INTO account_action_tokens
    (id, token_hash, purpose, account_id, email_binding, auth_generation, expires_at,
     delivery_attempt_id, created_at, updated_at)
VALUES ($1, $2, $3, $4, $5, $6, $7, $8, now(), now());

-- name: GetAccountActionTokenByHash :one
SELECT id, token_hash, purpose, account_id, email_binding, auth_generation, expires_at,
       consumed_at, revoked_at, delivery_attempt_id, created_at, updated_at
FROM account_action_tokens
WHERE token_hash = $1;

-- name: GetAccountActionTokenByID :one
SELECT id, token_hash, purpose, account_id, email_binding, auth_generation, expires_at,
       consumed_at, revoked_at, delivery_attempt_id, created_at, updated_at
FROM account_action_tokens
WHERE id = sqlc.arg('id')::uuid;

-- name: LockAccountActionTokenByHash :one
SELECT id, token_hash, purpose, account_id, email_binding, auth_generation, expires_at,
       consumed_at, revoked_at, delivery_attempt_id, created_at, updated_at
FROM account_action_tokens
WHERE token_hash = $1
FOR UPDATE;

-- The update is the single-use boundary.  Concurrent redemptions can both
-- read a token, but only one can satisfy consumed_at/revoked_at being NULL.
-- Purpose and expiry are checked here as well as in the service.
-- name: ConsumeAccountActionToken :one
UPDATE account_action_tokens
SET consumed_at = now(), updated_at = now()
WHERE token_hash = $1
  AND purpose = $2
  AND consumed_at IS NULL
  AND revoked_at IS NULL
  AND expires_at > $3
RETURNING id, token_hash, purpose, account_id, email_binding, auth_generation, expires_at,
          consumed_at, revoked_at, delivery_attempt_id, created_at, updated_at;

-- name: RevokeAccountActionTokens :exec
UPDATE account_action_tokens
SET revoked_at = COALESCE(revoked_at, now()), updated_at = now()
WHERE account_id = $1
  AND ($2::text = '' OR purpose = $2)
  AND consumed_at IS NULL
  AND revoked_at IS NULL;

-- Delivery attempts ---------------------------------------------------------
-- name: CreateDeliveryAttempt :exec
INSERT INTO delivery_attempts
    (id, channel, account_id, device_id, job_id, item_id, status, attempt_number,
     encrypted_payload, delivery_key_id, payload_expires_at, created_at, updated_at)
VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, now(), now());

-- name: GetDeliveryAttempt :one
SELECT id, channel, account_id, device_id, job_id, item_id, status, attempt_number,
       provider_reference, provider_outcome, error_code, encrypted_payload,
       delivery_key_id, payload_expires_at, accepted_at, created_at, updated_at,
       lease_owner, lease_token, lease_until
FROM delivery_attempts
WHERE id = $1;

-- name: UpdateDeliveryAttemptOutcome :exec
UPDATE delivery_attempts
SET status = $2,
    provider_reference = $3,
    provider_outcome = $4,
    error_code = $5,
    accepted_at = $6,
    attempt_number = attempt_number + 1,
    updated_at = now()
WHERE id = $1;

-- Clear the short-lived delivery secret only once the attempt is terminal or
-- its encrypted payload has expired.  The status/expiry predicate is part of
-- the same UPDATE, so a retryable outcome cannot clear its payload by racing
-- a cleanup call.
-- name: ClearDeliveryAttemptPayload :one
UPDATE delivery_attempts
SET encrypted_payload = NULL,
    delivery_key_id = NULL,
    updated_at = now()
WHERE id = $1
  AND encrypted_payload IS NOT NULL
  AND (
      status IN ('accepted', 'failed')
      OR (payload_expires_at IS NOT NULL AND payload_expires_at <= $2)
  )
RETURNING id;

-- The singleton claim serializes competing environment bootstraps. A prior
-- explicit operator enrollment marks the deployment claimed too.
-- name: GetAdminMembership :one
SELECT id, user_id, permissions, active, totp_secret_ciphertext, totp_key_id,
       totp_enrolled_at, created_at, updated_at, revoked_at
FROM admin_memberships
WHERE user_id = $1;

-- name: UpsertAdminMembership :exec
INSERT INTO admin_memberships
    (id, user_id, permissions, active, totp_secret_ciphertext, totp_key_id,
     totp_enrolled_at, created_at, updated_at, revoked_at)
VALUES ($1, $2, $3, $4, $5, $6, $7, now(), now(), $8)
ON CONFLICT (user_id) DO UPDATE
SET permissions = EXCLUDED.permissions,
    active = EXCLUDED.active,
    totp_secret_ciphertext = EXCLUDED.totp_secret_ciphertext,
    totp_key_id = EXCLUDED.totp_key_id,
    totp_enrolled_at = EXCLUDED.totp_enrolled_at,
    updated_at = now(),
    revoked_at = EXCLUDED.revoked_at;

-- name: RevokeAdminMembership :exec
UPDATE admin_memberships
SET active = FALSE, revoked_at = COALESCE(revoked_at, now()), updated_at = now()
WHERE user_id = $1;

-- name: RevokeAdminSessionsForUser :exec
UPDATE admin_sessions
SET state = 'revoked', revoked_at = COALESCE(revoked_at, now())
WHERE user_id = $1 AND revoked_at IS NULL;

-- Login challenges are one-use and account-generation bound.
-- name: RevokeAdminLoginChallengesForUser :exec
UPDATE admin_login_challenges
SET revoked_at = COALESCE(revoked_at, now())
WHERE user_id = $1 AND consumed_at IS NULL AND revoked_at IS NULL;

-- The replay scope is membership/user enrollment scoped and therefore shared
-- by all authenticated browser sessions for the operator.
-- Security incidents and append-only audit ---------------------------------
-- name: CreateSecurityIncident :exec
INSERT INTO security_incidents
    (id, account_id, actor_id, reason, previous_state, new_state, auth_generation,
     metadata, created_at)
VALUES ($1, $2, $3, $4, $5, $6, $7, $8, now());

-- name: ListSecurityIncidentsForAccount :many
SELECT id, account_id, actor_id, reason, previous_state, new_state, auth_generation,
       metadata, created_at
FROM security_incidents
WHERE account_id = $1
ORDER BY created_at DESC, id DESC
LIMIT $2;

-- name: CreateAuditEvent :exec
INSERT INTO audit_events
    (id, actor_id, target_account_id, action, reason, outcome, metadata, created_at)
VALUES ($1, $2, $3, $4, $5, $6, $7, now());

-- name: ListAuditEvents :many
SELECT id, actor_id, target_account_id, action, reason, outcome, metadata, created_at
FROM audit_events
WHERE ($1::timestamptz IS NULL OR created_at < $1)
ORDER BY created_at DESC, id DESC
LIMIT $2;

-- Reports -------------------------------------------------------------------

-- Report submissions and account deletion use the same transaction-scoped
-- advisory lock. This keeps the target row and report insert in one ordered
-- critical section even when a hard delete removes the user row.
-- name: LockReportTarget :exec
SELECT pg_advisory_xact_lock(hashtextextended('report-target:' || $1::text, 0));

-- name: CreateReport :one
INSERT INTO reports
    (id, reporter_user_id, target_id, target_kind, target_name, target_deleted,
     body, legacy_text, status, assignee_user_id, revision, request_id, created_at, updated_at)
VALUES ($1, $2, $3, $4, $5, $6, $7, $8, 'open', NULL, 1, $9, now(), now())
ON CONFLICT (request_id) WHERE request_id IS NOT NULL DO UPDATE SET id = reports.id
RETURNING id, reporter_user_id, target_id, target_kind, target_name, target_deleted,
          body, legacy_text, status, assignee_user_id, revision, request_id,
          created_at, updated_at, resolved_at;

-- InsertReport reports whether this transaction won a request-key race. A
-- losing insert returns no row, allowing the caller to replay the committed
-- row without consuming quota or writing another audit event.
-- name: InsertReport :one
INSERT INTO reports
    (id, reporter_user_id, target_id, target_kind, target_name, target_deleted,
     body, legacy_text, status, assignee_user_id, revision, request_id, created_at, updated_at)
VALUES ($1, $2, $3, $4, $5, $6, $7, $8, 'open', NULL, 1, $9, now(), now())
ON CONFLICT (request_id) WHERE request_id IS NOT NULL DO NOTHING
RETURNING id, reporter_user_id, target_id, target_kind, target_name, target_deleted,
          body, legacy_text, status, assignee_user_id, revision, request_id,
          created_at, updated_at, resolved_at;

-- name: GetReport :one
SELECT id, reporter_user_id, target_id, target_kind, target_name, target_deleted,
       body, legacy_text, status, assignee_user_id, revision, request_id,
       created_at, updated_at, resolved_at
FROM reports
WHERE id = $1;

-- name: GetReportByRequestID :one
SELECT id, reporter_user_id, target_id, target_kind, target_name, target_deleted,
       body, legacy_text, status, assignee_user_id, revision, request_id,
       created_at, updated_at, resolved_at
FROM reports
WHERE request_id = $1;

-- name: GetReportTargetSnapshot :one
SELECT id, username, is_deleted
FROM users
WHERE id = $1
FOR UPDATE;

-- name: ListReportsPage :many
SELECT id, reporter_user_id, target_id, target_kind, target_name, target_deleted,
       body, legacy_text, status, assignee_user_id, revision, request_id,
       created_at, updated_at, resolved_at
FROM reports
WHERE ($1::text = '' OR status = $1)
  AND ($2::timestamptz IS NULL OR created_at < $2::timestamptz
       OR (created_at = $2::timestamptz AND id < $3::uuid))
  AND ($4::text = '' OR position(lower($4) in lower(
      coalesce(body, '') || ' ' || coalesce(legacy_text, '') || ' ' ||
      coalesce(target_name, '') || ' ' || coalesce(target_id::text, ''))) > 0)
ORDER BY created_at DESC, id DESC
LIMIT $5;

-- name: UpdateReportIfRevision :one
UPDATE reports
SET status = CASE WHEN $2 = '' THEN status ELSE $2 END,
    assignee_user_id = CASE WHEN sqlc.arg('assignee_set')::boolean THEN $3 ELSE assignee_user_id END,
    revision = revision + 1,
    updated_at = now(),
    resolved_at = CASE WHEN $2 IN ('resolved', 'dismissed') THEN now()
                       WHEN $2 = 'open' THEN NULL
                       ELSE resolved_at END
WHERE id = $1 AND revision = $4
RETURNING id, reporter_user_id, target_id, target_kind, target_name, target_deleted,
          body, legacy_text, status, assignee_user_id, revision, request_id,
          created_at, updated_at, resolved_at;

-- name: CreateReportNote :one
INSERT INTO report_notes (id, report_id, author_user_id, body, created_at)
VALUES ($1, $2, $3, $4, now())
RETURNING id, report_id, author_user_id, body, created_at;

-- name: ListReportNotes :many
SELECT id, report_id, author_user_id, body, created_at
FROM report_notes
WHERE report_id = $1
ORDER BY created_at ASC, id ASC
LIMIT $2;

-- name: ListReportNotesPage :many
SELECT id, report_id, author_user_id, body, created_at
FROM report_notes
WHERE report_id = $1
  AND ($2::timestamptz IS NULL OR created_at < $2::timestamptz
       OR (created_at = $2::timestamptz AND id < $3::uuid))
ORDER BY created_at DESC, id DESC
LIMIT $4;

-- Audience snapshots --------------------------------------------------------

-- Acquire this lock in a statement before reading the current ordinal.  A
-- separate statement is required under PostgreSQL READ COMMITTED: a waiting
-- SELECT FOR UPDATE does not refresh the aggregate's statement snapshot.
-- name: LockAudienceSnapshot :one
SELECT id
FROM audience_snapshots
WHERE id = $1
FOR UPDATE;

-- name: AddAudienceSnapshotMember :exec
INSERT INTO audience_snapshot_members
    (snapshot_id, ordinal, resource_id, eligible, exclusion_code, created_at)
VALUES ($1, $2, $3, $4, $5, now())
ON CONFLICT (snapshot_id, resource_id) DO NOTHING;

-- Append members under the snapshot row lock so separate materializer batches
-- cannot reuse ordinals.  The caller order is retained via WITH ORDINALITY;
-- duplicate IDs in one batch are ignored without changing existing members.
-- Admin jobs and recipient items --------------------------------------------
-- Claim one requested item for the T07 action boundary.  The candidate row
-- lock and lease transition are one statement.  A targeted claim waits for an
-- in-flight row transition, then rechecks eligibility, so a concurrent worker
-- either observes no claimable row or receives a fresh owner/token pair.  The
-- token returned here is the acknowledgement fence for this lease attempt.
-- Finish, heartbeat, and retry acknowledgement all carry the worker and the
-- exact token returned by ClaimJobItem.  A reclaimed row has a different
-- token, so an old worker's rows-affected result is zero even if it races the
-- current owner.
-- Retry acceptance returns the item to the retryable outcome only for the
-- current lease owner.  The token check fences a stale worker from changing
-- the outcome after another worker has reclaimed the item.
-- Durable jobs and outbox leases -------------------------------------------
-- name: CreateDurableJob :exec
INSERT INTO durable_jobs
    (id, kind, idempotency_key, payload, priority, status, available_at,
     attempt_count, max_attempts, created_at, updated_at)
VALUES ($1, $2, $3, $4, $5, 'pending', $6, 0, $7, now(), now())
ON CONFLICT (kind, idempotency_key) DO NOTHING;

-- name: GetDurableJob :one
SELECT id, kind, idempotency_key, payload, priority, status, available_at,
       attempt_count, max_attempts, lease_owner, lease_token, lease_until,
       last_error, created_at, updated_at, started_at, completed_at
FROM durable_jobs
WHERE id = $1;

-- Expired running leases are made claimable in the same statement that claims
-- work.  A fresh lease token makes an old worker's acknowledgement harmless.
-- name: ClaimDurableJobs :many
WITH candidates AS (
    SELECT id
    FROM durable_jobs
    WHERE (status = 'pending' OR (status = 'running' AND lease_until <= clock_timestamp()))
      AND available_at <= now()
      AND attempt_count < max_attempts
    ORDER BY priority DESC, available_at ASC, created_at ASC, id ASC
    FOR UPDATE SKIP LOCKED
    LIMIT $1
), claimed AS (
    UPDATE durable_jobs j
    SET status = 'running', lease_owner = $2, lease_token = uuid_generate_v4(),
        lease_until = clock_timestamp() + make_interval(secs => $3::double precision), attempt_count = attempt_count + 1,
        started_at = COALESCE(started_at, now()), updated_at = now()
    FROM candidates c
    WHERE j.id = c.id
    RETURNING j.id, j.kind, j.idempotency_key, j.payload, j.priority, j.status,
              j.available_at, j.attempt_count, j.max_attempts, j.lease_owner,
              j.lease_token, j.lease_until, j.last_error, j.created_at,
              j.updated_at, j.started_at, j.completed_at
)
SELECT * FROM claimed ORDER BY priority DESC, available_at ASC, created_at ASC, id ASC;

-- Claiming with a kind allowlist keeps queue-family isolation in the same
-- SELECT ... FOR UPDATE SKIP LOCKED statement as the lease transition.  A
-- worker therefore never claims a row it will later release because it does
-- not own that kind.
-- name: ClaimDurableJobsByKinds :many
WITH candidates AS (
    SELECT id
    FROM durable_jobs
    WHERE (status = 'pending' OR (status = 'running' AND lease_until <= clock_timestamp()))
      AND available_at <= now()
      AND attempt_count < max_attempts
      AND (cardinality($2::text[]) = 0 OR kind = ANY($2::text[]))
    ORDER BY priority DESC, available_at ASC, created_at ASC, id ASC
    FOR UPDATE SKIP LOCKED
    LIMIT $1
), claimed AS (
    UPDATE durable_jobs j
    SET status = 'running', lease_owner = $3, lease_token = uuid_generate_v4(),
        lease_until = clock_timestamp() + make_interval(secs => $4::double precision), attempt_count = attempt_count + 1,
        started_at = COALESCE(started_at, now()), updated_at = now()
    FROM candidates c
    WHERE j.id = c.id
    RETURNING j.id, j.kind, j.idempotency_key, j.payload, j.priority, j.status,
              j.available_at, j.attempt_count, j.max_attempts, j.lease_owner,
              j.lease_token, j.lease_until, j.last_error, j.created_at,
              j.updated_at, j.started_at, j.completed_at
)
SELECT * FROM claimed ORDER BY priority DESC, available_at ASC, created_at ASC, id ASC;

-- name: ExtendDurableJobLease :one
WITH locked AS (
    SELECT job.id
    FROM durable_jobs AS job
    WHERE job.id = $1
    FOR UPDATE
)
UPDATE durable_jobs AS job
SET lease_until = clock_timestamp() + make_interval(secs => $4::double precision), updated_at = now()
WHERE job.id = $1
  AND EXISTS (SELECT 1 FROM locked)
  AND job.status = 'running'
  AND job.lease_owner = $2
  AND job.lease_token = $3
  AND job.lease_until > clock_timestamp()
RETURNING job.id, job.lease_until;

-- name: FinishDurableJob :one
WITH locked AS (
    SELECT job.id
    FROM durable_jobs AS job
    WHERE job.id = $1
    FOR UPDATE
)
UPDATE durable_jobs AS job
SET status = $4, last_error = $5, lease_owner = NULL, lease_token = NULL,
    lease_until = NULL, completed_at = now(), updated_at = now()
WHERE job.id = $1
  AND EXISTS (SELECT 1 FROM locked)
  AND job.status = 'running'
  AND job.lease_owner = $2
  AND job.lease_token = $3
  AND job.lease_until > clock_timestamp()
RETURNING job.id;

-- name: ReleaseDurableJobLease :one
WITH locked AS (
    SELECT job.id
    FROM durable_jobs AS job
    WHERE job.id = $1
    FOR UPDATE
)
UPDATE durable_jobs AS job
SET status = 'pending', available_at = $4, lease_owner = NULL,
    lease_token = NULL, lease_until = NULL, updated_at = now()
WHERE job.id = $1
  AND EXISTS (SELECT 1 FROM locked)
  AND job.status = 'running'
  AND job.lease_owner = $2
  AND job.lease_token = $3
  AND job.lease_until > clock_timestamp()
RETURNING job.id;

-- Advisory locking is scoped to the logical scope/window, so current and
-- previous HMAC key rows cannot bypass one another during key rotation.
-- name: LockRateLimitWindow :exec
SELECT pg_advisory_xact_lock(hashtextextended($1 || ':' || $2::text, 0));

-- name: SumRateLimitBuckets :one
SELECT COALESCE(sum(hit_count), 0)::bigint AS hit_count
FROM rate_limit_buckets
WHERE scope = $1
  AND window_start = $2
  AND identifier_hmac = ANY($3::bytea[]);

-- name: UpsertRateLimitBucket :one
INSERT INTO rate_limit_buckets
    (scope, identifier_hmac, key_id, window_start, window_end, hit_count, updated_at)
VALUES ($1, $2, $3, $4, $5, $6, now())
ON CONFLICT (scope, identifier_hmac, window_start) DO UPDATE
SET hit_count = rate_limit_buckets.hit_count + EXCLUDED.hit_count,
    key_id = EXCLUDED.key_id, window_end = EXCLUDED.window_end, updated_at = now()
RETURNING scope, identifier_hmac, key_id, window_start, window_end, hit_count, updated_at;

-- Devices and communication preferences -----------------------------------
-- name: GetCommunicationPreferences :one
SELECT user_id, security_email_enabled, general_email_enabled, push_enabled, updated_at
FROM communication_preferences
WHERE user_id = $1;

-- name: UpsertCommunicationPreferences :one
INSERT INTO communication_preferences
    (user_id, security_email_enabled, general_email_enabled, push_enabled, updated_at)
VALUES ($1, $2, $3, $4, now())
ON CONFLICT (user_id) DO UPDATE
SET security_email_enabled = EXCLUDED.security_email_enabled,
    general_email_enabled = EXCLUDED.general_email_enabled,
    push_enabled = EXCLUDED.push_enabled, updated_at = now()
RETURNING user_id, security_email_enabled, general_email_enabled, push_enabled, updated_at;

-- Retention and account cleanup --------------------------------------------

-- Keep incident and audit rows (their IDs and operational summaries are not
-- account-owned secrets), while removing credentials, delivery payloads,
-- sessions, devices and preferences for a physically deleted account.
-- name: PurgeDeletedAccountData :exec
WITH deleted AS (
    SELECT u.id FROM users u WHERE u.id = $1 AND u.is_deleted = TRUE
), clear_claims AS (
    UPDATE email_login_claims c
    SET owner_user_id = NULL, state = 'available', is_ambiguous = FALSE,
        blocked_reason = NULL, updated_at = now()
    WHERE c.owner_user_id = $1
      AND EXISTS (SELECT 1 FROM deleted)
), clear_delivery AS (
    UPDATE delivery_attempts d
    SET account_id = NULL, device_id = NULL,
        encrypted_payload = NULL, delivery_key_id = NULL, updated_at = now()
    WHERE d.account_id = $1
      AND EXISTS (SELECT 1 FROM deleted)
), delete_tokens AS (
    DELETE FROM account_action_tokens t
    USING deleted d
    WHERE t.account_id = d.id
    RETURNING t.id
)
SELECT 1;
