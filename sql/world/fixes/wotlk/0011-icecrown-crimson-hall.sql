-- The imported controller's summon group has no standing placements for the princes.
-- Keep their original positions and ordinary raid death and loot records.
INSERT IGNORE INTO creature_spawn
(id, def_id, map, spawn_mask, x, y, z, orientation, respawn_min_seconds, respawn_max_seconds, phase_mask)
VALUES
(9363101, 37970, 631, 15, 4680.29, 2769.24, 364.17, 3.14159, 604800, 604800, 1),
(9363102, 37972, 631, 15, 4682.73, 2783.42, 364.17, 3.14159, 604800, 604800, 1),
(9363103, 37973, 631, 15, 4682.89, 2755.11, 364.17, 3.14159, 604800, 604800, 1);

UPDATE creature_spawn
SET respawn_min_seconds = 604800, respawn_max_seconds = 604800
WHERE def_id = 38008 AND map = 631;

UPDATE creature_def
SET script_name = 'npc_wrath_council_shock_vortex'
WHERE id = 38422 AND script_name = '';

UPDATE creature_def
SET script_name = 'npc_wrath_blood_queen_shadows'
WHERE id = 38163 AND script_name = '';

INSERT IGNORE INTO area_trigger_script (area_trigger_id, script_name) VALUES
(5708, 'icecrown_council_entrance');
