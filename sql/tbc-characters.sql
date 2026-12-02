-- The 2.4.3 build's character columns beside 1.12's schema (sql/classiccharacters.sql), safe to apply again:
-- honor and arena points, 2.4.3's currencies (CMaNGOS-tbc `characters.totalHonorPoints`, `arenaPoints`).
ALTER TABLE characters ADD COLUMN IF NOT EXISTS honor_currency INT UNSIGNED NOT NULL DEFAULT 0;
ALTER TABLE characters ADD COLUMN IF NOT EXISTS arena_currency INT UNSIGNED NOT NULL DEFAULT 0;
-- titles known (a bit each, CharTitles.dbc's bit index) and the one shown (its bit index; 0: none)
ALTER TABLE characters ADD COLUMN IF NOT EXISTS known_titles BIGINT UNSIGNED NOT NULL DEFAULT 0;
ALTER TABLE characters ADD COLUMN IF NOT EXISTS chosen_title INT UNSIGNED NOT NULL DEFAULT 0;
-- the dungeon difficulty chosen (0 normal, 1 heroic), and each dungeon copy's
ALTER TABLE characters ADD COLUMN IF NOT EXISTS dungeon_difficulty TINYINT UNSIGNED NOT NULL DEFAULT 0;
ALTER TABLE instance ADD COLUMN IF NOT EXISTS difficulty TINYINT UNSIGNED NOT NULL DEFAULT 0;
ALTER TABLE `groups` ADD COLUMN IF NOT EXISTS difficulty TINYINT UNSIGNED NOT NULL DEFAULT 0;
