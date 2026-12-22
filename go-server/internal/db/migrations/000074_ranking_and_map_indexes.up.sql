-- Fix missing gid_1 and gid_2 indexes from migration 000011 (which reused
-- idx_gid_0 for all three columns) and index pins.state_province_id for
-- regional ranking queries.

CREATE INDEX IF NOT EXISTS idx_admin2_boundaries_gid_1
    ON admin2_boundaries (gid_1);

CREATE INDEX IF NOT EXISTS idx_admin2_boundaries_gid_2
    ON admin2_boundaries (gid_2);

CREATE INDEX IF NOT EXISTS idx_pins_state_province_active
    ON pins (state_province_id)
    WHERE is_deleted = FALSE AND state_province_id IS NOT NULL;
