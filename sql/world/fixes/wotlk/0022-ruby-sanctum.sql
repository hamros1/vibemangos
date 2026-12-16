UPDATE instance_template SET script_name = 'wrath_ruby_sanctum'
WHERE map = 724 AND script_name = '';
UPDATE gameobject_def SET script_name = 'go_wrath_halion_portal'
WHERE id IN (202794,202795,202796) AND script_name = '';
INSERT IGNORE INTO spell_script (spell_id,script_name)
VALUES (74502,'spell_ruby_enervating_brand'),
       (74562,'spell_ruby_combustion_consumption'),
       (74792,'spell_ruby_combustion_consumption'),
       (74812,'spell_ruby_leave_twilight');
INSERT IGNORE INTO creature_spawn (id,def_id,map,spawn_mask,phase_mask,x,y,z,orientation)
VALUES (9299901,39863,724,15,1,3156.67,533.811,72.988,3.159),
       (9299902,40142,724,15,32,3156.625,533.267,72.972,3.159);
INSERT IGNORE INTO gameobject_spawn (id,def_id,map,spawn_mask,phase_mask,x,y,z,orientation)
VALUES (9299911,202794,724,15,1,3156.8,566.2,72.6,4.71),
       (9299912,202795,724,15,32,3156.8,566.2,72.6,4.71),
       (9299913,202796,724,15,1,3156.8,566.2,72.6,4.71);
