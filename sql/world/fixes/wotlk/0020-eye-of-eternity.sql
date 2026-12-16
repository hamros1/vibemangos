UPDATE instance_template SET script_name = 'wrath_eye_of_eternity'
WHERE map = 616 AND script_name = '';
UPDATE gameobject_def SET script_name = 'go_wrath_focusing_iris'
WHERE id IN (193958,193960) AND script_name = '';
UPDATE creature_def SET script_name = 'npc_wrath_malygos_vortex'
WHERE id = 30090 AND script_name = '';
UPDATE gameobject_def SET flags = flags & ~16
WHERE id IN (193905,193967,194158,194159);
INSERT IGNORE INTO gameobject_spawn (id,def_id,map,spawn_mask,x,y,z,orientation)
VALUES (9299801,193905,616,1,754.48,1301.66,220.12,3.14),
       (9299802,193967,616,2,754.48,1301.66,220.12,3.14),
       (9299803,194158,616,1,758.22,1301.66,220.12,3.14),
       (9299804,194159,616,2,758.22,1301.66,220.12,3.14);
