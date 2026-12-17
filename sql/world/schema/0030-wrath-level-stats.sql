-- 3.3.5a: a creature class's health and damage of Wrath of the Lich King's creatures by level, and a demon's blow by
-- level, before its attack power's share (TrinityCore's `pet_levelstats`); the perfect gem a craft may make.
ALTER TABLE `creature_class_level_stats`
  ADD COLUMN `base_health_expansion_2` mediumint(8) unsigned NOT NULL DEFAULT 0,
  ADD COLUMN `base_damage_expansion_2` float NOT NULL DEFAULT 0;

ALTER TABLE `pet_level_stats`
  ADD COLUMN `min_damage` smallint(5) unsigned NOT NULL DEFAULT 0,
  ADD COLUMN `max_damage` smallint(5) unsigned NOT NULL DEFAULT 0;

ALTER TABLE `skill_extra_item`
  ADD COLUMN `perfect_item_id` mediumint(8) unsigned NOT NULL DEFAULT 0;

INSERT INTO `dmangos_schema_version` (`version`) VALUES (30);
