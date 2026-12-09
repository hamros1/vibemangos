-- 3.3.5a: the Dungeon Finder dungeon (`LFGDungeons.dbc` id) whose last encounter this is: its credit finishes the
-- dungeon for a group the Dungeon Finder made, which is then rewarded (TrinityCore's `lastEncounterDungeon`).
ALTER TABLE `instance_encounter`
  ADD COLUMN `last_of_dungeon` smallint(5) unsigned NOT NULL DEFAULT 0;

INSERT INTO `dmangos_schema_version` (`version`) VALUES (27);
