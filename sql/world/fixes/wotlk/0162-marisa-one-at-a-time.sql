-- Marisa du'Paige is one of several places, as on 2.4.3 (group 19897): her first place was left out when the others came.
-- Safe to run twice.
INSERT IGNORE INTO spawn_group_spawn (spawn_group_id, spawn_id, slot_id)
SELECT 19897, 89574, -1 FROM spawn_group g JOIN creature_spawn s ON s.id = 89574 AND s.def_id = 599 WHERE g.id = 19897;
