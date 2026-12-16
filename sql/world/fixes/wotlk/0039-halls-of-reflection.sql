UPDATE instance_template SET script_name = 'wrath_halls_of_reflection'
WHERE map = 668 AND script_name = '';

INSERT IGNORE INTO area_trigger_script (area_trigger_id,script_name) VALUES
    (5605,'wrath_halls_of_reflection_route'),(5697,'wrath_halls_of_reflection_route'),
    (5689,'wrath_halls_of_reflection_route'),(5660,'wrath_halls_of_reflection_route');

INSERT IGNORE INTO spell_script (spell_id,script_name)
VALUES (72368,'spell_wrath_reflection_shared_suffering'),(72369,'spell_wrath_reflection_shared_suffering');
