-- The kinds of creature whose kill a creature's kill counts as too, for quests (the databases' `KillCredit1`,
-- `KillCredit2`): a quest's objective names one kind, the creatures that count for it are several ("The Bloodmaul
-- Ogres", Northrend's credit bunnies).
ALTER TABLE `creature_def`
  ADD COLUMN `kill_credit_1` mediumint(8) unsigned NOT NULL DEFAULT 0,
  ADD COLUMN `kill_credit_2` mediumint(8) unsigned NOT NULL DEFAULT 0;

INSERT INTO `dmangos_schema_version` (`version`) VALUES (14);
