-- Group + member queries.

-- name: CreateGroup :exec
INSERT INTO groups (id, name, description, link, visibility, admin_id, invite_url, creation_date, update_date)
VALUES ($1, $2, $3, $4, $5, $6, $7, NOW(), NOW());

-- name: AwardGroupXP :exec
WITH award AS (
    INSERT INTO group_xp_ledger (group_id, award_key, xp_awarded)
    VALUES ($1, $2, $3)
    ON CONFLICT (group_id, award_key) DO NOTHING
    RETURNING group_id, xp_awarded
)
UPDATE groups g
SET group_xp = g.group_xp + award.xp_awarded
FROM award
WHERE g.id = award.group_id;

-- name: GetGroupByID :one
SELECT id, name, description, link, visibility, admin_id, invite_url,
       creation_date, update_date, pin_style
FROM groups
WHERE id = $1 AND is_deleted = FALSE;

-- name: GetGroupXP :one
SELECT group_xp FROM groups WHERE id = $1 AND is_deleted = FALSE;

-- name: GetGroupAvatarProgressionsByIDs :many
SELECT g.id, g.group_xp, g.visibility,
       EXISTS (
           SELECT 1
           FROM members m
           WHERE m.group_id = g.id
             AND m.user_id = sqlc.arg('viewer_id')
             AND m.is_deleted = FALSE
       ) AS is_member
FROM groups g
WHERE g.is_deleted = FALSE
  AND g.id = ANY(sqlc.arg('ids')::uuid[]);

-- name: LockGroupForDelete :one
SELECT id FROM groups WHERE id = $1 FOR UPDATE;

-- name: GroupExistsByName :one
SELECT EXISTS (SELECT 1 FROM groups WHERE name = $1 AND is_deleted = FALSE);

-- name: GetGroupAdminUsername :one
SELECT u.username
FROM groups g JOIN users u ON u.id = g.admin_id
WHERE g.id = $1 AND g.is_deleted = FALSE;

-- name: UpdateGroup :exec
UPDATE groups
SET name       = COALESCE(sqlc.narg('name'),       name),
    description= COALESCE(sqlc.narg('description'),description),
    link       = COALESCE(sqlc.narg('link'),       link),
    visibility = COALESCE(sqlc.narg('visibility'), visibility),
    admin_id   = COALESCE(sqlc.narg('admin_id'),   admin_id),
    pin_style  = COALESCE(sqlc.narg('pin_style'),  pin_style),
    invite_url = CASE
                   WHEN sqlc.arg('clear_invite_url')::boolean THEN NULL
                   ELSE COALESCE(sqlc.narg('invite_url'), invite_url)
                 END,
    update_date= NOW()
WHERE id = sqlc.arg('id');

-- name: SetGroupInviteUrl :exec
UPDATE groups SET invite_url = $2, update_date = NOW() WHERE id = $1;

-- name: SoftDeleteGroup :exec
UPDATE groups SET is_deleted = TRUE, update_date = NOW() WHERE id = $1;

-- name: HardDeleteGroup :exec
DELETE FROM groups WHERE id = $1;

-- name: SearchGroups :many
SELECT id, name, description, link, visibility, admin_id, invite_url,
       creation_date, update_date, pin_style
FROM groups
WHERE is_deleted = FALSE
  AND (cardinality(sqlc.arg('ids')::uuid[]) = 0 OR id = ANY(sqlc.arg('ids')::uuid[]))
  AND (sqlc.narg('search')::text IS NULL
       OR name ILIKE '%' || sqlc.narg('search')::text || '%'
       OR description ILIKE '%' || sqlc.narg('search')::text || '%')
  AND (sqlc.narg('updated_after')::timestamptz IS NULL OR update_date > sqlc.narg('updated_after')::timestamptz)
ORDER BY name
LIMIT sqlc.arg('lim') OFFSET sqlc.arg('off');

-- name: SearchGroupsInUser :many
SELECT g.id, g.name, g.description, g.link, g.visibility, g.admin_id, g.invite_url,
       g.creation_date, g.update_date, g.pin_style
