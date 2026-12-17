-- Creatures in vehicles' seats and the quests that need them: Gymer (The Storm King's Vengeance), the Frostbrood
-- Skytalons (Volatility, Borrowed Technology), and the finales of Overlord Drakuru (Betrayal) and Engineer Helice
-- (Engineering a Disaster). The data is TrinityCore 3.3.5's.

UPDATE creature_def SET script_name = 'npc_wrath_gymer' WHERE id = 29884 AND script_name = '';
UPDATE creature_def SET script_name = 'npc_wrath_armored_decoy' WHERE id = 31578 AND script_name = '';
UPDATE creature_def SET script_name = 'npc_wrath_overlord_drakuru' WHERE id = 28503 AND script_name = '';
UPDATE creature_def SET script_name = 'npc_wrath_drakuru_betrayed' WHERE id = 28998 AND script_name = '';
UPDATE creature_def SET script_name = 'npc_wrath_blightblood_troll' WHERE id = 28931 AND script_name = '';
UPDATE creature_def SET script_name = 'npc_wrath_lich_king_voltarus' WHERE id = 28498 AND script_name = '';
UPDATE creature_def SET script_name = 'npc_wrath_engineer_helice' WHERE id = 28787 AND script_name = '';
DELETE FROM creature_ai_event WHERE creature_def_id = 28998;

-- The Argent Tournament's duels: the cities' valiants and champions, the squires' riders.
UPDATE creature_def SET script_name = 'npc_wrath_tournament_duelist' WHERE script_name = '' AND id IN
    (33285, 33306, 33382, 33383, 33384, 33558, 33559, 33561, 33562, 33564,
     33738, 33739, 33740, 33743, 33744, 33745, 33746, 33747, 33748, 33749);
UPDATE creature_def SET script_name = 'npc_wrath_argent_valiant' WHERE id = 33707 AND script_name = '';
UPDATE creature_def SET script_name = 'npc_wrath_tournament_squire' WHERE id IN (33447, 33518) AND script_name = '';
DELETE FROM creature_ai_event WHERE creature_def_id IN
    (33285, 33306, 33382, 33383, 33384, 33558, 33559, 33561, 33562, 33564,
     33738, 33739, 33740, 33743, 33744, 33745, 33746, 33747, 33748, 33749, 33707, 33448);

-- The Lich King's Touch of Death is for Drakuru, whose Despawn Blightblood is for his trolls.
INSERT IGNORE INTO spell_script_target (spell_id, type, target_id, inverse_effect_mask) VALUES
    (54236, 1, 28998, 0),
    (61492, 1, 28931, 0);

-- Gymer tells his rider alone where to go (5: a raid boss's whisper, TrinityCore's type 42).
UPDATE broadcast_text SET chat_type_id = 5 WHERE id = 30511 AND chat_type_id = 0;

-- Prince Navarius, as he dies: his riders' credit, and Thrym (whom TrinityCore has leap down to where he stands here).
INSERT IGNORE INTO creature_ai_summon_spot (id, x, y, z, orientation, duration_seconds, comment) VALUES
    (1076001, 5555.58, -2223.97, 235.967, 5.4, 120, 'Prince Navarius: Thrym');
INSERT IGNORE INTO creature_ai_event
    (id, creature_def_id, event_type, event_chance, event_flags, action_1_type, action_1_param_1, action_1_param_2,
     action_1_param_3, action_2_type, action_2_param_1, action_2_param_2, action_2_param_3, action_3_type,
     action_3_param_1, action_3_param_2, comment) VALUES
    (2001076001, 29821, 6, 100, 1, 11, 55660, 6, 2, 32, 29895, 6, 1076001, 54, 30658, 0,
     'Prince Navarius: credit and Thrym on death'),
    (2001076002, 29895, 11, 100, 1, 54, 30656, 0, 0, 0, 0, 0, 0, 0, 0, 0, 'Thrym: greeting');

-- Gossip. Gymer's answers, for those on his quest; Overlord Drakuru's offer, for his betrayers, and his reports, for
-- those who took Stefan Vadu's orders only after they had done Drakuru's; the way out of Voltarus.
INSERT IGNORE INTO world_condition (id, type, value_1, value_2, comment) VALUES
    (1076001, 9, 12713, 0, 'Betrayal taken'),
    (1076002, 9, 12919, 0, 'The Storm King''s Vengeance taken'),
    (1076011, 8, 12664, 0, 'Dark Horizon done'),
    (1076012, 9, 12661, 1, 'Infiltrating Voltarus under way'),
    (1076013, 8, 12673, 0, 'It Rolls Downhill done'),
    (1076014, 9, 12669, 1, 'So Far, So Bad under way'),
    (1076015, 8, 12686, 0, 'Zero Tolerance done'),
    (1076016, 9, 12677, 1, 'Hazardous Materials under way'),
    (1076017, 8, 12690, 0, 'Fuel for the Fire done'),
    (1076018, 9, 12676, 1, 'Sabotage under way'),
    (1076021, -1, 1076011, 1076012, 'Drakuru: Gorebag''s tour'),
    (1076022, -1, 1076013, 1076014, 'Drakuru: the Blight Geists'),
    (1076023, -1, 1076015, 1076016, 'Drakuru: Darmuk'),
    (1076024, -1, 1076017, 1076018, 'Drakuru: the chieftains');
