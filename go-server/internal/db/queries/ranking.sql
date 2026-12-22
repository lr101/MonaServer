-- Ranking and map queries (PostGIS).

-- name: GetUserRanking :many
SELECT post.creator_id, u.username, u.description, u.selected_batch_color,
       COUNT(post.creator_id)::int AS points,
       ua.achievement_id
FROM (
    SELECT p.creator_id, p.state_province_id, p.creation_date AS occurred_at
    FROM pins p WHERE p.is_deleted = FALSE
    UNION ALL
    SELECT pp.contributor_id AS creator_id, p.state_province_id,
           pp.observed_at AS occurred_at
    FROM pin_photos pp JOIN pins p ON p.id = pp.pin_id
    WHERE p.is_deleted = FALSE AND pp.is_original = FALSE
      AND pp.contributor_id IS NOT NULL
) AS post
JOIN users u ON post.creator_id = u.id
LEFT JOIN user_achievement ua ON u.selected_batch = ua.id
    AND ua.claimed = TRUE
    AND user_achievement_is_current(u.id, ua.achievement_id)
JOIN admin2_boundaries b ON post.state_province_id = b.id
WHERE (sqlc.narg('gid0')::text IS NULL OR b.gid_0 = sqlc.narg('gid0')::text)
  AND (sqlc.narg('gid1')::text IS NULL OR b.gid_1 = sqlc.narg('gid1')::text)
  AND (sqlc.narg('gid2')::text IS NULL OR b.gid_2 = sqlc.narg('gid2')::text)
  AND (sqlc.narg('since')::timestamptz IS NULL OR post.occurred_at > sqlc.narg('since')::timestamptz)
GROUP BY post.creator_id, u.username, u.description, u.selected_batch_color, ua.achievement_id
ORDER BY points DESC, u.username
LIMIT sqlc.arg('lim') OFFSET sqlc.arg('off');

-- name: GetGlobalGroupRanking :many
SELECT p.group_id, g.name, g.visibility, g.description,
       COUNT(p.group_id)::int AS points
FROM pins p
JOIN groups g ON p.group_id = g.id AND g.is_deleted = FALSE
JOIN admin2_boundaries b ON p.state_province_id = b.id
WHERE p.is_deleted = FALSE
  AND (sqlc.narg('gid0')::text IS NULL OR b.gid_0 = sqlc.narg('gid0')::text)
  AND (sqlc.narg('gid1')::text IS NULL OR b.gid_1 = sqlc.narg('gid1')::text)
  AND (sqlc.narg('gid2')::text IS NULL OR b.gid_2 = sqlc.narg('gid2')::text)
  AND (sqlc.narg('since')::timestamptz IS NULL OR p.creation_date > sqlc.narg('since')::timestamptz)
GROUP BY p.group_id, g.name, g.visibility, g.description
ORDER BY points DESC, g.name
LIMIT sqlc.arg('lim') OFFSET sqlc.arg('off');

-- name: GetGeoJson :many
SELECT ST_AsGeoJSON(geom)
FROM admin2_boundaries
WHERE (sqlc.narg('gid0')::text IS NULL OR gid_0 = sqlc.narg('gid0')::text)
  AND (sqlc.narg('gid1')::text IS NULL OR gid_1 = sqlc.narg('gid1')::text)
  AND (sqlc.narg('gid2')::text IS NULL OR gid_2 = sqlc.narg('gid2')::text);

-- name: GetMapInfo :one
WITH pt AS (
    SELECT ST_SetSRID(ST_Point($1, $2), 4326) AS g
),
exact AS (
    SELECT a.id, a.gid_0, a.gid_1, a.gid_2, a.name_0, a.name_1, a.name_2
    FROM admin2_boundaries a, pt
    WHERE a.geom && pt.g AND ST_Contains(a.geom, pt.g)
    LIMIT 1
)
SELECT id, gid_0, gid_1, gid_2, name_0, name_1, name_2 FROM exact
UNION ALL
SELECT nearest.id, nearest.gid_0, nearest.gid_1, nearest.gid_2,
       nearest.name_0, nearest.name_1, nearest.name_2
FROM (
    SELECT a.id, a.gid_0, a.gid_1, a.gid_2, a.name_0, a.name_1, a.name_2
    FROM admin2_boundaries a, pt
    WHERE NOT EXISTS (SELECT 1 FROM exact)
    ORDER BY a.geom <-> pt.g
    LIMIT 1
) AS nearest
LIMIT 1;

-- name: SearchBoundaries :many
SELECT 0 AS level, gid_0 AS gid, name_0 AS name
FROM admin2_boundaries
WHERE (sqlc.narg('search')::text IS NULL OR name_0 ILIKE '%' || sqlc.narg('search')::text || '%')
GROUP BY gid_0, name_0
UNION ALL
SELECT 1 AS level, gid_1 AS gid, name_1 AS name
FROM admin2_boundaries
WHERE (sqlc.narg('search')::text IS NULL OR name_1 ILIKE '%' || sqlc.narg('search')::text || '%')
GROUP BY gid_1, name_1
UNION ALL
SELECT 2 AS level, gid_2 AS gid, name_2 AS name
FROM admin2_boundaries
WHERE (sqlc.narg('search')::text IS NULL OR name_2 ILIKE '%' || sqlc.narg('search')::text || '%')
ORDER BY level, gid
LIMIT sqlc.arg('lim') OFFSET sqlc.arg('off');
