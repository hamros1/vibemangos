-- Quests of the old world, Outland and Northrend whose spells and creatures are scripts now: the Scarlet Onslaught's
-- four denouncers (their rows of creature_ai_event are only what the script does), the crashed zeppelin's power cores
-- in Dustwallow Marsh, the totem that closes Frostfloe Deep's rifts, Illidan before the Frozen Throne,
-- King Jokkum and his way to the Temple of Storms.
START TRANSACTION;
UPDATE creature_def SET script_name = 'npc_wrath_denouncer'
WHERE id IN (27234, 27235, 27236, 27237) AND script_name = '';
UPDATE creature_def SET script_name = 'npc_wrath_zeppelin_power_core' WHERE id = 23832 AND script_name = '';
DELETE FROM creature_ai_event WHERE creature_def_id IN (27234, 27235, 27236, 27237);
UPDATE creature_def SET script_name = 'npc_wrath_chieftains_totem' WHERE id = 30444 AND script_name = '';

-- The Hunter and the Prince (13361, 13400): each Bloodstained Stone's spell (60602, 61622, 61625) raises an event that
-- brings Illidan (TrinityCore's event_scripts).
UPDATE creature_def SET script_name = 'npc_wrath_illidan_at_icecrown' WHERE id = 32588 AND script_name = '';
DELETE FROM db_script WHERE kind = 'event' AND id IN (20722, 20723, 20724);
INSERT INTO db_script (kind, id, step, delay, command, data_long_1, data_long_2, x, y, z, orientation, comment) VALUES
    ('event', 20722, 0, 0, 10, 32588, 300000, 6375.92, 2425.14, 478.028, 5.19148, 'Arthas 1: Illidan Stormrage'),
    ('event', 20723, 0, 0, 10, 32588, 300000, 6349.71, 2318.62, 474.662, 0.875729, 'Arthas 2: Illidan Stormrage'),
    ('event', 20724, 0, 0, 10, 32588, 300000, 6327.51, 2355.49, 477.541, 5.89921, 'Arthas 3: Illidan Stormrage');

-- Krolmir, Hammer of Storms (13010): King Jokkum's way to the Temple of Storms, and the first steps home.
UPDATE creature_def SET script_name = 'npc_wrath_king_jokkum' WHERE id = 30331 AND script_name = '';
INSERT IGNORE INTO waypoint_path (path_id, point, x, y, z, comment) VALUES
    (123033101, 1, 7357.09, -2865.4, 803.501, 'TrinityCore waypoint_data'),
    (123033101, 2, 7355.18, -2904.32, 821.008, 'TrinityCore waypoint_data'),
    (123033101, 3, 7355.47, -2946.65, 833.092, 'TrinityCore waypoint_data'),
    (123033101, 4, 7358.79, -2974.21, 845.018, 'TrinityCore waypoint_data'),
    (123033101, 5, 7360.87, -2994.78, 845.989, 'TrinityCore waypoint_data'),
    (123033101, 6, 7378.76, -3035.89, 840.6, 'TrinityCore waypoint_data'),
    (123033101, 7, 7411.66, -3072.21, 837.577, 'TrinityCore waypoint_data'),
    (123033101, 8, 7454, -3088.7, 837.577, 'TrinityCore waypoint_data'),
    (123033101, 9, 7496.08, -3113.92, 837.583, 'TrinityCore waypoint_data'),
    (123033101, 10, 7536.84, -3136.49, 837.581, 'TrinityCore waypoint_data'),
    (123033101, 11, 7564.74, -3145.14, 844.831, 'TrinityCore waypoint_data'),
    (123033101, 12, 7604.36, -3171.26, 850.887, 'TrinityCore waypoint_data'),
    (123033101, 13, 7635.47, -3207.21, 857.19, 'TrinityCore waypoint_data'),
    (123033101, 14, 7657.86, -3219.26, 863.19, 'TrinityCore waypoint_data'),
    (123033101, 15, 7685.42, -3218.98, 867.141, 'TrinityCore waypoint_data'),
    (123033101, 16, 7706.54, -3219.74, 864.333, 'TrinityCore waypoint_data'),
    (123033101, 17, 7747.33, -3226.99, 862.458, 'TrinityCore waypoint_data'),
    (123033101, 18, 7796.66, -3221.78, 860.646, 'TrinityCore waypoint_data'),
    (123033101, 19, 7827.6, -3229.27, 856.415, 'TrinityCore waypoint_data'),
    (123033101, 20, 7846.17, -3253.24, 852.128, 'TrinityCore waypoint_data'),
    (123033101, 21, 7849.41, -3270.86, 854.538, 'TrinityCore waypoint_data'),
    (123033101, 22, 7853.12, -3268.03, 853.5, 'TrinityCore waypoint_data'),
    (123033102, 1, 7837.09, -3235.54, 853.878, 'TrinityCore waypoint_data'),
    (123033102, 2, 7828.62, -3230.38, 855.915, 'TrinityCore waypoint_data'),
    (123033102, 3, 7793.78, -3219.74, 861.146, 'TrinityCore waypoint_data'),
    (123033102, 4, 7765.22, -3225.37, 864.083, 'TrinityCore waypoint_data'),
    (123033102, 5, 7736.73, -3226.5, 861.458, 'TrinityCore waypoint_data');

-- Grand Theft Palomino (12680): the stolen horse is delivered to Salanar.
INSERT IGNORE INTO spell_script_target (spell_id, type, target_id) VALUES (52264, 1, 28653);

-- What a standing with one of Northrend's factions does to the others' (Faction.dbc's parent factors; TrinityCore's
-- reputation_spillover_template): the Alliance Vanguard's and the Horde Expedition's, the Frenzyheart and the Oracles.
INSERT IGNORE INTO reputation_spillover (faction, faction_1, rate_1, rank_1, faction_2, rate_2, rank_2,
    faction_3, rate_3, rank_3, faction_4, rate_4, rank_4) VALUES
    (1050, 1037, 0.5, 7, 1068, 0.5, 7, 1094, 0.5, 7, 1126, 0.5, 7),
    (1064, 1052, 0.5, 7, 1067, 0.5, 7, 1085, 0.5, 7, 1124, 0.5, 7),
    (1067, 1052, 0.5, 7, 1064, 0.5, 7, 1085, 0.5, 7, 1124, 0.5, 7),
    (1068, 1037, 0.5, 7, 1050, 0.5, 7, 1094, 0.5, 7, 1126, 0.5, 7),
    (1085, 1052, 0.5, 7, 1064, 0.5, 7, 1067, 0.5, 7, 1124, 0.5, 7),
    (1094, 1037, 0.5, 7, 1050, 0.5, 7, 1068, 0.5, 7, 1126, 0.5, 7),
    (1104, 1105, -2.2, 7, 0, 0, 0, 0, 0, 0, 0, 0, 0),
    (1105, 1104, -2.2, 7, 0, 0, 0, 0, 0, 0, 0, 0, 0),
    (1124, 1052, 0.5, 7, 1064, 0.5, 7, 1067, 0.5, 7, 1085, 0.5, 7),
    (1126, 1037, 0.5, 7, 1050, 0.5, 7, 1068, 0.5, 7, 1094, 0.5, 7);
COMMIT;
