-- name: CreatePin :one
INSERT INTO pins (id, latitude, longitude, creation_date, update_date,
                  title, description, creator_id, group_id, state_province_id,
                  image_blurhash)
VALUES ($1, $2, $3, $4, NOW(), $5, $6, $7, $8, $9, $10)
RETURNING update_date;

-- name: CreatePinPhoto :exec
INSERT INTO pin_photos (
    id, pin_id, contributor_id, contributor_username, image_key,
    idempotency_key, request_hash, caption, observed_at, is_original,
    image_blurhash
)
VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11);

-- name: ListPinPhotos :many
SELECT id, pin_id, contributor_id, contributor_username, image_key,
       idempotency_key, request_hash, caption, observed_at, is_original,
       image_blurhash
FROM pin_photos
WHERE pin_id = $1
ORDER BY is_original DESC, observed_at ASC, id ASC;

-- name: GetPinPhotoByIdempotencyKey :one
SELECT id, pin_id, contributor_id, contributor_username, image_key,
       idempotency_key, request_hash, caption, observed_at, is_original,
       image_blurhash
FROM pin_photos
WHERE contributor_id = $1 AND idempotency_key = $2;

-- name: SetPinPhotoImageBlurhash :execrows
UPDATE pin_photos
SET image_blurhash = $2
WHERE id = $1 AND image_blurhash IS NULL;

-- name: ListPinPhotoKeys :many
SELECT image_key FROM pin_photos WHERE pin_id = $1 ORDER BY image_key;

-- name: GetPinIDForPhoto :one
SELECT pp.pin_id FROM pin_photos pp
JOIN pins p ON p.id = pp.pin_id
WHERE pp.id = $1 AND p.is_deleted = FALSE;

-- name: TouchPinForPhoto :execrows
UPDATE pins SET update_date = NOW()
WHERE id = $1 AND is_deleted = FALSE;

-- name: SetPinImageBlurhash :execrows
UPDATE pins
SET image_blurhash = $2, update_date = NOW()
WHERE id = $1 AND is_deleted = FALSE AND image_blurhash IS NULL;

-- name: LockPinForDelete :one
SELECT id FROM pins WHERE id = $1 FOR UPDATE;

-- name: LockActivePin :execrows
SELECT id FROM pins WHERE id = $1 AND is_deleted = FALSE FOR UPDATE;

-- name: GetPinByID :one
SELECT id, latitude, longitude, creation_date, update_date, title, description,
       creator_id, group_id, state_province_id, is_gone, image_blurhash
FROM pins
WHERE id = $1 AND is_deleted = FALSE;

-- name: SetPinGoneWithPreviousState :one
WITH current_pin AS (
    SELECT is_gone
    FROM pins
    WHERE id = $1 AND is_deleted = FALSE
    FOR UPDATE
)
UPDATE pins AS p
SET is_gone = $2, update_date = NOW()
FROM current_pin
WHERE p.id = $1
RETURNING current_pin.is_gone AS was_gone;

-- name: RecordPinGoneReport :exec
INSERT INTO pin_gone_reports (pin_id, user_id)
VALUES ($1, $2)
ON CONFLICT (pin_id, user_id) DO NOTHING;

-- name: PinExistsForUserAt :one
SELECT EXISTS (
  SELECT 1 FROM pins
  WHERE creator_id = $1 AND latitude = $2 AND longitude = $3
    AND creation_date = $4 AND is_deleted = FALSE
);

-- name: SoftDeletePin :exec
UPDATE pins SET is_deleted = TRUE, update_date = NOW() WHERE id = $1;

-- name: HardDeletePin :exec
DELETE FROM pins WHERE id = $1;

-- name: ListGroupPinIDs :many
SELECT id FROM pins WHERE group_id = $1 ORDER BY id;

-- name: ListUpdatedPinsForGroups :many
SELECT id, latitude, longitude, creation_date, update_date, title, description,
       creator_id, group_id, state_province_id, is_gone, image_blurhash
FROM pins
WHERE is_deleted = FALSE
  AND group_id = ANY(sqlc.arg('group_ids')::uuid[])
  AND (sqlc.narg('updated_after')::timestamptz IS NULL
       OR update_date > sqlc.narg('updated_after')::timestamptz)
ORDER BY update_date DESC;

