-- name: ListUserAchievements :many
SELECT id, achievement_id, claimed
FROM user_achievement
WHERE user_id = $1
ORDER BY achievement_id;

-- name: ListCurrentClaimedUserAchievementIDs :many
SELECT achievement_id
FROM user_achievement
WHERE user_id = $1
  AND claimed = TRUE
  AND user_achievement_is_current(user_id, achievement_id)
ORDER BY achievement_id;

-- name: ListUserAchievementRewardAwards :many
SELECT achievement_id, definition_version
FROM user_achievement_reward_ledger
WHERE user_id = $1;

-- name: GetUserAchievement :one
SELECT id, user_id, achievement_id, claimed
FROM user_achievement
WHERE user_id = $1 AND achievement_id = $2;

-- name: GetSelectedUserAchievementID :one
SELECT ua.achievement_id
FROM users u
JOIN user_achievement ua ON ua.id = u.selected_batch
WHERE u.id = $1 AND u.is_deleted = FALSE;

-- name: ClaimUserAchievement :exec
UPDATE user_achievement
SET claimed = TRUE, update_date = NOW()
WHERE user_id = $1 AND achievement_id = $2;

-- name: ReconcileUserAchievementClaim :exec
WITH revoked AS (
    UPDATE user_achievement
    SET claimed = FALSE, update_date = NOW()
    WHERE user_id = $1 AND achievement_id = $2 AND claimed = TRUE
    RETURNING id
)
UPDATE users u
SET selected_batch = NULL, update_date = NOW()
WHERE u.id = $1 AND u.selected_batch IN (SELECT id FROM revoked);

-- name: ClaimUserAchievementAndAwardXP :one
WITH claim AS (
    INSERT INTO user_achievement (
        id, user_id, achievement_id, claimed, creation_date, update_date
    )
    VALUES ($1, $2, $3, TRUE, NOW(), NOW())
    ON CONFLICT (user_id, achievement_id) DO UPDATE
        SET claimed = TRUE, update_date = NOW()
    WHERE user_achievement.claimed = FALSE
    RETURNING user_id, achievement_id
), reward AS (
    INSERT INTO user_achievement_reward_ledger (
        user_id, achievement_id, xp_awarded, definition_version, awarded_at
    )
    SELECT user_id, achievement_id, $4, $5, NOW()
    FROM claim
    WHERE $4 > 0
    ON CONFLICT (user_id, achievement_id) DO NOTHING
    RETURNING user_id, xp_awarded
), award AS (
    UPDATE users u
    SET xp = xp + reward.xp_awarded, update_date = NOW()
    FROM reward
    WHERE u.id = reward.user_id
    RETURNING u.id
)
SELECT claim.user_id
FROM claim;

