UPDATE instance_template SET script_name = 'wrath_trial_of_the_crusader'
WHERE map = 649 AND script_name = '';

-- The two entrance announcers share a script and never spawn in the same difficulty.
INSERT IGNORE INTO creature_spawn (id, def_id, map, spawn_mask, x, y, z, orientation)
VALUES (9299601,34816,649,3,559.153,90.557,395.273,5.079),
       (9299602,35909,649,12,559.153,90.557,395.273,5.079);

-- The instance script controls when these caches are visible.
UPDATE gameobject_def SET flags = flags & ~16
WHERE id IN (195631,195632,195633,195635);

-- Corpses on the arena floor are moved to the passage after it collapses.
INSERT IGNORE INTO spell_target_position
    (spell_id, target_map, target_x, target_y, target_z, target_orientation)
VALUES (69016,649,631.939,136.504,142.554,0.803332);
