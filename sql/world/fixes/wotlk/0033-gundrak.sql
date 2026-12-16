UPDATE instance_template SET script_name = 'wrath_gundrak'
WHERE map = 604 AND script_name = '';

UPDATE gameobject_def SET script_name = 'go_wrath_gundrak_altar'
WHERE id IN (192518,192519,192520) AND script_name = '';

UPDATE creature_def SET script_name = 'npc_wrath_gundrak_snake_wrap'
WHERE id = 29742 AND script_name = '';
