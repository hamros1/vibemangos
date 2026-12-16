-- The quest spells of Dragonblight, Grizzly Hills, Zul'Drak, Sholazar, the Storm Peaks and Icecrown: the creatures whose
-- scenes the import left out (their rows of creature_ai_event are only what their scripts do now), two gossip options,
-- the bloated abominations' control spells, and Malmortis's walk through Voltarus.
START TRANSACTION;
UPDATE creature_def SET script_name = 'npc_wrath_guarded_relic' WHERE id IN (26678, 27840, 32327) AND script_name = '';
UPDATE creature_def SET script_name = 'npc_wrath_infinite_self' WHERE id IN (27899, 32331) AND script_name = '';
UPDATE creature_def SET script_name = 'npc_wrath_injured_legion_soldier' WHERE id = 27788 AND script_name = '';
UPDATE creature_def SET script_name = 'npc_wrath_jinarrak_caller' WHERE id IN (26902, 27200) AND script_name = '';
UPDATE creature_def SET script_name = 'npc_wrath_warlord_jinarrak' WHERE id = 27199 AND script_name = '';
UPDATE creature_def SET script_name = 'npc_wrath_nerubian_cocoon' WHERE id = 28413 AND script_name = '';
UPDATE creature_def SET script_name = 'npc_wrath_nass' WHERE id = 28521 AND script_name = '';
UPDATE creature_def SET script_name = 'npc_wrath_scourgewagon' WHERE id = 28778 AND script_name = '';
UPDATE creature_def SET script_name = 'npc_wrath_explosive_charges' WHERE id = 28780 AND script_name = '';
UPDATE creature_def SET script_name = 'npc_wrath_malmortis' WHERE id = 28948 AND script_name = '';
UPDATE creature_def SET script_name = 'npc_wrath_contacted_brann' WHERE id = 29579 AND script_name = '';
UPDATE creature_def SET script_name = 'npc_wrath_captured_rageclaw' WHERE id = 29686 AND script_name = '';
UPDATE creature_def SET script_name = 'npc_wrath_ocular' WHERE id = 29747 AND script_name = '';
UPDATE creature_def SET script_name = 'npc_wrath_freed_crusader' WHERE id = 30274 AND script_name = '';
UPDATE creature_def SET script_name = 'npc_wrath_image_of_shadow_cultist' WHERE id = 30835 AND script_name = '';
DELETE FROM creature_ai_event
WHERE creature_def_id IN (26678, 27840, 32327, 26902, 27200, 27199, 28413, 28521, 29686);

-- Samuel Clearbook's flight to Light's Breach (after 12770), as Makki Wintergale's; Stefan Vadu calls Nass back.
INSERT IGNORE INTO world_condition (id, type, value_1, value_2, comment) VALUES
    (1009700, 9, 12770, 2, 'TrinityCore 3.3.5'),
    (1009701, 9, 12630, 1, 'TrinityCore 3.3.5');
INSERT IGNORE INTO gossip_menu_option
    (menu_id, id, option_icon, option_text, option_broadcast_text_id, option_id, npc_flag, action_menu_id,
     action_script_id, condition_id) VALUES
    (9784, 1, 0, 'I wish to travel to Light''s Breach.', 29525, 1, 1, -1, 7000220, 1009700),
    (9709, 0, 0, 'I''ve lost Nass...', 28439, 1, 1, -1, 7000221, 1009701);
INSERT IGNORE INTO db_script (kind, id, step, command, data_long_1, comment) VALUES
    ('gossip', 7000220, 0, 15, 53311, 'Samuel Clearbook: flight to Light''s Breach'),
    ('gossip', 7000221, 0, 15, 51864, 'Stefan Vadu: Nass is called back');

-- Flatulate and Burst at the Seams, in Zul'Drak and in Icecrown (TrinityCore's creature_template_spell).
INSERT IGNORE INTO creature_def_spells (creature_def_id, set_id, spell_1, spell_2) VALUES
    (28843, 0, 52497, 52510),
    (31692, 0, 59564, 59576);

INSERT IGNORE INTO waypoint_path (path_id, point, x, y, z, comment) VALUES
    (123158401, 1, 6232.34, -1965.40, 484.78, 'TrinityCore waypoint_data'),
    (123158401, 2, 6218.66, -1962.03, 484.88, 'TrinityCore waypoint_data'),
    (123158409, 1, 6205.61, -1941.30, 484.92, 'TrinityCore waypoint_data'),
    (123158409, 2, 6191.62, -1930.00, 485.10, 'TrinityCore waypoint_data'),
    (123158409, 3, 6175.13, -1934.67, 484.87, 'TrinityCore waypoint_data'),
    (123158409, 4, 6156.75, -1953.03, 484.90, 'TrinityCore waypoint_data'),
    (123158417, 1, 6119.24, -1976.64, 484.91, 'TrinityCore waypoint_data'),
    (123158417, 2, 6093.95, -1990.44, 484.92, 'TrinityCore waypoint_data'),
    (123158417, 3, 6089.35, -2014.30, 484.88, 'TrinityCore waypoint_data'),
    (123158417, 4, 6113.09, -2041.11, 484.88, 'TrinityCore waypoint_data'),
    (123158417, 5, 6108.40, -2060.93, 484.78, 'TrinityCore waypoint_data'),
    (123158425, 1, 6136.76, -2078.63, 484.88, 'TrinityCore waypoint_data'),
    (123158425, 2, 6157.71, -2107.49, 485.12, 'TrinityCore waypoint_data'),
    (123158425, 3, 6156.68, -2122.84, 485.23, 'TrinityCore waypoint_data'),
    (123158425, 4, 6140.63, -2128.34, 485.36, 'TrinityCore waypoint_data'),
    (123158425, 5, 6118.48, -2123.08, 473.55, 'TrinityCore waypoint_data'),
    (123158425, 6, 6121.23, -2108.08, 473.56, 'TrinityCore waypoint_data'),
    (123158425, 7, 6127.82, -2108.13, 473.34, 'TrinityCore waypoint_data'),
    (123158425, 8, 6146.06, -2111.03, 461.31, 'TrinityCore waypoint_data'),
    (123158425, 9, 6157.00, -2110.61, 461.31, 'TrinityCore waypoint_data'),
    (123158425, 10, 6160.26, -2087.51, 461.30, 'TrinityCore waypoint_data'),
    (123158425, 11, 6148.68, -2072.78, 461.30, 'TrinityCore waypoint_data'),
    (123158433, 1, 6154.87, -2058.05, 461.30, 'TrinityCore waypoint_data'),
    (123158433, 2, 6144.38, -2045.00, 460.96, 'TrinityCore waypoint_data'),
    (123158433, 3, 6139.78, -2046.46, 461.31, 'TrinityCore waypoint_data'),
    (123158441, 1, 6161.38, -2028.98, 458.94, 'TrinityCore waypoint_data'),
    (123158441, 2, 6172.36, -2019.71, 455.12, 'TrinityCore waypoint_data');
COMMIT;
