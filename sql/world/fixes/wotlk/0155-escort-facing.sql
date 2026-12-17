-- No facing (100) on the points where an escorted creature only passes or waits: the zero there is what a migration gave
-- every older row, and turned the creature to the north at each stop (CMaNGOS classic 5c0c76f, with sniffs of escorts that
-- stop without turning). The waiting points whose zero was written on purpose, or may have been, keep it.
--
-- The server must read 100 as "no facing" wherever it loads script_waypoint, the escorts' own paths included.
UPDATE script_waypoint SET orientation = 100
WHERE orientation = 0
    AND (wait_ms = 0 OR creature_def_id NOT IN (12818, 17225, 23340, 23342, 23344, 23345, 23346, 23348, 23383, 23543))
    AND NOT (creature_def_id = 5391 AND point = 23)
    AND NOT (creature_def_id = 11832 AND point IN (18, 19))
    AND NOT (creature_def_id = 12126 AND point IN (3, 4));
