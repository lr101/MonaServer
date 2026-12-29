-- name: GetUserByID :one
SELECT id, username, email, password, xp, description, profile_picture_exists,
       email_confirmed, failed_login_attempts, firebase_token,
       code, code_expiration, reset_password_url, reset_password_expiration,
       deletion_url, email_confirmation_url, last_username_update, selected_batch,
       selected_batch_color, auth_generation, security_state, password_disabled, password_reset_required,
       compromised_at, account_activated
FROM users
WHERE id = $1 AND is_deleted = FALSE;

-- name: GetUserXPByIDs :many
SELECT id, xp
FROM users
WHERE is_deleted = FALSE
  AND id = ANY(sqlc.arg('ids')::uuid[]);

-- name: GetUsersProfilePictureByIDs :many
SELECT id, profile_picture_exists
FROM users
WHERE is_deleted = FALSE
  AND id = ANY(sqlc.arg('ids')::uuid[]);

-- name: GetPrincipalAuthContext :one
SELECT u.is_deleted,
       u.account_activated,
       u.auth_generation,
       u.security_state,
       u.password_disabled,
       u.password_reset_required,
       EXISTS (
           SELECT 1
           FROM admin_memberships am
           WHERE am.user_id = u.id
             AND am.active = TRUE
             AND am.revoked_at IS NULL
       )::bool AS is_admin
FROM users u
WHERE u.id = $1;

-- name: GetUsersBatchInfoByIDs :many
SELECT u.id,
       u.username,
       u.description,
       u.xp,
       u.profile_picture_exists,
       u.firebase_token,
       u.selected_batch_color,
       ua.achievement_id AS selected_batch_achievement_id
FROM users u
LEFT JOIN user_achievement ua ON u.selected_batch = ua.id
    AND ua.claimed = TRUE
    AND user_achievement_is_current(u.id, ua.achievement_id)
WHERE u.is_deleted = FALSE
  AND u.id = ANY(sqlc.arg('ids')::uuid[]);

-- name: GetUserByUsername :one
SELECT id, username, email, password, xp, description, profile_picture_exists,
       email_confirmed, failed_login_attempts, firebase_token,
       code, code_expiration, reset_password_url, reset_password_expiration,
       deletion_url, email_confirmation_url, last_username_update, selected_batch,
       selected_batch_color, auth_generation, security_state, password_disabled, password_reset_required,
       compromised_at, account_activated
FROM users
WHERE username = $1 AND is_deleted = FALSE;

-- name: GetUsernameByID :one
SELECT username FROM users WHERE id = $1 AND is_deleted = FALSE;

-- name: CreateUser :one
INSERT INTO users (
    id, username, password, email, email_confirmation_url,
    email_confirmed, account_activated, email_confirmation_expires_at, email_confirmation_sent_at,
    creation_date, update_date
)
VALUES ($1, $2, $3, $4, $5, FALSE, $4::varchar IS NULL,
        CASE WHEN $5::varchar IS NULL THEN NULL ELSE NOW() + INTERVAL '24 hours' END,
        CASE WHEN $5::varchar IS NULL THEN NULL ELSE NOW() END,
        NOW(), NOW())
RETURNING id;

-- name: IncrementFailedLogin :exec
UPDATE users SET failed_login_attempts = failed_login_attempts + 1 WHERE id = $1;

-- name: ResetFailedLogin :exec
UPDATE users SET failed_login_attempts = 0 WHERE id = $1;

-- name: SoftDeleteUser :exec
UPDATE users SET is_deleted = TRUE WHERE id = $1;

-- name: ListAdminGroupIDs :many
SELECT id FROM groups WHERE admin_id = $1 ORDER BY id;

-- name: ListPinIDsRemovedWithUser :many
SELECT p.id
FROM pins p
JOIN groups g ON g.id = p.group_id
WHERE p.creator_id = $1 OR g.admin_id = $1
ORDER BY p.id;

-- name: HardDeleteUser :exec
WITH cleared AS (
  UPDATE users SET selected_batch = NULL WHERE users.id = $1
)
DELETE FROM users WHERE users.id = $1;

