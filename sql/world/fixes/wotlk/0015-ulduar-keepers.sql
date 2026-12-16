-- The Keeper encounter controls.
UPDATE gameobject_def SET script_name = 'go_wrath_thorim_lever'
WHERE id = 194264 AND script_name = '';

UPDATE gameobject_def SET script_name = 'go_wrath_mimiron_emergency_button'
WHERE id = 194739 AND script_name = '';

UPDATE creature_def SET script_name = 'npc_wrath_mimiron_rocket'
WHERE id = 34047 AND script_name = '';

-- Keep each mode's chest on the map so the copy can release it on completion.
INSERT IGNORE INTO gameobject_spawn (id, def_id, map, spawn_mask, x, y, z, orientation)
VALUES (9299401,194324,603,1,2332.4,-52.3,425.55,3.14159),
       (9299402,194325,603,1,2332.4,-52.3,425.55,3.14159),
       (9299403,194326,603,1,2332.4,-52.3,425.55,3.14159),
       (9299404,194327,603,1,2332.4,-52.3,425.55,3.14159),
       (9299405,194328,603,2,2332.4,-52.3,425.55,3.14159),
       (9299406,194329,603,2,2332.4,-52.3,425.55,3.14159),
       (9299407,194330,603,2,2332.4,-52.3,425.55,3.14159),
       (9299408,194331,603,2,2332.4,-52.3,425.55,3.14159),
       (9299409,194789,603,1,2744.65,2577.46,364.397,4.71239),
       (9299410,194956,603,2,2744.65,2577.46,364.397,4.71239),
       (9299411,194957,603,1,2744.65,2577.46,364.397,4.71239),
       (9299412,194958,603,2,2744.65,2577.46,364.397,4.71239);
