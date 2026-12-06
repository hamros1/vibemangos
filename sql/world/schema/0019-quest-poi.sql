-- 3.3.5a's quest map points of interest (TrinityCore's `quest_poi` and `quest_poi_points`): the areas the world map
-- and the quest tracker mark for a quest, an objective (`objective_index`; -1 where it is handed in) each. The client
-- asks for them (`CMSG_QUEST_POI_QUERY`) and reads each area as id, objective, map, world map area, floor, priority,
-- flags and its points (baaronz/decomp `CGQuestLog::HandlePOIQueryResponse`).
CREATE TABLE `quest_poi` (
  `quest_id` int(10) unsigned NOT NULL,
  `id` int(10) unsigned NOT NULL,
  `objective_index` int(11) NOT NULL DEFAULT 0,
  `map_id` int(10) unsigned NOT NULL DEFAULT 0,
  `world_map_area_id` int(10) unsigned NOT NULL DEFAULT 0,
  `floor` int(10) unsigned NOT NULL DEFAULT 0,
  `priority` int(10) unsigned NOT NULL DEFAULT 0,
  `flags` int(10) unsigned NOT NULL DEFAULT 0,
  PRIMARY KEY (`quest_id`, `id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- Their outlines, in order: world coordinates.
CREATE TABLE `quest_poi_point` (
  `quest_id` int(10) unsigned NOT NULL,
  `poi_id` int(10) unsigned NOT NULL,
  `idx` int(10) unsigned NOT NULL,
  `x` int(11) NOT NULL DEFAULT 0,
  `y` int(11) NOT NULL DEFAULT 0,
  PRIMARY KEY (`quest_id`, `poi_id`, `idx`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

INSERT INTO `dmangos_schema_version` (`version`) VALUES (19);
