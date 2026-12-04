-- 3.3.5a: the phases a placement is in, one bit each (1: the normal world). A player sees it only when they share one.
ALTER TABLE `creature_spawn`
  ADD `phase_mask` int(10) unsigned NOT NULL DEFAULT 1;
ALTER TABLE `gameobject_spawn`
  ADD `phase_mask` int(10) unsigned NOT NULL DEFAULT 1;

INSERT INTO `dmangos_schema_version` (`version`) VALUES (5);