-- name: ListUpdatedPinsForBootstrap :many
WITH candidate_ids AS (
    SELECT p.id
    FROM pins p
    JOIN groups g ON g.id = p.group_id
    WHERE p.is_deleted = FALSE
      AND g.is_deleted = FALSE
      AND p.group_id = ANY(sqlc.arg('group_ids')::uuid[])
      AND (sqlc.narg('updated_after')::timestamptz IS NULL
           OR p.update_date > sqlc.narg('updated_after')::timestamptz)
    UNION
    SELECT p.id
    FROM pins p
    JOIN groups g ON g.id = p.group_id
    WHERE p.is_deleted = FALSE
      AND g.is_deleted = FALSE
      AND g.visibility = 0
      AND p.creator_id = sqlc.arg('caller_id')::uuid
      AND (sqlc.narg('updated_after')::timestamptz IS NULL
           OR p.update_date > sqlc.narg('updated_after')::timestamptz)
    UNION
    SELECT p.id
    FROM pin_photos pp
    JOIN pins p ON p.id = pp.pin_id
    JOIN groups g ON g.id = p.group_id
    WHERE pp.contributor_id = sqlc.arg('caller_id')::uuid
      AND p.is_deleted = FALSE
      AND g.is_deleted = FALSE
      AND g.visibility = 0
      AND (sqlc.narg('updated_after')::timestamptz IS NULL
           OR p.update_date > sqlc.narg('updated_after')::timestamptz)
)
SELECT p.id, p.latitude, p.longitude, p.creation_date, p.update_date, p.title,
       p.description, p.creator_id, p.group_id, p.state_province_id, p.is_gone,
       p.image_blurhash
FROM candidate_ids c
JOIN pins p ON p.id = c.id
ORDER BY p.creation_date DESC, p.id DESC;

-- name: ListUserProfilePinIDs :many
WITH candidate_pins AS (
    SELECT p.id, p.group_id
    FROM pins p
    WHERE p.creator_id = sqlc.arg('caller_id')::uuid AND p.is_deleted = FALSE
    UNION
    SELECT p.id, p.group_id
    FROM pin_photos pp
    JOIN pins p ON p.id = pp.pin_id
    WHERE pp.contributor_id = sqlc.arg('caller_id')::uuid AND p.is_deleted = FALSE
)
SELECT cp.id
FROM candidate_pins cp
JOIN groups g ON g.id = cp.group_id
WHERE g.is_deleted = FALSE
  AND (
      g.visibility = 0
      OR EXISTS (
          SELECT 1
          FROM members m
          WHERE m.group_id = g.id
            AND m.user_id = sqlc.arg('caller_id')::uuid
            AND m.is_deleted = FALSE
      )
  );

-- name: SearchPins :many
SELECT p.id, p.latitude, p.longitude, p.creation_date, p.update_date,
       p.title, p.description, p.creator_id, p.group_id, p.state_province_id,
       p.is_gone, p.image_blurhash
FROM pins p
JOIN groups g ON g.id = p.group_id
WHERE p.is_deleted = FALSE
  AND g.is_deleted = FALSE
  AND (
      g.visibility = 0
      OR EXISTS (
          SELECT 1
          FROM members m
          WHERE m.group_id = g.id
            AND m.user_id = sqlc.arg('caller_id')::uuid
            AND m.is_deleted = FALSE
      )
  )
  AND (
      cardinality(sqlc.arg('ids')::uuid[]) = 0
      OR p.id = ANY(sqlc.arg('ids')::uuid[])
  )
  AND (
      sqlc.narg('group_id')::uuid IS NULL
      OR p.group_id = sqlc.narg('group_id')::uuid
  )
  AND (
      sqlc.narg('creator_id')::uuid IS NULL
      OR p.creator_id = sqlc.narg('creator_id')::uuid
      OR EXISTS (
          SELECT 1 FROM pin_photos pp
          WHERE pp.pin_id = p.id
            AND pp.contributor_id = sqlc.narg('creator_id')::uuid
      )
  )
  AND (
      sqlc.narg('updated_after')::timestamptz IS NULL
      OR p.update_date > sqlc.narg('updated_after')::timestamptz
  )
  AND (
      sqlc.narg('before_creation_date')::timestamptz IS NULL
      OR p.creation_date < sqlc.narg('before_creation_date')::timestamptz
      OR (
          p.creation_date = sqlc.narg('before_creation_date')::timestamptz
          AND p.id < sqlc.narg('before_id')::uuid
      )
  )
ORDER BY p.creation_date DESC, p.id DESC
LIMIT sqlc.arg('lim') OFFSET sqlc.arg('off');

-- name: ListDeletedPinsAfter :many
SELECT deleted_entity_id FROM delete_log
WHERE deleted_entity_type = 1 AND creation_date > $1
ORDER BY creation_date;

-- name: FindUsersWithNewPinsSinceLastActive :many
SELECT u.id, u.firebase_token, COUNT(DISTINCT p.id)::int AS pin_count
FROM users u
JOIN members m ON m.user_id = u.id AND m.is_deleted = FALSE
JOIN pins p ON m.group_id = p.group_id
WHERE p.creator_id != u.id
  AND u.is_deleted = FALSE
  AND u.firebase_token IS NOT NULL
  AND p.is_deleted = FALSE
  AND p.creation_date > (
      SELECT COALESCE(MAX(rt.last_active_date), NOW() - INTERVAL '7 days')
      FROM refresh_token rt
      WHERE rt.user_id = u.id
  )
