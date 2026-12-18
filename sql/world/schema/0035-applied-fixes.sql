-- Which of sql/world/fixes/ a world database has (tools/world/fixes.py): each file's flavor and name, and the sha256
-- of the text applied. And the revisions of game masters' world edits (dmangos.world.data.worldcatalog), which the
-- server made at start-up before this: kept where it did.
CREATE TABLE `dmangos_fix_applied` (
  `name` varchar(128) NOT NULL COMMENT 'FLAVOR/FILE, e.g. wotlk/0001-scripts.sql',
  `sha` char(64) NOT NULL,
  `applied_at` timestamp NOT NULL DEFAULT current_timestamp(),
  PRIMARY KEY (`name`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE IF NOT EXISTS `dmangos_world_catalog` (
  `catalog` tinyint(3) unsigned NOT NULL,
  `entry` int(10) unsigned NOT NULL,
  `revision` bigint(20) unsigned NOT NULL,
  `pending` int(10) unsigned NOT NULL DEFAULT 0,
  PRIMARY KEY (`catalog`, `entry`)
) ENGINE=InnoDB;

INSERT INTO `dmangos_schema_version` (`version`) VALUES (35);
