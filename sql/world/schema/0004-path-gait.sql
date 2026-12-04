-- 3.3.5a: whether a creature walks or runs to a point of a shared path (0: as it does, 1: walks, 2: runs).
ALTER TABLE `waypoint_path`
  ADD `gait` tinyint(3) unsigned NOT NULL DEFAULT 0;

INSERT INTO `dmangos_schema_version` (`version`) VALUES (4);
