-- The Ring of Valor (map 618) and the Dalaran Sewers' waterfall and spouts (dmangos.world.instances.wratharenas).
-- Places: TrinityCore's BattlegroundRV.cpp and BattlegroundDS.cpp, the pillars' checked with TransportAnimation.dbc;
-- start locations: WorldSafeLocs.dbc.
START TRANSACTION;
REPLACE INTO battleground (id, min_players_per_team, max_players_per_team, min_level, max_level,
    alliance_start_location, horde_start_location) VALUES (11, 0, 2, 10, 80, 1364, 1365);
-- (the sewers' two were missing as well: nobody could be brought in)
REPLACE INTO safe_location (id, map, x, y, z, orientation, name) VALUES
    (1362, 617, 1218.01, 764.795, 14.7297, 0, 'Dalaran Sewers - Gold Team'),
    (1363, 617, 1361.76, 817.337, 14.8449, 3.14159, 'Dalaran Sewers - Green Team'),
    (1364, 618, 763.562, -273.999, 3.55343, 0, 'The Ring of Valor - Gold Team'),
    (1365, 618, 763.934, -295.01, 3.5588, 0, 'The Ring of Valor - Green Team');
-- The sewers' gates stood askew: half a turn for the one, none for the other.
UPDATE gameobject_spawn SET orientation = 3.14159, rotation_2 = 1, rotation_3 = 0 WHERE id = 9247530;
UPDATE gameobject_spawn SET orientation = 0, rotation_2 = 0, rotation_3 = 1 WHERE id = 9247531;
DELETE FROM gameobject_spawn_battleground WHERE gameobject_spawn_id BETWEEN 9374400 AND 9374421;
DELETE FROM gameobject_spawn WHERE id BETWEEN 9374400 AND 9374421;
INSERT INTO gameobject_spawn (id, def_id, map, x, y, z, orientation, rotation_0, rotation_1, rotation_2, rotation_3,
    respawn_min_seconds, respawn_max_seconds) VALUES
    (9374400, 194582, 618, 763.5364, -294.5358, 0.505383, 3.14159, 0, 0, 1, 0, 86400, 86400),
    (9374401, 194586, 618, 763.5063, -273.8734, 0.505383, 0, 0, 0, 0, 1, 86400, 86400),
    (9374402, 184663, 618, 735.5518, -284.7947, 28.27668, 0.034906, 0, 0, 0.0174521, 0.999848, 150, 150),
    (9374403, 184664, 618, 791.2245, -284.7945, 28.27668, 2.60053, 0, 0, 0.96363, 0.267241, 150, 150),
    (9374404, 192704, 618, 743.5435, -283.7995, 28.28665, 3.14159, 0, 0, 1, 0, 86400, 86400),
    (9374405, 192705, 618, 782.9718, -283.7995, 28.28665, 3.14159, 0, 0, 1, 0, 86400, 86400),
    (9374406, 192388, 618, 743.7111, -284.0996, 27.54259, 3.14159, 0, 0, 1, 0, 86400, 86400),
    (9374407, 192387, 618, 783.2213, -284.1334, 27.53569, 0, 0, 0, 0, 1, 86400, 86400),
    (9374408, 192393, 618, 763.6646, -261.873, 26.68659, 0, 0, 0, 0, 1, 86400, 86400),
    (9374409, 192394, 618, 763.579, -306.1461, 26.66522, 3.14159, 0, 0, 1, 0, 86400, 86400),
    (9374410, 192389, 618, 700.7223, -283.9907, 39.51758, 3.14159, 0, 0, 1, 0, 86400, 86400),
    (9374411, 192390, 618, 826.3038, -283.9964, 39.51758, 0, 0, 0, 0, 1, 86400, 86400),
    (9374412, 194583, 618, 763.6324, -306.1624, 25.9095, 3.14159, 0, 0, 1, 0, 86400, 86400),
    (9374413, 194584, 618, 723.6443, -284.4933, 24.64852, 3.14159, 0, 0, 1, 0, 86400, 86400),
    (9374414, 194585, 618, 763.6111, -261.8567, 25.9095, 0, 0, 0, 0, 1, 86400, 86400),
    (9374415, 194587, 618, 802.2116, -284.4933, 24.64852, 0, 0, 0, 0, 1, 86400, 86400),
    (9374416, 194580, 618, 763.6324, -306.1624, 30.63966, 3.14159, 0, 0, 1, 0, 86400, 86400),
    (9374417, 194579, 618, 723.6443, -284.4933, 32.38271, 0, 0, 0, 0, 1, 86400, 86400),
    (9374418, 194581, 618, 763.6111, -261.8567, 30.63966, 0, 0, 0, 0, 1, 86400, 86400),
    (9374419, 194578, 618, 802.2116, -284.4933, 32.38271, 3.14159, 0, 0, 1, 0, 86400, 86400),
    (9374420, 194395, 617, 1291.56, 790.837, 7.1, 3.14238, 0, 0, 0.694215, -0.719768, 86400, 86400),
    (9374421, 191877, 617, 1291.56, 790.837, 7.1, 3.14238, 0, 0, 0.694215, -0.719768, 86400, 86400);
INSERT INTO gameobject_spawn_battleground (gameobject_spawn_id, event_1, event_2) VALUES
    (9374402, 253, 0), (9374403, 253, 0);
DELETE FROM creature_spawn WHERE id BETWEEN 9374400 AND 9374402;
INSERT INTO creature_spawn (id, def_id, map, x, y, z, orientation, respawn_min_seconds, respawn_max_seconds,
    wander_distance) VALUES
    (9374400, 28567, 617, 1292.587, 790.2205, 7.19796, 3.05433, 60, 60, 0),
    (9374401, 28567, 617, 1369.977, 817.2882, 16.08718, 3.10669, 60, 60, 0),
    (9374402, 28567, 617, 1212.833, 765.3871, 16.09484, 0, 60, 60, 0);
COMMIT;