UPDATE gossip_menu_option SET condition_id = 1076001 WHERE menu_id = 9731 AND id = 0 AND condition_id = 0;
UPDATE gossip_menu_option SET condition_id = 1076024 WHERE menu_id = 9731 AND id = 4 AND condition_id = 0;
UPDATE gossip_menu_option SET condition_id = 1076002 WHERE menu_id = 9852 AND condition_id = 0;
UPDATE gossip_menu_option SET action_menu_id = 9855 WHERE menu_id = 9852 AND id = 0 AND action_menu_id = 0;
UPDATE gossip_menu_option SET action_menu_id = 9860 WHERE menu_id = 9852 AND id = 1 AND action_menu_id = 0;
UPDATE gossip_menu_option SET action_menu_id = 9852 WHERE menu_id IN (9855, 9860) AND id = 0 AND action_menu_id = 0;
INSERT IGNORE INTO gossip_menu_option
    (menu_id, id, option_icon, option_text, option_broadcast_text_id, option_id, npc_flag, action_menu_id,
     action_script_id, condition_id) VALUES
    (9731, 1, 0, 'Gorebag has shown me the Drakkari Empire. I am eager to help you conquer it!', 34002, 1, 1, 10403,
     1076001, 1076021),
    (9731, 2, 0, 'I have whipped the Blight Geists into shape!', 34005, 1, 1, 10404, 1076002, 1076022),
    (9731, 3, 0, 'I have defeated Darmuk! How else may I serve you?', 34008, 1, 1, 10405, 1076003, 1076023),
    (11091, 0, 0, 'I''m ready.', 28039, 1, 1, -1, 1076004, 0);
INSERT IGNORE INTO gossip_menu (menu_id, npc_text_id, script_id, condition_id, position) VALUES (11091, 15432, 0, 0, 0);
-- (data_flags 4: the player at himself, not at the object)
INSERT IGNORE INTO db_script (kind, id, step, command, data_long_1, data_flags, comment) VALUES
    ('gossip', 1076001, 0, 15, 52224, 0, 'Overlord Drakuru: credit for Gorebag''s tour'),
    ('gossip', 1076002, 0, 15, 52253, 0, 'Overlord Drakuru: credit for the Blight Geists'),
    ('gossip', 1076003, 0, 15, 52355, 0, 'Overlord Drakuru: credit for Darmuk'),
    ('gossip', 1076004, 0, 15, 57553, 4, 'Drakuru''s Last Wish: Escape Voltarus');

-- Engineer Helice's way out of the dig (TrinityCore's paths 23029601, 23029609 and 23029617, one after the other, with
-- its scripts' pauses), and the road she runs home on (23029625).
INSERT IGNORE INTO script_waypoint (creature_def_id, path_id, point, x, y, z, orientation, wait_ms, comment) VALUES
    (28787, 0, 1, 5916.65, 5377.12, -98.8919, 100, 0, ''),
    (28787, 0, 2, 5918.3, 5375.18, -98.8809, 100, 10000, 'the first explosives'),
    (28787, 0, 3, 5925.64, 5371.76, -98.8789, 100, 0, ''),
    (28787, 0, 4, 5928.46, 5377.63, -99.0292, 100, 0, ''),
    (28787, 0, 5, 5923.45, 5380.13, -102.074, 100, 0, ''),
    (28787, 0, 6, 5917.19, 5382.81, -106.243, 100, 0, ''),
    (28787, 0, 7, 5910.85, 5386.84, -106.243, 100, 0, ''),
    (28787, 0, 8, 5905.12, 5393.08, -104.363, 100, 0, ''),
    (28787, 0, 9, 5904.21, 5399.01, -99.6183, 100, 0, ''),
    (28787, 0, 10, 5903.87, 5404, -97.1499, 100, 0, ''),
    (28787, 0, 11, 5899.65, 5408.92, -95.8081, 100, 0, ''),
    (28787, 0, 12, 5894.6, 5406.42, -95.7731, 100, 0, ''),
    (28787, 0, 13, 5890.02, 5398.6, -95.4541, 100, 0, ''),
    (28787, 0, 14, 5888.2, 5389.77, -95.3902, 100, 0, ''),
    (28787, 0, 15, 5887.84, 5385.63, -95.3472, 100, 6000, 'the second explosives'),
    (28787, 0, 16, 5879.2, 5379.81, -94.224, 100, 0, ''),
    (28787, 0, 17, 5874.89, 5370.38, -95.9765, 100, 0, ''),
    (28787, 0, 18, 5872.09, 5363.6, -97.509, 100, 0, ''),
    (28787, 0, 19, 5865.12, 5357.97, -98.6039, 100, 0, ''),
    (28787, 0, 20, 5857.08, 5352.81, -98.9368, 100, 0, ''),
    (28787, 0, 21, 5849.2, 5344.6, -99.3542, 100, 0, ''),
    (28787, 0, 22, 5841.1, 5335.7, -100.475, 100, 0, ''),
    (28787, 0, 23, 5834.3, 5326.57, -99.1946, 100, 0, ''),
    (28787, 0, 24, 5826.35, 5317.33, -97.8503, 100, 0, ''),
    (28787, 0, 25, 5818.24, 5305.19, -97.4369, 100, 0, 'out of the dig');
INSERT IGNORE INTO waypoint_path (path_id, point, x, y, z, comment) VALUES
    (12268800, 1, 5801.79, 5296.65, -95.7529, 'Engineer Helice: home'),
    (12268800, 2, 5791.56, 5298.51, -96.165, 'Engineer Helice: home'),
    (12268800, 3, 5775.99, 5302.81, -98.4775, 'Engineer Helice: home'),
    (12268800, 4, 5758.46, 5306.96, -97.3685, 'Engineer Helice: home');
