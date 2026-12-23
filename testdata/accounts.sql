CREATE EXTENSION IF NOT EXISTS pgcrypto;

INSERT INTO users (id, username, password, email, email_confirmed, account_activated, is_deleted)
SELECT gen_random_uuid(), name, crypt(:'password', gen_salt('bf', 10)), name || '@example.invalid', TRUE, TRUE, FALSE
FROM unnest(ARRAY['stickitviewer', 'stickitowner', 'stickitmember']) AS name
ON CONFLICT (username) DO UPDATE SET password = excluded.password;
