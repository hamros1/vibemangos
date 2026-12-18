-- A creature's second set of Blizzard's static flags (CMaNGOS's `StaticFlags2`): 0x40 `NO_WOUNDED_SLOWDOWN`, those not
-- slowed below 30% of their health (dmangos.world.creatures.motion.woundedSlowdown).
ALTER TABLE `creature_def`
  ADD COLUMN `static_flags_2` int(10) unsigned NOT NULL DEFAULT 0;

INSERT INTO `dmangos_schema_version` (`version`) VALUES (34);
