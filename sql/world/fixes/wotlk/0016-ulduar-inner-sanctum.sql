UPDATE gameobject_def SET script_name = 'go_wrath_flee_to_the_surface'
WHERE id = 194625 AND script_name = '';

UPDATE gameobject_def SET script_name = 'go_wrath_celestial_planetarium_access'
WHERE id IN (194628, 194752) AND script_name = '';

UPDATE creature_def SET script_name = 'npc_wrath_yogg_saron_sanity_well'
WHERE id = 33991 AND script_name = '';

UPDATE creature_def SET script_name = 'npc_wrath_yogg_saron_death_ray'
WHERE id = 33882 AND script_name = '';

UPDATE creature_def SET script_name = 'npc_wrath_algalon_cosmic_smash'
WHERE id = 33104 AND script_name = '';

-- A closed vision door preserves the damage the raid dealt to the brain in earlier visions.
UPDATE creature_def SET regenerate_stats = regenerate_stats & ~2
WHERE id IN (33890, 33954, 32955, 34215);

-- The freed Keepers wait by the gate before the prison descent.
INSERT IGNORE INTO creature_spawn (id, def_id, map, spawn_mask, x, y, z, orientation, wander_distance)
VALUES (9299501,33241,603,3,1888.7,266.4,418.4,4.7,0),
       (9299502,33213,603,3,1886.1,267.9,418.4,4.7,0),
       (9299503,33244,603,3,1883.7,269.3,418.4,4.7,0),
       (9299504,33242,603,3,1881.2,270.8,418.4,4.7,0);
