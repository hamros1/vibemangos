UPDATE instance_template SET script_name = 'wrath_utgarde_pinnacle'
WHERE map = 575 AND script_name = '';

UPDATE creature_def SET script_name = 'npc_wrath_svala_sorrowgrave'
WHERE id = 26668 AND script_name = '';
UPDATE creature_def SET script_name = 'npc_wrath_ymiron_spirit_fount'
WHERE id = 27339 AND script_name = '';

UPDATE gameobject_def SET script_name = 'go_wrath_pinnacle_stasis_generator'
WHERE id = 188593 AND script_name = '';
UPDATE gameobject_def SET script_name = 'go_wrath_pinnacle_harpoon_launcher'
WHERE id IN (192175,192176,192177) AND script_name = '';

UPDATE creature_def SET loot_id = 1000000 + id WHERE id IN (26692,30819) AND loot_id = 0;
INSERT IGNORE INTO loot
    (source,loot_id,item_id,chance_percent,group_id,min_count_or_reference,max_count,condition_id)
VALUES ('creature',1026692,37372,100,0,1,1,0),
       ('creature',1030819,37372,100,0,1,1,0);
