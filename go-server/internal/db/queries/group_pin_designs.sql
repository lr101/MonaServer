-- name: GetGroupPinDesignCatalog :one
SELECT revision, designs
FROM group_pin_designs
WHERE group_id = $1;

-- name: ListGroupPinDesignCatalogsByGroupIDs :many
SELECT group_id, revision, designs
FROM group_pin_designs
WHERE group_id = ANY(sqlc.arg('group_ids')::uuid[]);

-- name: ListGroupAchievementClaimsByGroupIDs :many
SELECT group_id, achievement_id
FROM group_achievement_claims
WHERE group_id = ANY(sqlc.arg('group_ids')::uuid[])
ORDER BY group_id, achievement_id;

-- name: UpdateGroupPinDesignCatalog :one
INSERT INTO group_pin_designs AS stored (
    group_id, revision, designs
)
SELECT sqlc.arg(group_id), 2, sqlc.arg(designs)
WHERE sqlc.arg(expected_revision)::bigint = 1
   OR EXISTS (
       SELECT 1
       FROM group_pin_designs
       WHERE group_id = sqlc.arg(group_id)
   )
ON CONFLICT (group_id) DO UPDATE
SET revision = stored.revision + 1,
    designs = EXCLUDED.designs,
    updated_at = now()
WHERE stored.revision = sqlc.arg(expected_revision)
RETURNING revision, designs;
