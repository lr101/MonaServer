-- name: GetUserRanking :many
WITH filtered_boundaries AS (
    SELECT id
    FROM admin2_boundaries
    WHERE (sqlc.narg('gid0')::text IS NULL OR gid_0 = sqlc.narg('gid0')::text)
      AND (sqlc.narg('gid1')::text IS NULL OR gid_1 = sqlc.narg('gid1')::text)
      AND (sqlc.narg('gid2')::text IS NULL OR gid_2 = sqlc.narg('gid2')::text)
),
scored AS (
    SELECT post.creator_id, COUNT(*)::int AS points
    FROM (
        SELECT p.creator_id, p.state_province_id
        FROM pins p
        WHERE p.is_deleted = FALSE
          AND p.state_province_id IS NOT NULL
          AND (sqlc.narg('since')::timestamptz IS NULL OR p.creation_date > sqlc.narg('since')::timestamptz)
        UNION ALL
        SELECT pp.contributor_id AS creator_id, p.state_province_id
        FROM pin_photos pp
        JOIN pins p ON p.id = pp.pin_id
        WHERE p.is_deleted = FALSE
          AND p.state_province_id IS NOT NULL
          AND pp.is_original = FALSE
          AND pp.contributor_id IS NOT NULL
          AND (sqlc.narg('since')::timestamptz IS NULL OR pp.observed_at > sqlc.narg('since')::timestamptz)
    ) AS post
    WHERE (
        (sqlc.narg('gid0')::text IS NULL AND sqlc.narg('gid1')::text IS NULL AND sqlc.narg('gid2')::text IS NULL)
        OR post.state_province_id IN (SELECT id FROM filtered_boundaries)
    )
    GROUP BY post.creator_id
),
paged AS (
    SELECT s.creator_id, u.username, u.description, u.selected_batch, u.selected_batch_color, s.points
    FROM scored s
    JOIN users u ON s.creator_id = u.id
    ORDER BY s.points DESC, u.username
    LIMIT sqlc.arg('lim') OFFSET sqlc.arg('off')
)
SELECT p.creator_id, p.username, p.description, p.selected_batch_color, p.points, ua.achievement_id
FROM paged p
LEFT JOIN user_achievement ua ON p.selected_batch = ua.id
    AND ua.claimed = TRUE
    AND user_achievement_is_current(p.creator_id, ua.achievement_id)
ORDER BY p.points DESC, p.username;

-- name: GetGlobalGroupRanking :many
WITH filtered_boundaries AS (
    SELECT id
    FROM admin2_boundaries
    WHERE (sqlc.narg('gid0')::text IS NULL OR gid_0 = sqlc.narg('gid0')::text)
      AND (sqlc.narg('gid1')::text IS NULL OR gid_1 = sqlc.narg('gid1')::text)
      AND (sqlc.narg('gid2')::text IS NULL OR gid_2 = sqlc.narg('gid2')::text)
),
scored AS (
    SELECT p.group_id, COUNT(*)::int AS points
    FROM pins p
    WHERE p.is_deleted = FALSE
      AND p.state_province_id IS NOT NULL
      AND (sqlc.narg('since')::timestamptz IS NULL OR p.creation_date > sqlc.narg('since')::timestamptz)
      AND (
          (sqlc.narg('gid0')::text IS NULL AND sqlc.narg('gid1')::text IS NULL AND sqlc.narg('gid2')::text IS NULL)
          OR p.state_province_id IN (SELECT id FROM filtered_boundaries)
      )
    GROUP BY p.group_id
)
SELECT s.group_id, g.name, g.visibility, g.description, s.points
FROM scored s
JOIN groups g ON s.group_id = g.id AND g.is_deleted = FALSE
ORDER BY s.points DESC, g.name
LIMIT sqlc.arg('lim') OFFSET sqlc.arg('off');

-- name: GetGeoJson :many
SELECT ST_AsGeoJSON(geom)
FROM admin2_boundaries
WHERE (sqlc.narg('gid0')::text IS NULL OR gid_0 = sqlc.narg('gid0')::text)
  AND (sqlc.narg('gid1')::text IS NULL OR gid_1 = sqlc.narg('gid1')::text)
  AND (sqlc.narg('gid2')::text IS NULL OR gid_2 = sqlc.narg('gid2')::text);

-- name: GetMapInfo :one
WITH pt AS NOT MATERIALIZED (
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
