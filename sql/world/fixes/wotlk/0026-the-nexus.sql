UPDATE instance_template SET script_name = 'wrath_the_nexus'
WHERE map = 576 AND script_name = '';

UPDATE gameobject_def SET script_name = 'go_wrath_nexus_containment_sphere'
WHERE id IN (188526,188527,188528) AND script_name = '';

UPDATE creature_def SET script_name = 'npc_wrath_telestra_echo'
WHERE id IN (26928,26929,26930) AND script_name = '';
