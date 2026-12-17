-- 3.3.5a: what a creature, game object or area trigger does when something happens to it (TrinityCore's `smart_scripts`, its numbers), the terms a rule
-- also needs (its `conditions`), and the lines it picks from (`creature_text`). Run by the script `rule_driven`.
CREATE TABLE `creature_rule` (
  `kind` varchar(8) NOT NULL COMMENT 'creature, spawn, object, trigger, list or group (a summoned group)',
  `owner` int(10) unsigned NOT NULL COMMENT 'the creature, its spawn, the object, the trigger, the list, or the creature that summons',
  `id` smallint(5) unsigned NOT NULL,
  `link` smallint(5) unsigned NOT NULL DEFAULT 0,
  `event` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `phases` int(10) unsigned NOT NULL DEFAULT 0,
  `chance` tinyint(3) unsigned NOT NULL DEFAULT 100,
  `flags` int(10) unsigned NOT NULL DEFAULT 0,
  `when_1` int(10) unsigned NOT NULL DEFAULT 0,
  `when_2` int(10) unsigned NOT NULL DEFAULT 0,
  `when_3` int(10) unsigned NOT NULL DEFAULT 0,
  `when_4` int(10) unsigned NOT NULL DEFAULT 0,
  `when_5` int(10) unsigned NOT NULL DEFAULT 0,
  `action` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `what_1` int(10) unsigned NOT NULL DEFAULT 0,
  `what_2` int(10) unsigned NOT NULL DEFAULT 0,
  `what_3` int(10) unsigned NOT NULL DEFAULT 0,
  `what_4` int(10) unsigned NOT NULL DEFAULT 0,
  `what_5` int(10) unsigned NOT NULL DEFAULT 0,
  `what_6` int(10) unsigned NOT NULL DEFAULT 0,
  `target` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `whom_1` int(10) unsigned NOT NULL DEFAULT 0,
  `whom_2` int(10) unsigned NOT NULL DEFAULT 0,
  `whom_3` int(10) unsigned NOT NULL DEFAULT 0,
  `whom_4` int(10) unsigned NOT NULL DEFAULT 0,
  `x` float NOT NULL DEFAULT 0,
  `y` float NOT NULL DEFAULT 0,
  `z` float NOT NULL DEFAULT 0,
  `orientation` float NOT NULL DEFAULT 0,
  PRIMARY KEY (`kind`, `owner`, `id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE `creature_rule_condition` (
  `kind` varchar(8) NOT NULL,
  `owner` int(10) unsigned NOT NULL,
  `rule` smallint(5) unsigned NOT NULL,
  `position` tinyint(3) unsigned NOT NULL,
  `alternative` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `type` tinyint(3) unsigned NOT NULL,
  `of_self` tinyint(1) NOT NULL DEFAULT 0,
  `negative` tinyint(1) NOT NULL DEFAULT 0,
  `value_1` int(10) unsigned NOT NULL DEFAULT 0,
  `value_2` int(10) unsigned NOT NULL DEFAULT 0,
  `value_3` int(10) unsigned NOT NULL DEFAULT 0,
  PRIMARY KEY (`kind`, `owner`, `rule`, `position`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE `creature_rule_text` (
  `creature_def_id` int(10) unsigned NOT NULL,
  `text_group` tinyint(3) unsigned NOT NULL,
  `position` tinyint(3) unsigned NOT NULL,
  `broadcast_text_id` int(10) unsigned NOT NULL,
  PRIMARY KEY (`creature_def_id`, `text_group`, `position`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

INSERT INTO `dmangos_schema_version` (`version`) VALUES (31);
