UPDATE instance_template SET script_name = 'wrath_the_violet_hold'
WHERE map = 608 AND script_name = '';

UPDATE gameobject_def SET script_name = 'go_wrath_violet_hold_defense_crystal'
WHERE id = 193611 AND script_name = '';

-- The first and second prisoner are randomized. The instance records those two encounter bits.
DELETE FROM instance_encounter
WHERE id IN (541,542,543,544) AND last_of_dungeon = 0;

INSERT IGNORE INTO spell_script (spell_id, script_name) VALUES (54361, 'spell_wrath_zuramat_void_shift');
