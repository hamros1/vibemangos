UPDATE gameobject_def
SET script_name = 'go_icecrown_scourge_transporter'
WHERE id = 202244 AND script_name = '';

-- The defeated Deathbringer's cache is placed by the raid script, with the original spawn ID and loot.
UPDATE gameobject_spawn
SET respawn_min_seconds = -604800, respawn_max_seconds = -604800
WHERE map = 631 AND def_id IN (202238, 202239, 202240, 202241) AND respawn_min_seconds = 604800;

-- The raid creates the appropriate faction's commander when the Gunship Battle reaches the Rise.
UPDATE creature_spawn SET spawn_mask = 0
WHERE id = 9255726 AND map = 631 AND def_id = 37187;
