-- The Toxic Spore Bats of Lady Vashj's third phase fly their entry's paths (creature_def_waypoint 4-6 in, then 1-3 at
-- random, again and again: CMaNGOS-tbc's boss_lady_vashj steers them from her script); here the bat's own script does.
UPDATE creature_def SET script_name = 'npc_toxic_sporebat' WHERE id = 22140 AND script_name = '';
