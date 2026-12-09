-- 3.3.5a: the spells on a vehicle's bar, for whoever drives it (TrinityCore's `creature_template_spell` of the
-- creatures that are vehicles: Wintergrasp's catapults' shots, a drake's breath), by slot.
CREATE TABLE `vehicle_spell` (
  `creature_def_id` int(10) unsigned NOT NULL,
  `slot` tinyint(3) unsigned NOT NULL,
  `spell_id` int(10) unsigned NOT NULL,
  PRIMARY KEY (`creature_def_id`, `slot`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

INSERT INTO `dmangos_schema_version` (`version`) VALUES (25);
