-- Old-world creatures that strike too fast, as corrected in 1.12 (see classic/0004): 2.4.3 has these times already.
UPDATE creature_def SET melee_attack_time_ms = 2000 WHERE id IN (
    3586, 4030, 10949, 10953, 15440, 15491, 15620
);
UPDATE creature_def SET melee_attack_time_ms = 2400 WHERE id IN (
    16080
);
UPDATE creature_def SET melee_attack_time_ms = 2600 WHERE id IN (
    16103
);
