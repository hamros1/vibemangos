-- Creatures doubled on one spot, and the Calls to Arms that ran two at a time.
--
-- TrinityCore's database has some creatures twice or more within half a yard, standing or walking the same path as one,
-- where CMaNGOS's has one or none of the kind: the owner saw them frozen on top of each other. One stays (as many as
-- CMaNGOS has), where nothing else tells them apart: no phase, event, formation or group that takes turns. Left as they
-- are: places where both databases have as many, wanderers, which walk apart, and the swarms of dungeons and raids.
-- Also of three Scarlets on one spot in the Western Plaguelands, whom CMaNGOS lacks, the Hunter stays. Demetria stood in
-- High General Abbendis at all times: 2.4.3's comes back, whom her spawn group lets in with her troopers for quest 6148.
CREATE TEMPORARY TABLE doubled (id int unsigned PRIMARY KEY, def_id int unsigned);
INSERT INTO doubled (id, def_id) VALUES
    (9202705, 25758), (9208107, 24120), (9214035, 26925), (9214036, 26925), (9218178, 31328), (9218504, 25700),
    (9219933, 29586), (9228879, 30136), (9228880, 30136), (9228881, 30136), (9228883, 30136), (9228885, 30136),
    (9228886, 30136), (9228887, 30136), (9228888, 30136), (9228889, 30136), (9229033, 30136), (9232542, 26359),
    (9233700, 31435), (9234566, 37707), (9237237, 32189), (9243170, 26933), (9244467, 23051), (9244469, 23051),
    (9252834, 13160), (9252839, 13160), (9252842, 13160), (9252844, 13160), (9252845, 13160), (9252851, 13160),
    (9252852, 13160), (9253591, 31015), (9253785, 16404), (9254633, 25419), (9254637, 25417), (9254638, 25417),
    (9202427, 1835), (9202428, 10605), (9202045, 12339);
DELETE d FROM doubled d LEFT JOIN creature_spawn s ON s.id = d.id AND s.def_id = d.def_id WHERE s.id IS NULL;
DELETE FROM creature_spawn_addon WHERE creature_spawn_id IN (SELECT id FROM doubled);
DELETE FROM creature_spawn_data WHERE creature_spawn_id IN (SELECT id FROM doubled);
DELETE FROM creature_spawn_waypoint WHERE creature_spawn_id IN (SELECT id FROM doubled);
DELETE FROM game_event_creature WHERE creature_spawn_id IN (SELECT id FROM doubled);
DELETE FROM creature_spawn WHERE id IN (SELECT id FROM doubled);
DROP TEMPORARY TABLE doubled;
INSERT IGNORE INTO creature_spawn (id, def_id, map, spawn_mask, x, y, z, orientation, respawn_min_seconds, respawn_max_seconds, wander_distance, movement_type, phase_mask) VALUES
    (112009, 12339, 0, 1, 1638.35, -5469.5, 98.6581, 1.2641, 180, 180, 0, 0, 1);

-- Seven barrels of Pupellyverbos Port in the Hinterlands lay twice on one spot, once in both reference databases.
DELETE FROM gameobject_spawn WHERE def_id = 2068 AND id IN (170176, 170191, 170194, 170198, 170201, 170207, 170208);

-- The battlegrounds' Calls to Arms: 2.4.3's four came every four weeks and TrinityCore's Strand of the Ancients and Isle of
-- Conquest every six, so that they fell together and the emissaries of two stood on one spot in every city. On 3.3.5a the
-- six take turns, one a week from Friday, in this order.
UPDATE game_event SET occurrence = 60480, length = 6240 WHERE id IN (18, 19, 20, 21, 2053, 2054);
DELETE FROM game_event_time WHERE game_event_id IN (18, 19, 20, 21, 2053, 2054);
INSERT INTO game_event_time (game_event_id, start_time, end_time) VALUES
    (2053, '2016-10-28 02:00:00', '2050-12-31 00:00:00'), -- Strand of the Ancients
    (2054, '2016-11-04 02:00:00', '2050-12-31 00:00:00'), -- Isle of Conquest
    (20, '2016-11-11 02:00:00', '2050-12-31 00:00:00'), -- Arathi Basin
    (21, '2016-11-18 02:00:00', '2050-12-31 00:00:00'), -- Eye of the Storm
    (18, '2016-11-25 02:00:00', '2050-12-31 00:00:00'), -- Alterac Valley
    (19, '2016-12-02 02:00:00', '2050-12-31 00:00:00'); -- Warsong Gulch
