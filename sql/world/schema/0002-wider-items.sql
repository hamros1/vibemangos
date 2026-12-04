-- 3.3.5a's items need more room than 1.12's and 2.4.3's (an item level of 435).
ALTER TABLE `item_def`
  MODIFY `allowable_race` int(11) NOT NULL DEFAULT -1,
  MODIFY `item_level` smallint(5) unsigned NOT NULL DEFAULT 0,
  MODIFY `max_count` int(10) unsigned NOT NULL DEFAULT 0,
  MODIFY `stackable` int(10) unsigned NOT NULL DEFAULT 1,
  MODIFY `spell_charges_1` smallint(6) NOT NULL DEFAULT 0,
  MODIFY `spell_charges_2` smallint(6) NOT NULL DEFAULT 0,
  MODIFY `spell_charges_3` smallint(6) NOT NULL DEFAULT 0,
  MODIFY `spell_charges_4` smallint(6) NOT NULL DEFAULT 0,
  MODIFY `spell_charges_5` smallint(6) NOT NULL DEFAULT 0,
  MODIFY `totem_category` smallint(6) NOT NULL DEFAULT 0;

INSERT INTO `dmangos_schema_version` (`version`) VALUES (2);
