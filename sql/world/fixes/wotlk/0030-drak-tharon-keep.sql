UPDATE instance_template SET script_name = 'wrath_drak_tharon_keep'
WHERE map = 600 AND script_name = '';

UPDATE creature_def SET script_name = 'npc_wrath_drak_tharon_crystal_handler'
WHERE id = 26627 AND script_name = '';
