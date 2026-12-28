-- name: UpsertLike :exec
INSERT INTO likes (id, pin_id, photo_id, user_id, like_all, creation_date, update_date)
VALUES ($1, $2, $3, $4, $5, NOW(), NOW())
ON CONFLICT (user_id, photo_id) DO UPDATE
  SET like_all = EXCLUDED.like_all,
      update_date = NOW();

-- name: DeleteLike :exec
DELETE FROM likes WHERE user_id = $1 AND photo_id = $2;

-- name: GetPinLikeSummary :one
SELECT COUNT(*)::bigint AS like_count,
       COALESCE(BOOL_OR(user_id = sqlc.arg('user_id')::uuid), FALSE)::bool AS liked_by_user
FROM likes
WHERE photo_id = sqlc.arg('photo_id')::uuid AND like_all = TRUE;

-- name: GetPinLikesBatch :many
WITH targets AS (
    SELECT photo_id::uuid AS photo_id
    FROM unnest(sqlc.arg('photo_ids')::uuid[]) AS u(photo_id)
),
resolved AS (
    SELECT t.photo_id,
           COALESCE(pp.pin_id, p_direct.id) AS parent_pin_id
    FROM targets t
    LEFT JOIN pin_photos pp ON pp.id = t.photo_id
    LEFT JOIN pins p_direct ON p_direct.id = t.photo_id AND p_direct.is_deleted = FALSE
),
visible_targets AS (
    SELECT r.photo_id,
           (p.id IS NOT NULL AND g.id IS NOT NULL) AS exists_active,
           (p.id IS NOT NULL AND g.id IS NOT NULL AND (
               g.visibility = 0
               OR EXISTS (
                   SELECT 1 FROM members m
                   WHERE m.group_id = g.id
                     AND m.user_id = sqlc.arg('viewer_id')::uuid
                     AND m.is_deleted = FALSE
               )
           )) AS visible
    FROM resolved r
    LEFT JOIN pins p ON p.id = r.parent_pin_id AND p.is_deleted = FALSE
    LEFT JOIN groups g ON g.id = p.group_id AND g.is_deleted = FALSE
),
counts AS (
    SELECT l.photo_id,
           COUNT(*)::bigint AS like_count,
           COALESCE(BOOL_OR(l.user_id = sqlc.arg('viewer_id')::uuid), FALSE)::bool AS liked_by_user
    FROM likes l
    WHERE l.photo_id = ANY(sqlc.arg('photo_ids')::uuid[])
      AND l.like_all = TRUE
    GROUP BY l.photo_id
)
SELECT vt.photo_id,
       vt.exists_active::bool AS exists_active,
       vt.visible::bool AS visible,
       COALESCE(c.like_count, 0)::bigint AS like_count,
       COALESCE(c.liked_by_user, FALSE)::bool AS liked_by_user
FROM visible_targets vt
LEFT JOIN counts c ON c.photo_id = vt.photo_id;

-- name: CountLikesForCreator :one
SELECT (
    (SELECT COUNT(*)
     FROM pin_photos pp
     JOIN pins p ON p.id = pp.pin_id
     JOIN likes l ON l.photo_id = pp.id
     WHERE pp.contributor_id = sqlc.arg('contributor_id')
       AND p.is_deleted = FALSE
       AND l.like_all = TRUE)
    +
    (SELECT COUNT(*)
     FROM pins p
     JOIN likes l ON l.pin_id = p.id
     WHERE p.creator_id = sqlc.arg('contributor_id')
       AND p.is_deleted = FALSE
       AND l.like_all = TRUE
       AND NOT EXISTS (SELECT 1 FROM pin_photos pp WHERE pp.id = l.photo_id))
)::bigint AS n;

-- name: ListUserLikedPins :many
SELECT l.pin_id, l.photo_id, l.like_all
FROM likes l
JOIN pins p ON p.id = l.pin_id
WHERE l.user_id = $1 AND p.is_deleted = FALSE AND l.like_all = TRUE
ORDER BY l.creation_date DESC;
