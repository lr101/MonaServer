-- Bounded production projections used by the browser-admin runtime adapter.
-- The service layer owns authorization; these queries deliberately keep all
-- filtering, counting, and page limits in PostgreSQL.

-- name: ListAdminRuntimeAccounts :many
SELECT u.id,
       u.username,
       u.email,
       u.email_confirmed,
       u.account_activated,
       u.creation_date,
       u.security_state,
       u.auth_generation,
       u.password_disabled,
       u.password_reset_required,
       u.compromised_at,
       EXISTS (
           SELECT 1
           FROM admin_memberships membership
           WHERE membership.user_id = u.id
             AND membership.active = TRUE
             AND membership.revoked_at IS NULL
       ) AS is_admin,
       COALESCE(preferences.general_email_enabled, TRUE) AS general_email_enabled,
       COALESCE(preferences.push_enabled, TRUE) AS push_enabled,
       COALESCE(devices.device_count, 0)::integer AS device_count
FROM users u
LEFT JOIN communication_preferences preferences ON preferences.user_id = u.id
LEFT JOIN LATERAL (
    SELECT count(*)::integer AS device_count
    FROM device_registrations device
    WHERE device.user_id = u.id
      AND device.enabled = TRUE
) devices ON TRUE
WHERE u.is_deleted = FALSE
  AND (sqlc.narg('after_id')::uuid IS NULL OR u.id > sqlc.narg('after_id')::uuid)
  AND (COALESCE(array_length(sqlc.arg('selected_ids')::uuid[], 1), 0) = 0 OR u.id = ANY(sqlc.arg('selected_ids')::uuid[]))
  AND (sqlc.arg('search')::text = '' OR position(lower(sqlc.arg('search')::text) in lower(coalesce(u.username, '') || ' ' || coalesce(u.email, '') || ' ' || u.id::text)) > 0)
  AND (sqlc.arg('username')::text = '' OR position(lower(sqlc.arg('username')::text) in lower(coalesce(u.username, ''))) > 0)
  AND (sqlc.arg('email')::text = '' OR position(lower(sqlc.arg('email')::text) in lower(coalesce(u.email, ''))) > 0)
  AND (sqlc.arg('id_text')::text = '' OR position(lower(sqlc.arg('id_text')::text) in lower(u.id::text)) > 0)
  AND (sqlc.arg('security_state')::text = '' OR u.security_state = sqlc.arg('security_state')::text)
  AND (COALESCE(array_length(sqlc.arg('security_states')::text[], 1), 0) = 0 OR u.security_state = ANY(sqlc.arg('security_states')::text[]))
  AND (sqlc.narg('verified_email')::boolean IS NULL OR u.email_confirmed = sqlc.narg('verified_email')::boolean)
  AND (sqlc.narg('created_after')::timestamptz IS NULL OR u.creation_date >= sqlc.narg('created_after')::timestamptz)
  AND (sqlc.narg('created_before')::timestamptz IS NULL OR u.creation_date < sqlc.narg('created_before')::timestamptz)
  AND (sqlc.arg('include_admins')::boolean OR NOT EXISTS (
      SELECT 1 FROM admin_memberships membership
      WHERE membership.user_id = u.id AND membership.active = TRUE AND membership.revoked_at IS NULL
  ))
ORDER BY u.id ASC
LIMIT sqlc.arg('page_limit')::integer
OFFSET sqlc.arg('page_offset')::integer;

-- name: GetAdminRuntimeAccount :one
SELECT u.id,
       u.username,
       u.email,
       u.email_confirmed,
       u.account_activated,
       u.creation_date,
       u.security_state,
       u.auth_generation,
       u.password_disabled,
       u.password_reset_required,
       u.compromised_at,
       EXISTS (
           SELECT 1 FROM admin_memberships membership
           WHERE membership.user_id = u.id AND membership.active = TRUE AND membership.revoked_at IS NULL
       ) AS is_admin,
       COALESCE(preferences.general_email_enabled, TRUE) AS general_email_enabled,
       COALESCE(preferences.push_enabled, TRUE) AS push_enabled,
       COALESCE(devices.device_count, 0)::integer AS device_count
FROM users u
LEFT JOIN communication_preferences preferences ON preferences.user_id = u.id
LEFT JOIN LATERAL (
    SELECT count(*)::integer AS device_count
    FROM device_registrations device
    WHERE device.user_id = u.id AND device.enabled = TRUE
) devices ON TRUE
WHERE u.id = sqlc.arg('user_id')::uuid
  AND u.is_deleted = FALSE;

-- name: ListAdminRuntimeAuditEvents :many
SELECT id, actor_id, target_account_id, action, reason, outcome, metadata, created_at
FROM audit_events
WHERE (sqlc.narg('after_id')::uuid IS NULL OR (created_at, id) < (
      SELECT cursor_event.created_at, cursor_event.id
      FROM audit_events cursor_event
      WHERE cursor_event.id = sqlc.narg('after_id')::uuid
  ))
  AND (sqlc.narg('target_account_id')::uuid IS NULL OR target_account_id = sqlc.narg('target_account_id')::uuid)
  AND (sqlc.arg('action_filter')::text = '' OR action = sqlc.arg('action_filter')::text)
ORDER BY created_at DESC, id DESC
LIMIT sqlc.arg('page_limit')::integer;
