-- 2.4.3 and 3.3.5a: a creature's and a game object's cursor icon (`IconName`), and a game object's cast bar caption
-- (`castBarCaption`): the query responses carry them.
ALTER TABLE `creature_def`
  ADD COLUMN `icon_name` varchar(100) NOT NULL DEFAULT '';
ALTER TABLE `gameobject_def`
  ADD COLUMN `icon_name` varchar(100) NOT NULL DEFAULT '',
  ADD COLUMN `cast_bar_caption` varchar(100) NOT NULL DEFAULT '';

INSERT INTO `dmangos_schema_version` (`version`) VALUES (20);
