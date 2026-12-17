-- The Sickly Deer and Gazelles run from a fight (the creature's static flag NO_MELEE_FLEE). Safe to run twice.
UPDATE creature_def SET static_flags_1 = static_flags_1 | 0x100000 WHERE id IN (12296, 12298);
