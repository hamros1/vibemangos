-- A script's numbers changed from the defaults its `@tunables` give (docs/SCRIPTING.md, "Tunable numbers"): the key
-- is the struct's name and the field's, the value as the field's type reads it (`30s`, `1500ms`, `2min`, `25`, `true`).
-- No upstream database has the table: an import leaves it empty, and the fixes of sql/world/fixes/ fill it.
CREATE TABLE `script_tunable` (
  `key` varchar(128) NOT NULL,
  `value` varchar(32) NOT NULL,
  `comment` text DEFAULT NULL,
  PRIMARY KEY (`key`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

INSERT INTO `dmangos_schema_version` (`version`) VALUES (8);
