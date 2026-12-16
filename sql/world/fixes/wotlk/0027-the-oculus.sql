UPDATE instance_template SET script_name = 'wrath_the_oculus'
WHERE map = 578 AND script_name = '';

UPDATE creature_def SET script_name = 'npc_wrath_oculus_unstable_sphere'
WHERE id = 28166 AND script_name = '';

UPDATE creature_def SET script_name = 'npc_wrath_oculus_planar_anomaly'
WHERE id = 30879 AND script_name = '';
