-- 3.3.5a: the spells the server knows and the client does not, as the fields of Spell.dbc they set.
CREATE TABLE `server_spell` (
  `spell_id` mediumint(8) unsigned NOT NULL,
  `field` tinyint(3) unsigned NOT NULL COMMENT 'of Spell.dbc (build 12340), from 0',
  `value` int(10) unsigned NOT NULL COMMENT 'its 32 bits: a negative number or a fraction as the file has it',
  PRIMARY KEY (`spell_id`, `field`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

INSERT INTO `dmangos_schema_version` (`version`) VALUES (32);
