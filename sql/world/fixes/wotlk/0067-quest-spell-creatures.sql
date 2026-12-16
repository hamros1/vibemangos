-- The quest chains of Borean Tundra and Howling Fjord whose steps were TrinityCore's timed lists or spell scripts,
-- which the import could not bring: the script names of their creatures, the flight of Amber Ledge's mages, the
-- mindless abomination's two abilities, and how two lines are spoken.
START TRANSACTION;
UPDATE creature_def SET script_name = 'npc_wrath_arcane_prisoner' WHERE id IN (25318, 25320) AND script_name = '';
UPDATE creature_def SET script_name = 'npc_wrath_beryl_sorcerer' WHERE id = 25316 AND script_name = '';
UPDATE creature_def SET script_name = 'npc_wrath_captured_beryl_sorcerer' WHERE id = 25474 AND script_name = '';
UPDATE creature_def SET script_name = 'npc_wrath_imprisoned_beryl_sorcerer' WHERE id = 25478 AND script_name = '';
UPDATE creature_def SET script_name = 'npc_wrath_warmage_anzim' WHERE id = 25356 AND script_name = '';
UPDATE creature_def SET script_name = 'npc_wrath_amber_ledge_mage'
WHERE id IN (25727, 25732, 25733, 27888) AND script_name = '';
UPDATE creature_def SET script_name = 'npc_wrath_evanor_prison_guard' WHERE id = 25724 AND script_name = '';
UPDATE creature_def SET script_name = 'npc_wrath_evanor_prison' WHERE id = 24771 AND script_name = '';
UPDATE creature_def SET script_name = 'npc_wrath_freed_archmage_evanor' WHERE id = 25784 AND script_name = '';
UPDATE creature_def SET script_name = 'npc_wrath_nexus_drake_hatchling' WHERE id = 26127 AND script_name = '';
UPDATE creature_def SET script_name = 'npc_wrath_raelorasz' WHERE id = 26117 AND script_name = '';
UPDATE creature_def SET script_name = 'npc_wrath_signal_fire' WHERE id = 33087 AND script_name = '';
UPDATE creature_def SET script_name = 'npc_wrath_keristrasza_trap' WHERE id = 26237 AND script_name = '';
UPDATE creature_def SET script_name = 'npc_wrath_corpse_of_saragosa' WHERE id = 26299 AND script_name = '';
UPDATE creature_def SET script_name = 'npc_wrath_coldarra_malygos' WHERE id = 29655 AND script_name = '';
UPDATE creature_def SET script_name = 'npc_wrath_fizzcrank_survivor' WHERE id = 25773 AND script_name = '';
UPDATE creature_def SET script_name = 'npc_wrath_infected_kodo' WHERE id = 25596 AND script_name = '';
UPDATE creature_def SET script_name = 'npc_wrath_alliance_deserter' WHERE id = 25761 AND script_name = '';
UPDATE creature_def SET script_name = 'npc_wrath_valiance_keep_officer' WHERE id = 25759 AND script_name = '';
UPDATE creature_def SET script_name = 'npc_wrath_westguard_cannon_mark' WHERE id IN (23957, 23972) AND script_name = '';
UPDATE creature_def SET script_name = 'npc_wrath_skorn_tower'
WHERE id IN (24087, 24092, 24093, 24094) AND script_name = '';
UPDATE creature_def SET script_name = 'npc_wrath_mindless_abomination' WHERE id = 23575 AND script_name = '';
UPDATE creature_def SET script_name = 'npc_wrath_riven_widow_cocoon' WHERE id = 24210 AND script_name = '';
UPDATE creature_def SET script_name = 'npc_wrath_freed_rivenwood_captive' WHERE id = 24211 AND script_name = '';
UPDATE creature_def SET script_name = 'npc_wrath_scourging_crystal' WHERE id = 24464 AND script_name = '';
UPDATE creature_def SET script_name = 'npc_wrath_inner_turmoil' WHERE id = 27959 AND script_name = '';
UPDATE creature_def SET script_name = 'npc_wrath_attracted_reef_bull' WHERE id = 24804 AND script_name = '';
UPDATE creature_def SET script_name = 'npc_wrath_reef_cow' WHERE id = 24797 AND script_name = '';

INSERT IGNORE INTO area_trigger_script (area_trigger_id, script_name) VALUES (4914, 'at_wrath_transitus_shield');
INSERT IGNORE INTO event_script (event_id, script_name) VALUES
    (15826, 'event_wrath_new_agamand_laboratory'),
    (16128, 'event_wrath_new_agamand_laboratory'),
    (16133, 'event_wrath_new_agamand_laboratory');

-- A scripted creature runs no EventAI: the scripts do what these creatures' imported events did.
DELETE FROM creature_ai_event WHERE creature_def_id IN (23957, 23972, 24210, 24464, 24797, 25316, 25724, 25761, 25784,
    26127, 26237, 26299, 27959, 29655);

