-- 3.3.5a: a creature's template in a raid's 10- and 25-player heroic copies (difficulties 2 and 3; `heroic_entry`
-- is a heroic dungeon's or a 25-player raid's, difficulty 1): TrinityCore's `difficulty_entry_2` and `_3`.
ALTER TABLE `creature_def`
  ADD COLUMN `heroic_10_entry` mediumint(8) unsigned NOT NULL DEFAULT 0,
  ADD COLUMN `heroic_25_entry` mediumint(8) unsigned NOT NULL DEFAULT 0;

INSERT INTO `dmangos_schema_version` (`version`) VALUES (28);
