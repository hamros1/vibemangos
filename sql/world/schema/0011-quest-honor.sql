-- 2.4.3's quest rewards in honor and its suggested group size (TBC-DB's `RewHonorableKills`, `SuggestedPlayers`):
-- the honor is that many honorable kills' worth at the player's level. Classic-DB has neither: 0.
ALTER TABLE `quest`
  ADD COLUMN `reward_honorable_kills` int(10) unsigned NOT NULL DEFAULT 0,
  ADD COLUMN `suggested_players` int(10) unsigned NOT NULL DEFAULT 0;

INSERT INTO `dmangos_schema_version` (`version`) VALUES (11);