-- The Re-Cursive injection's and the soulcatcher's scripts give the credit and take the dead mechagnome.
DELETE FROM creature_ai_event WHERE creature_def_id = 25814 AND event_type = 8 AND event_param_1 IN (45980, 46485);

-- Plagued Blood Explosion and Thunderclap, on the bar of the player who steers the abomination.
INSERT IGNORE INTO creature_def_spells (creature_def_id, set_id, spell_1, spell_2) VALUES (23575, 0, 42166, 61359);

-- "The reef cow and her new bull find true love." is an emote; Keristrasza's "MALYGOS!!" a yell.
UPDATE broadcast_text SET chat_type_id = 2 WHERE id = 23859;
UPDATE broadcast_text SET chat_type_id = 1 WHERE id = 25475;

-- Keristrasza waits at her path's fourth point while she speaks.
UPDATE waypoint_path SET wait_ms = 20000 WHERE path_id = 100209897 AND point = 4;

-- The mages' flights from Amber Ledge to Evanor's prison and away.
DELETE FROM waypoint_path WHERE path_id IN (200205817, 200205857, 200205865, 200223105);
INSERT INTO waypoint_path (path_id, point, x, y, z, wait_ms, gait, comment) VALUES
    (200205817,1,3432.61,5915.46,147.47,0,3,'TrinityCore waypoint_data'),
    (200205817,2,3422.99,5912.33,149.603,0,3,'TrinityCore waypoint_data'),
    (200205817,3,3410.06,5909.57,152.029,0,3,'TrinityCore waypoint_data'),
    (200205817,4,3393.33,5909.92,156.363,0,3,'TrinityCore waypoint_data'),
    (200205817,5,3367.25,5916.66,161.724,0,3,'TrinityCore waypoint_data'),
    (200205817,6,3340.2,5924.88,164.696,0,3,'TrinityCore waypoint_data'),
    (200205817,7,3313.73,5936.97,164.724,0,3,'TrinityCore waypoint_data'),
    (200205817,8,3274.56,5960.16,163.113,0,3,'TrinityCore waypoint_data'),
    (200205817,9,3248.38,5984.67,155.391,0,3,'TrinityCore waypoint_data'),
    (200205817,10,3222.8,6007.35,146.03,0,3,'TrinityCore waypoint_data'),
    (200205817,11,3190.1,6031.66,134.919,0,3,'TrinityCore waypoint_data'),
    (200205817,12,3165.83,6043.71,131.446,0,3,'TrinityCore waypoint_data'),
    (200205817,13,3145.8,6060.32,131.446,0,3,'TrinityCore waypoint_data'),
    (200205817,14,3138.76,6079.49,131.446,0,3,'TrinityCore waypoint_data'),
    (200205817,15,3156.85,6108.72,131.446,0,3,'TrinityCore waypoint_data'),
    (200205817,16,3183.6,6109.25,126.835,15000,3,'TrinityCore waypoint_data'),
    (200205817,17,3191.07,6104.51,132.862,0,3,'TrinityCore waypoint_data'),
    (200205817,18,3195.64,6102.67,147.557,13000,3,'TrinityCore waypoint_data'),
    (200205817,19,3178.98,6067.51,141.884,0,3,'TrinityCore waypoint_data'),
    (200205817,20,3203.03,6040.62,207.3,0,3,'TrinityCore waypoint_data'),
    (200205817,21,3222.44,6012.92,253.578,0,3,'TrinityCore waypoint_data'),
    (200205817,22,3240.03,5986.94,289.55,0,3,'TrinityCore waypoint_data'),
    (200205857,1,3442.42,5890.59,151.803,0,3,'TrinityCore waypoint_data'),
    (200205857,2,3428.3,5898.26,152.029,0,3,'TrinityCore waypoint_data'),
    (200205857,3,3404.95,5908.63,156.363,0,3,'TrinityCore waypoint_data'),
    (200205857,4,3367.25,5916.66,161.724,0,3,'TrinityCore waypoint_data'),
    (200205857,5,3340.2,5924.88,164.696,0,3,'TrinityCore waypoint_data'),
    (200205857,6,3313.73,5936.97,164.724,0,3,'TrinityCore waypoint_data'),
    (200205857,7,3274.56,5960.16,163.113,0,3,'TrinityCore waypoint_data'),
    (200205857,8,3248.53,5977.78,155.391,0,3,'TrinityCore waypoint_data'),
    (200205857,9,3245.32,6007.74,146.03,0,3,'TrinityCore waypoint_data'),
    (200205857,10,3260.13,6034.22,131.446,0,3,'TrinityCore waypoint_data'),
    (200205857,11,3256.62,6055.67,131.446,0,3,'TrinityCore waypoint_data'),
    (200205857,12,3247.43,6068.3,130.335,0,3,'TrinityCore waypoint_data'),
    (200205857,13,3232.08,6079.07,124.502,15000,3,'TrinityCore waypoint_data'),
    (200205857,14,3231.55,6079.43,132.862,0,3,'TrinityCore waypoint_data'),
    (200205857,15,3224.75,6083.04,147.557,14000,3,'TrinityCore waypoint_data'),
    (200205857,16,3230.07,6064.6,141.884,0,3,'TrinityCore waypoint_data'),
    (200205857,17,3235.99,6025.28,235.911,0,3,'TrinityCore waypoint_data'),
    (200205857,18,3250.07,6003.68,299.328,0,3,'TrinityCore waypoint_data'),
    (200205857,19,3277.55,5971.3,338.189,0,3,'TrinityCore waypoint_data'),
    (200205865,1,3423.05,5891.15,151.803,0,3,'TrinityCore waypoint_data'),
    (200205865,2,3414.58,5894.09,149.603,0,3,'TrinityCore waypoint_data'),
    (200205865,3,3399.28,5899.85,152.029,0,3,'TrinityCore waypoint_data'),
    (200205865,4,3383.56,5907.46,156.363,0,3,'TrinityCore waypoint_data'),
    (200205865,5,3363.46,5915.89,161.724,0,3,'TrinityCore waypoint_data'),
    (200205865,6,3340.2,5924.88,164.696,0,3,'TrinityCore waypoint_data'),
    (200205865,7,3313.73,5936.97,164.724,0,3,'TrinityCore waypoint_data'),
    (200205865,8,3274.56,5960.16,163.113,0,3,'TrinityCore waypoint_data'),
    (200205865,9,3248.38,5984.67,155.391,0,3,'TrinityCore waypoint_data'),
    (200205865,10,3242.21,6019.48,146.03,0,3,'TrinityCore waypoint_data'),
    (200205865,11,3258.15,6062.04,137.252,0,3,'TrinityCore waypoint_data'),
    (200205865,12,3268.79,6084.86,131.446,0,3,'TrinityCore waypoint_data'),
    (200205865,13,3266.57,6115.48,131.446,0,3,'TrinityCore waypoint_data'),
    (200205865,14,3249.32,6131.72,131.446,0,3,'TrinityCore waypoint_data'),
    (200205865,15,3230.53,6123.68,128.863,0,3,'TrinityCore waypoint_data'),
    (200205865,16,3225.49,6115.81,127.03,15000,3,'TrinityCore waypoint_data'),
    (200205865,17,3225.81,6111.04,143.612,0,3,'TrinityCore waypoint_data'),
    (200205865,18,3224.34,6105.71,146.779,13000,3,'TrinityCore waypoint_data'),
    (200205865,19,3244.68,6099.24,133.106,0,3,'TrinityCore waypoint_data'),
    (200205865,20,3247.66,6067.44,179.467,0,3,'TrinityCore waypoint_data'),
    (200205865,21,3245.79,6032.93,214.772,0,3,'TrinityCore waypoint_data'),
    (200205865,22,3259.21,5997.7,236.606,0,3,'TrinityCore waypoint_data'),
    (200223105,1,3455.62,5893.7,147.47,0,3,'TrinityCore waypoint_data'),
    (200223105,2,3444.92,5897.17,149.603,0,3,'TrinityCore waypoint_data'),
    (200223105,3,3429.86,5901.56,152.029,0,3,'TrinityCore waypoint_data'),
    (200223105,4,3404.95,5908.63,156.363,0,3,'TrinityCore waypoint_data'),
    (200223105,5,3367.25,5916.66,161.724,0,3,'TrinityCore waypoint_data'),
    (200223105,6,3340.2,5924.88,164.696,0,3,'TrinityCore waypoint_data'),
    (200223105,7,3313.73,5936.97,164.724,0,3,'TrinityCore waypoint_data'),
    (200223105,8,3274.56,5960.16,163.113,0,3,'TrinityCore waypoint_data'),
    (200223105,9,3248.38,5984.67,155.391,0,3,'TrinityCore waypoint_data'),
    (200223105,10,3220.33,6007.32,146.03,0,3,'TrinityCore waypoint_data'),
    (200223105,11,3200.06,6032.29,137.252,0,3,'TrinityCore waypoint_data'),
    (200223105,12,3199.99,6061.96,123.28,7000,3,'TrinityCore waypoint_data'),
    (200223105,13,3200.09,6071.21,141.779,0,3,'TrinityCore waypoint_data'),
    (200223105,14,3200.99,6074.9,144.974,13000,3,'TrinityCore waypoint_data'),
    (200223105,15,3209.14,6061.52,141.884,0,3,'TrinityCore waypoint_data'),
    (200223105,16,3222.46,6044.58,176.494,0,3,'TrinityCore waypoint_data'),
    (200223105,17,3235.99,6025.28,198.772,0,3,'TrinityCore waypoint_data');
COMMIT;
