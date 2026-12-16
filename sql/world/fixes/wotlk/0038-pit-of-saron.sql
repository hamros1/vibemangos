UPDATE instance_template SET script_name = 'wrath_pit_of_saron'
WHERE map = 658 AND script_name = '';

UPDATE creature_def SET script_name = 'npc_wrath_pit_of_saron_exploding_orb'
WHERE id = 36610 AND script_name = '';

INSERT IGNORE INTO area_trigger_script (area_trigger_id,script_name) VALUES
    (5580,'wrath_pit_of_saron_cavern'),(5581,'wrath_pit_of_saron_cavern'),(5633,'wrath_pit_of_saron_platform');

INSERT IGNORE INTO spell_script (spell_id,script_name)
VALUES (69172,'spell_wrath_tyrannus_overlords_brand');
