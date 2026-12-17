-- The Death Knights' start: the Val'kyr Battle-maiden raises who summoned her, and the Dark Rider of Acherus fights as the
-- death knight he is; the Crusade's land cannons stand and fire. And the Vault Geists rip. Safe to run twice.
DELETE FROM creature_ai_event WHERE creature_def_id IN (28534, 28768);
INSERT INTO creature_ai_event (id, creature_def_id, event_type, event_chance, event_flags, event_param_1, event_param_2, event_param_3,
    event_param_4, action_1_type, action_1_param_1, action_1_param_2, action_1_param_3, action_2_type, action_2_param_1, action_2_param_2,
    action_3_type, action_3_param_1, comment, position) VALUES
    (2853401, 28534, 11, 100, 0, 0, 0, 0, 0, 11, 51918, 11, 0, 54, 28497, 11, 41, 9000, 'Val''kyr Battle-maiden: on spawning, Revive, a line, gone', 0),
    (2876801, 28768, 4, 100, 0, 0, 0, 0, 0, 54, 0, 0, 20206, 0, 0, 0, 0, 0, 'Dark Rider of Acherus: at the pull, a line', 0),
    (2876802, 28768, 0, 100, 1025, 0, 1500, 6000, 9000, 11, 52372, 1, 0, 0, 0, 0, 0, 0, 'Dark Rider of Acherus: in a fight, Icy Touch', 1),
    (2876803, 28768, 0, 100, 1025, 3000, 7000, 6000, 9000, 11, 52373, 1, 0, 0, 0, 0, 0, 0, 'Dark Rider of Acherus: in a fight, Plague Strike', 2),
    (2876804, 28768, 0, 100, 1025, 6000, 10000, 6000, 9000, 11, 52374, 1, 0, 0, 0, 0, 0, 0, 'Dark Rider of Acherus: in a fight, Blood Strike', 3),
    (2876805, 28768, 9, 100, 1025, 5, 45, 3000, 3000, 11, 52356, 1, 0, 0, 0, 0, 0, 0, 'Dark Rider of Acherus: at range, Throw', 4);
INSERT IGNORE INTO db_script_random (id, type, target_id) VALUES
    (20206, 0, 28847), (20206, 0, 28848), (20206, 0, 28849), (20206, 0, 28850), (20206, 0, 28851), (20206, 0, 28852),
    (20206, 0, 28853), (20206, 0, 28854);

DELETE FROM creature_ai_event WHERE creature_def_id IN (29104, 28850, 29720);
INSERT INTO creature_ai_event (id, creature_def_id, event_type, event_chance, event_flags, event_param_1, event_param_2, event_param_3,
    event_param_4, action_1_type, action_1_param_1, action_1_param_2, action_2_type, action_2_param_1, comment, position) VALUES
    (2885001, 28850, 11, 100, 0, 0, 0, 0, 0, 21, 0, 0, 0, 0, 'Scarlet Land Cannon: on spawning, does not move', 0),
    (2885002, 28850, 0, 100, 1025, 0, 1000, 2500, 2500, 11, 52539, 1, 0, 0, 'Scarlet Land Cannon: in a fight, Cannonball', 1),
    (2972001, 29720, 0, 100, 1025, 6000, 12000, 25000, 35000, 11, 36590, 1, 0, 0, 'Vault Geist: in a fight, Rip', 0);
