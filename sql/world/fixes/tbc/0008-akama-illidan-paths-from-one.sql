-- Akama's (Illidan's) six paths have their points from 0, which the path loader drops as broken: from 1, as
-- every other path (and CMaNGOS-tbc's script counts them).
UPDATE creature_def_waypoint SET point = point + 1
WHERE creature_def_id = 23089
  AND path_id IN (SELECT path_id FROM (SELECT path_id, MIN(point) AS low FROM creature_def_waypoint
                                       WHERE creature_def_id = 23089 GROUP BY path_id) AS paths WHERE low = 0)
ORDER BY point DESC;
