-- 3.3.5a's quests that give talent points (TrinityCore's `RewardTalents`): the Death Knight's in Acherus, who earns
-- none by level until 56.
ALTER TABLE `quest`
  ADD COLUMN `reward_talents` tinyint(3) unsigned NOT NULL DEFAULT 0;

INSERT INTO `dmangos_schema_version` (`version`) VALUES (18);