-- name: GetUserAchievementMetrics :one
SELECT
  CASE WHEN sqlc.arg('track')::text IN ('', 'places') THEN (
    SELECT COUNT(DISTINCT b.gid_0)
    FROM (
      SELECT p.state_province_id FROM pins p
      WHERE p.creator_id = sqlc.arg('user_id')::uuid AND p.is_deleted = FALSE AND p.state_province_id IS NOT NULL
      UNION
      SELECT p.state_province_id FROM pin_photos pp
      JOIN pins p ON p.id = pp.pin_id
      WHERE pp.contributor_id = sqlc.arg('user_id')::uuid AND pp.is_original = FALSE
        AND p.is_deleted = FALSE AND p.state_province_id IS NOT NULL
    ) sp
    JOIN admin2_boundaries b ON b.id = sp.state_province_id
    WHERE b.gid_0 IS NOT NULL AND b.gid_0 <> ''
  ) ELSE 0 END::int AS places,
  CASE WHEN sqlc.arg('track')::text IN ('', 'groups') THEN (
    SELECT COUNT(DISTINCT m.group_id) FROM members m
    JOIN groups g ON g.id = m.group_id
    WHERE m.user_id = sqlc.arg('user_id')::uuid AND m.is_deleted = FALSE AND g.is_deleted = FALSE
  ) ELSE 0 END::int AS joined_groups,
  CASE WHEN sqlc.arg('track')::text IN ('', 'sticks') THEN (
    SELECT COUNT(*) FROM (
      SELECT p.id FROM pins p
      WHERE p.creator_id = sqlc.arg('user_id')::uuid AND p.is_deleted = FALSE
      UNION
      SELECT pp.pin_id FROM pin_photos pp
      JOIN pins p ON p.id = pp.pin_id
      WHERE pp.contributor_id = sqlc.arg('user_id')::uuid AND pp.is_original = FALSE AND p.is_deleted = FALSE
    ) contributed_pins
  ) ELSE 0 END::int AS sticks,
  CASE WHEN sqlc.arg('track')::text IN ('', 'likes_given') THEN (
    SELECT COUNT(*) FROM likes l
    JOIN pins p ON p.id = l.pin_id
    LEFT JOIN pin_photos pp ON pp.id = l.photo_id
    WHERE l.user_id = sqlc.arg('user_id')::uuid
      AND CASE WHEN pp.id IS NULL THEN p.creator_id ELSE pp.contributor_id END IS DISTINCT FROM l.user_id
      AND p.is_deleted = FALSE AND l.like_all = TRUE
  ) ELSE 0 END::int AS likes_given,
  CASE WHEN sqlc.arg('track')::text IN ('', 'likes_received') THEN (
    (SELECT COUNT(*)
     FROM pin_photos pp
     JOIN pins p ON p.id = pp.pin_id
     JOIN likes l ON l.photo_id = pp.id
     WHERE pp.contributor_id = sqlc.arg('user_id')::uuid
       AND l.user_id <> sqlc.arg('user_id')::uuid
       AND p.is_deleted = FALSE AND l.like_all = TRUE)
    +
    (SELECT COUNT(*)
     FROM pins p
     JOIN likes l ON l.pin_id = p.id
     WHERE p.creator_id = sqlc.arg('user_id')::uuid
       AND l.user_id <> sqlc.arg('user_id')::uuid
       AND p.is_deleted = FALSE AND l.like_all = TRUE
       AND NOT EXISTS (SELECT 1 FROM pin_photos pp WHERE pp.id = l.photo_id))
  ) ELSE 0 END::int AS likes_received,
  CASE WHEN sqlc.arg('track')::text IN ('', 'contributing_groups') THEN (
    SELECT COUNT(DISTINCT cg.group_id)
    FROM (
      SELECT p.group_id FROM pins p
      WHERE p.creator_id = sqlc.arg('user_id')::uuid AND p.is_deleted = FALSE AND p.is_gone = FALSE
      UNION
      SELECT p.group_id FROM pin_photos pp
      JOIN pins p ON p.id = pp.pin_id
      WHERE pp.contributor_id = sqlc.arg('user_id')::uuid AND pp.is_original = FALSE
        AND p.is_deleted = FALSE AND p.is_gone = FALSE
    ) cg
    JOIN groups g ON g.id = cg.group_id
    WHERE g.is_deleted = FALSE
  ) ELSE 0 END::int AS contributing_groups,
  CASE WHEN sqlc.arg('track')::text IN ('', 'photos') THEN (
    SELECT COUNT(DISTINCT pp.pin_id) FROM pin_photos pp
    JOIN pins p ON p.id = pp.pin_id
    WHERE p.creator_id = sqlc.arg('user_id')::uuid AND p.is_deleted = FALSE AND p.is_gone = FALSE
  ) ELSE 0 END::int AS photos,
  CASE WHEN sqlc.arg('track')::text IN ('', 'updates') THEN (
    SELECT COUNT(*) FROM pin_photos pp
    JOIN pins p ON p.id = pp.pin_id
    WHERE pp.contributor_id = sqlc.arg('user_id')::uuid AND pp.is_original = FALSE AND p.is_deleted = FALSE
  ) ELSE 0 END::int AS updates,
  CASE WHEN sqlc.arg('track')::text IN ('', 'gone_pins') THEN (
    SELECT COUNT(DISTINCT report.pin_id) FROM pin_gone_reports report
    JOIN pins p ON p.id = report.pin_id
    WHERE report.user_id = sqlc.arg('user_id')::uuid AND p.is_deleted = FALSE
  ) ELSE 0 END::int AS gone_pins;

-- name: HasUserAchievementActivitySince :one
SELECT (
  EXISTS (SELECT 1 FROM pins WHERE creator_id = sqlc.arg('user_id')::uuid AND update_date > sqlc.arg('since')::timestamptz)
  OR EXISTS (SELECT 1 FROM pin_photos WHERE contributor_id = sqlc.arg('user_id')::uuid AND observed_at > sqlc.arg('since')::timestamptz)
  OR EXISTS (SELECT 1 FROM members WHERE user_id = sqlc.arg('user_id')::uuid AND update_date > sqlc.arg('since')::timestamptz)
  OR EXISTS (SELECT 1 FROM user_achievement WHERE user_id = sqlc.arg('user_id')::uuid AND update_date > sqlc.arg('since')::timestamptz)
  OR EXISTS (SELECT 1 FROM likes WHERE user_id = sqlc.arg('user_id')::uuid AND update_date > sqlc.arg('since')::timestamptz)
  OR EXISTS (
    SELECT 1 FROM likes l
    JOIN pins p ON p.id = l.pin_id
    WHERE p.creator_id = sqlc.arg('user_id')::uuid AND l.update_date > sqlc.arg('since')::timestamptz)
  OR EXISTS (SELECT 1 FROM pin_gone_reports WHERE user_id = sqlc.arg('user_id')::uuid AND reported_at > sqlc.arg('since')::timestamptz)
  OR EXISTS (SELECT 1 FROM delete_log WHERE creation_date > sqlc.arg('since')::timestamptz)
)::bool AS changed;
