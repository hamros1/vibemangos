-- 3.3.5a's achievement criteria conditions (TrinityCore's `achievement_criteria_data`): what must hold as a criterion
-- counts (a target creature, a class and race, an aura, an area or map, a value, a script). The client's data has the
-- criteria (Achievement_Criteria.dbc) but not these; a criterion with a condition the server cannot judge stays
-- uncounted.
CREATE TABLE `achievement_criterion_condition` (
  `criterion_id` int(11) NOT NULL,
  `type` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `value_1` int(10) unsigned NOT NULL DEFAULT 0,
  `value_2` int(10) unsigned NOT NULL DEFAULT 0,
  `script_name` char(64) NOT NULL DEFAULT '',
  PRIMARY KEY (`criterion_id`, `type`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

INSERT INTO `dmangos_schema_version` (`version`) VALUES (23);
