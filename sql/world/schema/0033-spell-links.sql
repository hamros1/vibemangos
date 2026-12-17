-- 3.3.5a: the spells that come with another, or take another's aura away (dmangos.world.spells.spelllinks).
CREATE TABLE `spell_link` (
  `spell_id` mediumint(8) unsigned NOT NULL,
  `happens` tinyint(3) unsigned NOT NULL COMMENT '1 as it is cast, 2 on each unit it hits, 3 with its aura, 4 as its aura ends',
  `linked_spell_id` mediumint(8) unsigned NOT NULL,
  `removes` tinyint(1) NOT NULL DEFAULT 0 COMMENT '1: its aura is taken away, not cast',
  `comment` varchar(255) NOT NULL DEFAULT '',
  PRIMARY KEY (`spell_id`, `happens`, `linked_spell_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

INSERT INTO `dmangos_schema_version` (`version`) VALUES (33);