GROUP BY u.id, u.firebase_token
HAVING COUNT(DISTINCT p.id) > 0;

-- name: FindBoundaryForPoint :one
WITH pt AS NOT MATERIALIZED (
    SELECT ST_SetSRID(ST_Point($1, $2), 4326) AS g
),
exact AS (
    SELECT a.id
    FROM admin2_boundaries a, pt
    WHERE a.geom && pt.g AND ST_Contains(a.geom, pt.g)
    LIMIT 1
)
SELECT id FROM exact
UNION ALL
SELECT nearest.id
FROM (
    SELECT a.id
    FROM admin2_boundaries a, pt
    WHERE NOT EXISTS (SELECT 1 FROM exact)
    ORDER BY a.geom <-> pt.g
    LIMIT 1
) AS nearest
LIMIT 1;

-- name: GalleryPhotos :many
-- External: databases created by the former Spring server lack pins.image, so name the columns.
SELECT pp.id AS photo_id, pp.contributor_id, pp.contributor_username, pp.image_key,
       pp.caption, pp.observed_at, pp.is_original, pp.image_blurhash AS photo_blurhash,
       p.id AS pin_id, p.creation_date, p.latitude, p.longitude, p.update_date,
       p.creator_id, p.group_id, p.description, p.is_gone, p.title,
       p.image_blurhash AS pin_blurhash
FROM pin_photos pp
JOIN pins p ON p.id = pp.pin_id
JOIN groups g ON g.id = p.group_id
WHERE p.is_deleted = FALSE AND g.is_deleted = FALSE
  AND (g.visibility = 0 OR EXISTS (
    SELECT 1 FROM members m WHERE m.group_id = g.id
      AND m.user_id = sqlc.arg('caller_id')::uuid AND m.is_deleted = FALSE))
  AND (sqlc.narg('group_id')::uuid IS NULL OR p.group_id = sqlc.narg('group_id')::uuid)
  AND (sqlc.narg('contributor_id')::uuid IS NULL OR pp.contributor_id = sqlc.narg('contributor_id')::uuid)
  AND (cardinality(sqlc.arg('photo_ids')::uuid[]) = 0 OR pp.id = ANY(sqlc.arg('photo_ids')::uuid[]))
  AND (sqlc.narg('before_date')::timestamptz IS NULL OR
    (pp.observed_at, pp.id) < (sqlc.narg('before_date')::timestamptz, sqlc.narg('before_id')::uuid))
ORDER BY pp.observed_at DESC, pp.id DESC
LIMIT sqlc.arg('lim');

-- name: CountGalleryPins :one
SELECT COUNT(DISTINCT pp.pin_id)::int
FROM pin_photos pp
JOIN pins p ON p.id = pp.pin_id
JOIN groups g ON g.id = p.group_id
WHERE p.is_deleted = FALSE AND g.is_deleted = FALSE
  AND (g.visibility = 0 OR EXISTS (
    SELECT 1 FROM members m WHERE m.group_id = g.id
      AND m.user_id = sqlc.arg('caller_id')::uuid AND m.is_deleted = FALSE))
  AND (sqlc.narg('group_id')::uuid IS NULL OR p.group_id = sqlc.narg('group_id')::uuid)
  AND (sqlc.narg('contributor_id')::uuid IS NULL OR pp.contributor_id = sqlc.narg('contributor_id')::uuid);

-- name: ListPinPhotosForThumbnailBackfill :many
SELECT pp.id, pp.pin_id, pp.image_key, pp.is_original
FROM pin_photos pp
JOIN pins p ON p.id = pp.pin_id
WHERE p.is_deleted = FALSE AND pp.image_key > sqlc.arg('after_key')
ORDER BY pp.image_key
LIMIT sqlc.arg('lim');

-- name: ReplacePinPhotoImageBlurhash :execrows
UPDATE pin_photos
SET image_blurhash = $2
WHERE id = $1;

-- name: ReplacePinImageBlurhash :exec
UPDATE pins
SET image_blurhash = $2, update_date = NOW()
WHERE id = $1 AND is_deleted = FALSE AND image_blurhash IS DISTINCT FROM $2;

-- name: GetVisiblePinsForBatch :many
SELECT p.id, p.image_blurhash
FROM pins p
JOIN groups g ON g.id = p.group_id
WHERE p.is_deleted = FALSE
  AND g.is_deleted = FALSE
  AND p.id = ANY(sqlc.arg('ids')::uuid[])
  AND (
      g.visibility = 0
      OR EXISTS (
          SELECT 1
          FROM members m
          WHERE m.group_id = g.id
            AND m.user_id = sqlc.arg('caller_id')::uuid
            AND m.is_deleted = FALSE
      )
  );