FROM groups g
JOIN members m ON m.group_id = g.id
WHERE g.is_deleted = FALSE AND m.user_id = sqlc.arg('user_id')
  AND (cardinality(sqlc.arg('ids')::uuid[]) = 0 OR g.id = ANY(sqlc.arg('ids')::uuid[]))
  AND (sqlc.narg('search')::text IS NULL
       OR g.name ILIKE '%' || sqlc.narg('search')::text || '%'
       OR g.description ILIKE '%' || sqlc.narg('search')::text || '%')
  AND (sqlc.narg('updated_after')::timestamptz IS NULL OR g.update_date > sqlc.narg('updated_after')::timestamptz)
ORDER BY g.name
LIMIT sqlc.arg('lim') OFFSET sqlc.arg('off');

-- name: SearchGroupsNotInUser :many
SELECT g.id, g.name, g.description, g.link, g.visibility, g.admin_id, g.invite_url,
       g.creation_date, g.update_date, g.pin_style
FROM groups g
WHERE g.is_deleted = FALSE
  AND NOT EXISTS (SELECT 1 FROM members m WHERE m.group_id = g.id AND m.user_id = sqlc.arg('user_id'))
  AND (cardinality(sqlc.arg('ids')::uuid[]) = 0 OR g.id = ANY(sqlc.arg('ids')::uuid[]))
  AND (sqlc.narg('search')::text IS NULL
       OR g.name ILIKE '%' || sqlc.narg('search')::text || '%'
       OR g.description ILIKE '%' || sqlc.narg('search')::text || '%')
  AND (sqlc.narg('updated_after')::timestamptz IS NULL OR g.update_date > sqlc.narg('updated_after')::timestamptz)
ORDER BY g.name
LIMIT sqlc.arg('lim') OFFSET sqlc.arg('off');

-- Members --

-- name: AddMember :exec
INSERT INTO members (group_id, user_id, creation_date, update_date)
VALUES ($1, $2, NOW(), NOW())
ON CONFLICT DO NOTHING;

-- name: RemoveMember :exec
DELETE FROM members WHERE group_id = $1 AND user_id = $2;

-- name: ListGroupMembers :many
SELECT m.user_id, u.username, (g.admin_id = m.user_id) AS is_admin
FROM members m
JOIN users u ON u.id = m.user_id
JOIN groups g ON g.id = m.group_id
WHERE m.group_id = $1 AND g.is_deleted = FALSE
ORDER BY u.username;

-- name: CountGroupMembers :one
SELECT COUNT(*)::bigint FROM members WHERE group_id = $1;

-- name: CountGroupMembersByGroupIDs :many
SELECT group_id, COUNT(*)::bigint AS member_count
FROM members
WHERE group_id = ANY(sqlc.arg('group_ids')::uuid[])
GROUP BY group_id;

-- name: GetGroupRanking :many
SELECT m.user_id, u.username, u.selected_batch_color,
       COUNT(pg.user_id)::int AS points,
       ua.achievement_id
FROM members m
LEFT JOIN (
    SELECT p.group_id, p.creator_id AS user_id
    FROM pins p WHERE p.group_id = $1 AND p.is_deleted = FALSE
    UNION ALL
    SELECT p.group_id, pp.contributor_id AS user_id
    FROM pin_photos pp JOIN pins p ON p.id = pp.pin_id
    WHERE p.group_id = $1 AND p.is_deleted = FALSE
      AND pp.is_original = FALSE AND pp.contributor_id IS NOT NULL
) AS pg ON pg.group_id = m.group_id AND pg.user_id = m.user_id
JOIN users u ON u.id = m.user_id
LEFT JOIN user_achievement ua ON u.selected_batch = ua.id
    AND ua.claimed = TRUE
    AND user_achievement_is_current(u.id, ua.achievement_id)
WHERE m.group_id = $1
GROUP BY m.user_id, u.username, u.selected_batch_color, ua.achievement_id
ORDER BY points DESC, m.user_id;

-- name: IsMember :one
SELECT EXISTS (SELECT 1 FROM members WHERE group_id = $1 AND user_id = $2);

-- Delete log --

-- name: ListDeletedGroupsAfter :many
SELECT deleted_entity_id FROM delete_log
WHERE deleted_entity_type = 0 AND creation_date > $1
ORDER BY creation_date;

-- name: LogDeletion :exec
INSERT INTO delete_log (deleted_entity_type, deleted_entity_id, creation_date)
VALUES ($1, $2, NOW())
ON CONFLICT DO NOTHING;
