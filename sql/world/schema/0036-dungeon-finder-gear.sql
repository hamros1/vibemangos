-- Dungeon Finder's minimum equipped item level for a map and difficulty (access_requirement in Wrath).
CREATE TABLE `dungeon_finder_gear` (
  `map_id` int(10) unsigned NOT NULL,
  `difficulty` tinyint(3) unsigned NOT NULL,
  `item_level` smallint(5) unsigned NOT NULL DEFAULT 0,
  PRIMARY KEY (`map_id`, `difficulty`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

INSERT INTO `dmangos_schema_version` (`version`) VALUES (36);
