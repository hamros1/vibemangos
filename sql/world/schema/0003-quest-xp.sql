-- 3.3.5a: which of QuestXP.dbc's amounts for its level a quest gives (0: none), and its quest flags past 16 bits.
ALTER TABLE `quest`
  ADD `reward_xp_difficulty` tinyint(3) unsigned NOT NULL DEFAULT 0,
  MODIFY `quest_flags` int(10) unsigned NOT NULL DEFAULT 0;

INSERT INTO `dmangos_schema_version` (`version`) VALUES (3);
