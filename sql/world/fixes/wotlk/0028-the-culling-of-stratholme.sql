UPDATE instance_template SET script_name = 'wrath_culling_of_stratholme'
WHERE map = 595 AND script_name = '';

INSERT IGNORE INTO spell_script (spell_id,script_name)
VALUES (52708,'spell_wrath_culling_steal_flesh');
