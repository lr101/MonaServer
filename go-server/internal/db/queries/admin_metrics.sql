-- Aggregate dashboard counts. Windows are relative to the supplied instant so
-- every number in one response describes the same moment.

-- name: GetAdminMetrics :one
WITH bounds AS (
    SELECT sqlc.arg('now')::timestamptz AS now_at,
           sqlc.arg('now')::timestamptz - interval '7 days' AS week_ago,
           sqlc.arg('now')::timestamptz - interval '14 days' AS two_weeks_ago
),
user_counts AS (
    SELECT count(*) AS total,
           count(*) FILTER (WHERE email_confirmed) AS verified,
           count(*) FILTER (WHERE creation_date >= week_ago) AS new,
           count(*) FILTER (WHERE creation_date >= two_weeks_ago AND creation_date < week_ago) AS previous
    FROM users, bounds
    WHERE is_deleted = FALSE AND account_activated = TRUE
),
last_activity AS (
    SELECT session.user_id, max(session.last_active_date) AS last_active
    FROM refresh_token session
    JOIN users u ON u.id = session.user_id AND u.is_deleted = FALSE
    GROUP BY session.user_id
),
active_counts AS (
    SELECT count(*) FILTER (WHERE last_active >= now_at - interval '1 day') AS daily,
           count(*) FILTER (WHERE last_active >= week_ago) AS weekly,
           count(*) FILTER (WHERE last_active >= now_at - interval '30 days') AS monthly
    FROM last_activity, bounds
),
group_counts AS (
    SELECT count(*) AS total,
           count(*) FILTER (WHERE creation_date >= week_ago) AS new,
           count(*) FILTER (WHERE creation_date >= two_weeks_ago AND creation_date < week_ago) AS previous
    FROM groups, bounds
    WHERE is_deleted = FALSE
),
pin_counts AS (
    SELECT count(*) AS total,
           count(*) FILTER (WHERE creation_date >= week_ago) AS new,
           count(*) FILTER (WHERE creation_date >= two_weeks_ago AND creation_date < week_ago) AS previous
    FROM pins, bounds
    WHERE is_deleted = FALSE
),
photo_counts AS (
    SELECT count(*) AS total,
           count(*) FILTER (WHERE photo.created_at >= week_ago) AS new,
           count(*) FILTER (WHERE photo.created_at >= two_weeks_ago AND photo.created_at < week_ago) AS previous
    FROM pin_photos photo
    JOIN pins pin ON pin.id = photo.pin_id AND pin.is_deleted = FALSE
    CROSS JOIN bounds
),
like_counts AS (
    SELECT count(*) AS total,
           count(*) FILTER (WHERE creation_date >= week_ago) AS new,
           count(*) FILTER (WHERE creation_date >= two_weeks_ago AND creation_date < week_ago) AS previous
    FROM likes, bounds
    WHERE like_all = TRUE
),
email_counts AS (
    SELECT count(*) FILTER (WHERE status = 'accepted') AS sent,
           count(*) FILTER (WHERE status NOT IN ('accepted', 'failed')) AS pending,
           count(*) FILTER (WHERE status = 'failed') AS failed
    FROM delivery_attempts, bounds
    WHERE channel = 'email' AND created_at >= week_ago
)
SELECT user_counts.total::bigint AS total_users,
       user_counts.verified::bigint AS verified_users,
       user_counts.new::bigint AS new_users,
       user_counts.previous::bigint AS new_users_previous,
       active_counts.daily::bigint AS daily_active_users,
       active_counts.weekly::bigint AS weekly_active_users,
       active_counts.monthly::bigint AS monthly_active_users,
       group_counts.total::bigint AS total_groups,
       group_counts.new::bigint AS new_groups,
       group_counts.previous::bigint AS new_groups_previous,
       pin_counts.total::bigint AS total_pins,
       pin_counts.new::bigint AS new_pins,
       pin_counts.previous::bigint AS new_pins_previous,
       photo_counts.total::bigint AS total_photos,
       photo_counts.new::bigint AS new_photos,
       photo_counts.previous::bigint AS new_photos_previous,
       like_counts.total::bigint AS total_likes,
       like_counts.new::bigint AS new_likes,
       like_counts.previous::bigint AS new_likes_previous,
       (SELECT count(*) FROM reports WHERE status = 'open')::bigint AS open_reports,
       email_counts.sent::bigint AS emails_sent,
       email_counts.pending::bigint AS emails_pending,
       email_counts.failed::bigint AS emails_failed
FROM user_counts, active_counts, group_counts, pin_counts, photo_counts, like_counts, email_counts;

-- name: ListAdminMetricsDays :many
WITH days AS (
    SELECT generate_series(
        date_trunc('day', sqlc.arg('now')::timestamptz AT TIME ZONE 'UTC') - interval '29 days',
        date_trunc('day', sqlc.arg('now')::timestamptz AT TIME ZONE 'UTC'),
        interval '1 day'
    ) AS day
),
new_users AS (
    SELECT date_trunc('day', creation_date AT TIME ZONE 'UTC') AS day, count(*) AS total
    FROM users
    WHERE is_deleted = FALSE AND account_activated = TRUE
      AND creation_date >= sqlc.arg('now')::timestamptz - interval '31 days'
    GROUP BY 1
),
new_pins AS (
    SELECT date_trunc('day', creation_date AT TIME ZONE 'UTC') AS day, count(*) AS total
    FROM pins
    WHERE is_deleted = FALSE
      AND creation_date >= sqlc.arg('now')::timestamptz - interval '31 days'
    GROUP BY 1
)
SELECT days.day::date AS day,
       COALESCE(new_users.total, 0)::bigint AS new_users,
       COALESCE(new_pins.total, 0)::bigint AS new_pins
FROM days
LEFT JOIN new_users ON new_users.day = days.day
LEFT JOIN new_pins ON new_pins.day = days.day
ORDER BY days.day;
