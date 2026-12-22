-- Indexes targeting initial data loading, sync, profile, groups, and achievements.

-- Fast group pin sync and per-group queries (eliminates full table scans on pins).
CREATE INDEX IF NOT EXISTS idx_pins_group_active_update
    ON pins (group_id, update_date DESC)
    WHERE is_deleted = FALSE;

CREATE INDEX IF NOT EXISTS idx_pins_group_active_creation
    ON pins (group_id, creation_date DESC, id DESC)
    WHERE is_deleted = FALSE;

-- Fast user profile pin queries and achievement counts.
CREATE INDEX IF NOT EXISTS idx_pins_creator_active_creation
    ON pins (creator_id, creation_date DESC, id DESC)
    WHERE is_deleted = FALSE;

-- Fast group membership lookups by user and member counts by group.
CREATE INDEX IF NOT EXISTS idx_members_user_active
    ON members (user_id, group_id)
    WHERE is_deleted = FALSE;

CREATE INDEX IF NOT EXISTS idx_members_group_id
    ON members (group_id);

-- Fast entity-type scoped delete log queries for incremental sync.
CREATE INDEX IF NOT EXISTS idx_delete_log_type_creation
    ON delete_log (deleted_entity_type, creation_date);

-- Fast best-season lookups for users and groups.
CREATE INDEX IF NOT EXISTS idx_groups_seasons_best
    ON groups_seasons (group_id, rank ASC, number_of_pins DESC);

CREATE INDEX IF NOT EXISTS idx_users_seasons_best
    ON users_seasons (user_id, rank ASC, number_of_pins DESC);

-- Fast likes counts for user profiles and achievement tracks.
CREATE INDEX IF NOT EXISTS idx_likes_user_active
    ON likes (user_id)
    WHERE like_all = TRUE;

CREATE INDEX IF NOT EXISTS idx_likes_pin_active
    ON likes (pin_id)
    WHERE like_all = TRUE;
