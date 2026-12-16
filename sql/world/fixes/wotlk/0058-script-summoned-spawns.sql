-- Creatures of the older maps that only a script brings into the world: TrinityCore keeps them in spawn groups it spawns
-- by hand (`spawn_group_template.groupFlags` 4, with no `instance_spawn_groups` row for a boss not yet started), and the
-- import took them as permanent placements. The scripts of these maps (and the 2.4.3 world database, which has none of
-- them) summon their own: Majordomo, his guards and Ragnaros; General Andorov and his Kaldorei; the opera's actors;
-- Hex Lord Malacrass's adds and the Lurker's naga; Lord Victor Nefarius at Vaelastrasz's throne; and others.
CREATE TEMPORARY TABLE summoned_spawn (id int unsigned PRIMARY KEY)
SELECT id FROM creature_spawn WHERE id BETWEEN 9000000 AND 9999999 AND (
       (map = 70 AND def_id = 7228) OR (map = 230 AND def_id IN (9537, 9541)) OR (map = 269 AND def_id = 17023) OR (map = 329 AND def_id = 10808)
    OR (map = 409 AND def_id IN (11502, 11663, 11664, 12018)) OR (map = 469 AND def_id = 10162)
    OR (map = 509 AND def_id IN (15471, 15473))
    OR (map = 530 AND def_id IN (19556, 19592, 19594, 19604, 23435, 23440))
    OR (map = 532 AND def_id IN (17521, 17533, 17534, 17535, 17543, 17546, 17547, 17603, 18168, 18412, 19525))
    OR (map = 540 AND def_id = 17288)
    OR (map = 548 AND def_id IN (21865, 21873))
    OR (map = 568 AND def_id IN (24239, 24240, 24241, 24242, 24243, 24244, 24245, 24246, 24247, 24858)));
DELETE a FROM creature_spawn_addon a JOIN summoned_spawn s ON s.id = a.creature_spawn_id;
DELETE w FROM creature_spawn_waypoint w JOIN summoned_spawn s ON s.id = w.creature_spawn_id;
DELETE c FROM creature_spawn c JOIN summoned_spawn s ON s.id = c.id;
DROP TEMPORARY TABLE summoned_spawn;
