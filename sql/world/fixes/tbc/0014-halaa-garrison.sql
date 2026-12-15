-- Use the imported Halaa event's placements as persistent spawn identities for each occupation.
INSERT INTO creature_spawn (id, def_id, map, spawn_mask, x, y, z, orientation)
SELECT 1100000 + IF(id = 11504, 0, 20)
       + ROW_NUMBER() OVER (PARTITION BY id ORDER BY data_long_1 NOT IN (18192, 18256), step) - 1,
       data_long_1, 530, 1, x, y, z, orientation
FROM db_script
WHERE kind = 'event' AND id IN (11503, 11504) AND command = 10
ON DUPLICATE KEY UPDATE def_id = VALUES(def_id), map = VALUES(map), x = VALUES(x), y = VALUES(y),
                        z = VALUES(z), orientation = VALUES(orientation);
