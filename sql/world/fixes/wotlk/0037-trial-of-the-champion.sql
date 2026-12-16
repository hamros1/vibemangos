UPDATE instance_template SET script_name = 'wrath_trial_of_the_champion'
WHERE map = 650 AND script_name = '';

-- The drivable tournament seat used by the Argent Battleworg also fits the Alliance warhorse.
UPDATE creature_def SET vehicle_id = 486 WHERE id = 35644 AND vehicle_id = 529;

INSERT IGNORE INTO spell_script (spell_id,script_name) VALUES (66867,'spell_wrath_trial_throw_hammer');
