UPDATE creature_def SET script_name = 'npc_wrath_onyxian_lair_guard'
WHERE id = 36561 AND script_name = '';

UPDATE creature_spawn SET spawn_mask = spawn_mask | 2
WHERE map = 249 AND def_id = 12758;
