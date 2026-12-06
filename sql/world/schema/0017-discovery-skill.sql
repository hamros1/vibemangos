-- 3.3.5a's discoveries need a skill value as well (TrinityCore's `skill_discovery_template.reqSkillValue`: Northrend
-- Alchemy Research's at 400): a craft finds the recipe only at that skill or above (0: any).
ALTER TABLE `skill_discovery`
  ADD COLUMN `required_skill_value` smallint(5) unsigned NOT NULL DEFAULT 0;

INSERT INTO `dmangos_schema_version` (`version`) VALUES (17);