-- name: UpdateUserDescription :exec
UPDATE users SET description = $2, update_date = NOW() WHERE id = $1;

-- name: UpdateUserFirebaseToken :exec
UPDATE users SET firebase_token = $2, update_date = NOW() WHERE id = $1;

-- name: UpdateUserUsername :exec
UPDATE users
SET username = $2, last_username_update = NOW(), update_date = NOW()
WHERE id = $1;

-- name: UpdateUserPassword :exec
UPDATE users
SET password = $2,
    reset_password_url = NULL,
    reset_password_expiration = NULL,
    failed_login_attempts = 0,
    update_date = NOW()
WHERE id = $1;

-- name: UpdateUserEmail :exec
UPDATE users
SET email = $2,
    code = NULL,
    code_expiration = NULL,
    email_confirmation_url = $3,
    email_confirmed = FALSE,
    email_confirmation_expires_at = CASE WHEN $3::varchar IS NULL THEN NULL ELSE NOW() + INTERVAL '24 hours' END,
    email_confirmation_sent_at = CASE WHEN $3::varchar IS NULL THEN NULL ELSE NOW() END,
    update_date = NOW()
WHERE id = $1;

-- name: SetUserProfilePictureExists :exec
UPDATE users SET profile_picture_exists = $2, update_date = NOW() WHERE id = $1;

-- name: SetUserSelectedBatch :exec
UPDATE users SET selected_batch = $2, update_date = NOW() WHERE id = $1;

-- name: SetUserSelectedBatchColor :exec
UPDATE users SET selected_batch_color = $2, update_date = NOW() WHERE id = $1;

-- name: GetUserByIDAndCode :one
SELECT id FROM users
WHERE id = $1 AND code = $2 AND is_deleted = FALSE;

-- name: GetUserByResetPasswordUrl :one
SELECT id, username, email, reset_password_expiration
FROM users
WHERE reset_password_url = $1 AND is_deleted = FALSE;

-- name: GetUserByDeletionUrl :one
SELECT id, username, email, code_expiration
FROM users
WHERE deletion_url = $1 AND is_deleted = FALSE;

-- name: GetUserByEmailConfirmationUrl :one
SELECT id, username, email
FROM users
WHERE email_confirmation_url = $1
  AND email_confirmation_expires_at > NOW()
  AND is_deleted = FALSE;

-- name: CanResendSignupConfirmation :one
SELECT email_confirmation_sent_at IS NULL
    OR email_confirmation_sent_at <= NOW() - INTERVAL '5 minutes'
FROM users
WHERE id = $1 AND is_deleted = FALSE;

-- name: ConfirmUserEmail :exec
UPDATE users
SET email_confirmed = TRUE,
    account_activated = TRUE,
    email_confirmation_url = NULL,
    email_confirmation_expires_at = NULL,
    email_confirmation_sent_at = NULL,
    update_date = NOW()
WHERE id = $1;

-- name: SetUserRecoveryCode :exec
UPDATE users
SET code = $2, code_expiration = $3, update_date = NOW()
WHERE id = $1;

-- name: SetUserDeletionUrl :exec
UPDATE users
SET deletion_url = $2, code_expiration = $3, update_date = NOW()
WHERE id = $1;

-- name: SetUserResetPasswordUrl :exec
UPDATE users
SET reset_password_url = $2, reset_password_expiration = $3, update_date = NOW()
WHERE id = $1;

-- name: AddUserXp :exec
UPDATE users SET xp = xp + $2, update_date = NOW() WHERE id = $1;

-- name: CreateRefreshToken :exec
INSERT INTO refresh_token (id, token, user_id, creation_date, update_date, last_active_date)
VALUES ($1, $2, $3, NOW(), NOW(), NOW());

-- name: FindRefreshToken :one
SELECT user_id, last_active_date FROM refresh_token WHERE token = $1;

-- name: TouchRefreshToken :exec
UPDATE refresh_token SET last_active_date = NOW() WHERE token = $1;

-- name: DeleteRefreshToken :exec
DELETE FROM refresh_token WHERE token = $1;

-- name: InvalidateUserTokens :exec
DELETE FROM refresh_token WHERE user_id = $1;
