-- The spells an area gives or allows, by quest progress (QuestPhaseState's bits), race, gender and another aura.
CREATE TABLE `area_spell` (
  `spell` int(10) unsigned NOT NULL,
  `area` int(10) unsigned NOT NULL,
  `quest_start` int(10) unsigned NOT NULL DEFAULT 0,
  `quest_start_states` tinyint(3) unsigned NOT NULL DEFAULT 8,
  `quest_end` int(10) unsigned NOT NULL DEFAULT 0,
  `quest_end_states` tinyint(3) unsigned NOT NULL DEFAULT 23,
  `condition_id` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `aura_spell` int(11) NOT NULL DEFAULT 0,
  `race_mask` int(10) unsigned NOT NULL DEFAULT 0,
  `gender` tinyint(3) unsigned NOT NULL DEFAULT 2,
  `automatic` tinyint(3) unsigned NOT NULL DEFAULT 0,
  PRIMARY KEY (`spell`, `area`, `quest_start`, `quest_start_states`, `aura_spell`, `race_mask`, `gender`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

INSERT INTO `dmangos_schema_version` (`version`) VALUES (6);
