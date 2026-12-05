-- 3.3.5a's item columns (TrinityCore's `FlagsExtra`, `ScalingStatDistribution`, `ScalingStatValue`,
-- `ItemLimitCategory`, `HolidayId`): one side's own items (1 the Horde's, 2 the Alliance's), an heirloom's scaling,
-- how many of a kind one may have (ItemLimitCategory.dbc), the holiday an item is usable in. 0 in 1.12 and 2.4.3.
ALTER TABLE `item_def`
  ADD COLUMN `flags_2` int(10) unsigned NOT NULL DEFAULT 0,
  ADD COLUMN `scaling_stat_distribution` int(10) unsigned NOT NULL DEFAULT 0,
  ADD COLUMN `scaling_stat_value` int(10) unsigned NOT NULL DEFAULT 0,
  ADD COLUMN `item_limit_category` int(10) unsigned NOT NULL DEFAULT 0,
  ADD COLUMN `holiday_id` int(10) unsigned NOT NULL DEFAULT 0;

INSERT INTO `dmangos_schema_version` (`version`) VALUES (13);
