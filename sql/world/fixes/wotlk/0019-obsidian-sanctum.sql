UPDATE instance_template SET script_name = 'wrath_obsidian_sanctum'
WHERE map = 615 AND script_name = '';

UPDATE gameobject_def SET script_name = 'go_wrath_obsidian_portal'
WHERE id IN (193988,193989) AND script_name = '';

UPDATE creature_def SET script_name = 'npc_wrath_twilight_egg'
WHERE id = 31204 AND script_name = '';

-- Each material portal has an exit in the twilight phase at the same place.
INSERT IGNORE INTO gameobject_spawn (id,def_id,map,spawn_mask,phase_mask,x,y,z,orientation)
VALUES (9299701,193989,615,3,16,3246.47,515.27,58.62,1.57),
       (9299702,193989,615,3,16,3154.78,515.89,90.98,1.57),
       (9299703,193989,615,3,16,3216.13,648.33,87.08,1.57),
       (9299704,193989,615,3,16,3383.81,532.52,96.97,1.57);

-- The surviving drakes when Sartharion is pulled determine the extra rewards.
INSERT IGNORE INTO world_condition (id,type,value_1,comment)
VALUES (9300611,18,6151,'Obsidian Sanctum: at least one drake up at the pull'),
       (9300612,18,6152,'Obsidian Sanctum: at least two drakes up at the pull'),
       (9300613,18,6153,'Obsidian Sanctum: all three drakes up at the pull');

INSERT IGNORE INTO loot
    (source,loot_id,item_id,chance_percent,group_id,min_count_or_reference,max_count,condition_id)
VALUES ('creature',1028860,43988,0,1,1,1,9300611),
       ('creature',1028860,43989,0,1,1,1,9300611),
       ('creature',1028860,43990,0,1,1,1,9300611),
       ('creature',1028860,43991,0,1,1,1,9300611),
       ('creature',1028860,43992,0,1,1,1,9300611),
       ('creature',1028860,43993,0,2,1,1,9300612),
       ('creature',1028860,43994,0,2,1,1,9300612),
       ('creature',1028860,43995,0,2,1,1,9300612),
       ('creature',1028860,43996,0,2,1,1,9300612),
       ('creature',1028860,43998,0,2,1,1,9300612),
       ('creature',1028860,43986,100,0,1,1,9300613),
       ('creature',1031311,2,100,0,-1034349,1,9300611),
       ('creature',1031311,3,100,0,-1034349,1,9300612),
       ('creature',1031311,4,100,0,-1034349,1,9300613),
       ('creature',1031311,44000,0,2,1,1,9300611),
       ('creature',1031311,44002,0,2,1,1,9300611),
       ('creature',1031311,44003,0,2,1,1,9300611),
       ('creature',1031311,44004,0,2,1,1,9300611),
       ('creature',1031311,44005,0,3,1,1,9300612),
       ('creature',1031311,44006,0,3,1,1,9300612),
       ('creature',1031311,44007,0,3,1,1,9300612),
       ('creature',1031311,44008,0,3,1,1,9300612),
       ('creature',1031311,44011,0,3,1,1,9300612),
       ('creature',1031311,43954,100,0,1,1,9300613);
