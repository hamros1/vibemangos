-- 3.3.5a's vehicles: the `Vehicle.dbc` record a creature is (its seats; the cores' `creature_template.VehicleId`: the
-- client's data has the records but not which creature is which), and the creatures a vehicle carries in its seats
-- as it appears (TrinityCore's `vehicle_template_accessory`: Wintergrasp's cannons' crews, a drake's rider).
ALTER TABLE `creature_def`
  ADD COLUMN `vehicle_id` int(10) unsigned NOT NULL DEFAULT 0;

CREATE TABLE `vehicle_accessory` (
  `creature_def_id` int(10) unsigned NOT NULL,
  `seat` tinyint(4) NOT NULL DEFAULT 0,
  `accessory_creature_def_id` int(10) unsigned NOT NULL,
  `minion` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `summon_type` tinyint(3) unsigned NOT NULL DEFAULT 6,
  `summon_timer_ms` int(10) unsigned NOT NULL DEFAULT 30000,
  `description` varchar(255) NOT NULL DEFAULT '',
  PRIMARY KEY (`creature_def_id`, `seat`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

INSERT INTO `dmangos_schema_version` (`version`) VALUES (24);
