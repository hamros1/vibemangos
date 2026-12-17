-- Omgorn the Lost stands in one of three places of Tanaris and, in the third, walks a round, as our 2.4.3 table has it (and
-- AzerothCore 07d4933f for the round); here he stood still in the first.
INSERT IGNORE INTO creature_spawn
    (id, def_id, map, spawn_mask, x, y, z, orientation, respawn_min_seconds, respawn_max_seconds, wander_distance,
    movement_type, phase_mask)
VALUES
    (51860, 8201, 1, 1, -8818.58, -3350.17, 9.52449, 0, 43200, 86400, 5, 1, 1),
    (51861, 8201, 1, 1, -9270.854, -3112.2527, 10.597342, 0.643306, 43200, 86400, 0, 4, 1);
UPDATE creature_spawn SET movement_type = 1, wander_distance = 5 WHERE id = 51831 AND def_id = 8201;
INSERT IGNORE INTO creature_spawn_waypoint (creature_spawn_id, point, x, y, z) VALUES
    (51861, 1, -9136.7, -2982.96, 36.8454),
    (51861, 2, -9147.61, -2962.41, 32.9494),
    (51861, 3, -9172.85, -2945.13, 25.6842),
    (51861, 4, -9199.34, -2921.44, 18.3036),
    (51861, 5, -9232.22, -2911.11, 13.82),
    (51861, 6, -9250.17, -2911.07, 14.972),
    (51861, 7, -9283.3, -2912.44, 12.6312),
    (51861, 8, -9299.36, -2939.84, 9.01022),
    (51861, 9, -9304.35, -2973.57, 9.03656),
    (51861, 10, -9293.73, -3007.95, 10.964),
    (51861, 11, -9257.04, -3016.96, 16.2497),
    (51861, 12, -9235.92, -3023.03, 16.4309),
    (51861, 13, -9231.12, -3041.11, 17.6586),
    (51861, 14, -9213.73, -3061.3, 21.5621),
    (51861, 15, -9195.13, -3079.36, 27.1697),
    (51861, 16, -9205.27, -3112.3, 25.2764),
    (51861, 17, -9243.71, -3122.07, 17.2772),
    (51861, 18, -9270.85, -3112.25, 10.5973),
    (51861, 19, -9293.64, -3087.38, 10.4719),
    (51861, 20, -9299.7, -3050.25, 10.363);
INSERT IGNORE INTO spawn_group (id, type, max_count, name) VALUES (19025, 0, 1, 'Tanaris - Omgorn the Lost (8201)');
INSERT IGNORE INTO spawn_group_spawn (spawn_group_id, spawn_id, slot_id) VALUES
    (19025, 51831, -1),
    (19025, 51860, -1),
    (19025, 51861, -1);
