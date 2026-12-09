-- 3.3.5a: a random dungeon's daily reward in the Dungeon Finder, by the highest level a row is for: the quest whose
-- rewards the first finished random dungeon of the day gives, and the one each further gives (TrinityCore's
-- `lfg_dungeon_rewards`). `dungeon_id` is `LFGDungeons.dbc`'s id.
CREATE TABLE `dungeon_finder_reward` (
  `dungeon_id` int(10) unsigned NOT NULL,
  `max_level` tinyint(3) unsigned NOT NULL,
  `first_quest_id` int(10) unsigned NOT NULL DEFAULT 0,
  `other_quest_id` int(10) unsigned NOT NULL DEFAULT 0,
  PRIMARY KEY (`dungeon_id`, `max_level`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

INSERT INTO `dmangos_schema_version` (`version`) VALUES (26);
