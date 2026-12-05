-- A combat condition's tests of the caster itself and of its target (UnitCondition: up to eight tests of a unit,
-- all of them, or any one with flag 1). A value may be negative.
ALTER TABLE `combat_condition`
  ADD COLUMN `self_condition_id` int(11) NOT NULL DEFAULT 0,
  ADD COLUMN `target_condition_id` int(11) NOT NULL DEFAULT 0;

CREATE TABLE `unit_condition` (
  `id` int(11) NOT NULL,
  `flags` int(10) unsigned NOT NULL DEFAULT 0,
  `variable_0` int(10) unsigned NOT NULL DEFAULT 0,
  `variable_1` int(10) unsigned NOT NULL DEFAULT 0,
  `variable_2` int(10) unsigned NOT NULL DEFAULT 0,
  `variable_3` int(10) unsigned NOT NULL DEFAULT 0,
  `variable_4` int(10) unsigned NOT NULL DEFAULT 0,
  `variable_5` int(10) unsigned NOT NULL DEFAULT 0,
  `variable_6` int(10) unsigned NOT NULL DEFAULT 0,
  `variable_7` int(10) unsigned NOT NULL DEFAULT 0,
  `op_0` int(10) unsigned NOT NULL DEFAULT 0,
  `op_1` int(10) unsigned NOT NULL DEFAULT 0,
  `op_2` int(10) unsigned NOT NULL DEFAULT 0,
  `op_3` int(10) unsigned NOT NULL DEFAULT 0,
  `op_4` int(10) unsigned NOT NULL DEFAULT 0,
  `op_5` int(10) unsigned NOT NULL DEFAULT 0,
  `op_6` int(10) unsigned NOT NULL DEFAULT 0,
  `op_7` int(10) unsigned NOT NULL DEFAULT 0,
  `value_0` int(11) NOT NULL DEFAULT 0,
  `value_1` int(11) NOT NULL DEFAULT 0,
  `value_2` int(11) NOT NULL DEFAULT 0,
  `value_3` int(11) NOT NULL DEFAULT 0,
  `value_4` int(11) NOT NULL DEFAULT 0,
  `value_5` int(11) NOT NULL DEFAULT 0,
  `value_6` int(11) NOT NULL DEFAULT 0,
  `value_7` int(11) NOT NULL DEFAULT 0,
  PRIMARY KEY (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

INSERT INTO `dmangos_schema_version` (`version`) VALUES (7);
