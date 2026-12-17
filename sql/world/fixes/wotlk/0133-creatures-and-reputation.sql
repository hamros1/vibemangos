-- Creatures of 3.3.5a: speed, immunities, call for help, reputation, and a few places. Safe to run twice.

-- Ashenvale Outrunners went at half speed (1.12 and 2.4.3 have these).
UPDATE creature_def SET speed_walk = 1, speed_run = 1.142857 WHERE id = 12856;

-- The slow slimes of Naxxramas, whose 25-man forms ran like anyone (Embalming Slimes in both sizes; 1.12 has the slow
-- speeds), and the Risen Zombies of the heroic Culling of Stratholme, as slow as the normal ones.
UPDATE creature_def SET speed_run = 0.285714 WHERE id = 29575;
UPDATE creature_def SET speed_run = 0.428571 WHERE id IN (16024, 29355);
UPDATE creature_def SET speed_run = 0.571429 WHERE id = 31208;

-- Elite demons that could be feared, banished and enslaved, and the soldiers on the Stair of Destiny: what our 2.4.3 data
-- has for them.
UPDATE creature_def SET mechanic_immune_mask = 46284631 WHERE id IN (22281, 23353, 23354, 23355);
UPDATE creature_def SET mechanic_immune_mask = 8533587 WHERE id IN (18944, 19005);
UPDATE creature_def SET mechanic_immune_mask = 42090323 WHERE id = 18946;

-- Tempest-Forge Patrollers call their fellows from 15 yards (a capture on film of TBC Anniversary; upstream only).
UPDATE creature_def SET call_for_help = 15 WHERE id = 19166;

-- Auriaya's Feral Defenders hit for what a raid boss does (AzerothCore's measured
-- modifiers, 2.6 for 13 and 5.2 for 25; upstream only; see 0123).
UPDATE creature_def SET min_melee_damage = 897.6, max_melee_damage = 1242.8, melee_attack_power = 161 WHERE id = 34035;
UPDATE creature_def SET min_melee_damage = 2415.7, max_melee_damage = 3336.5, melee_attack_power = 167 WHERE id = 34171;

-- Reputation for kills in the dungeons of level 80, which a worn tabard turns to its own faction ("level 80 dungeons", the
-- tabards' tooltips; LFGDungeons.dbc has Utgarde Pinnacle and the Oculus at 80 in normal mode too). Their normal forms
-- had none: smaller shares of the heroic amounts, as in the Halls of Lightning and the Culling of Stratholme
-- (15 to 5, 250 to 50, 30 to 10, 2 to 1).
INSERT INTO creature_kill_reputation (creature_def_id, faction_1, faction_2, max_standing_1, is_team_award_1, value_1, max_standing_2, is_team_award_2, value_2, team_dependent)
SELECT DISTINCT n.id, r.faction_1, r.faction_2, r.max_standing_1, r.is_team_award_1,
    CASE r.value_1 WHEN 250 THEN 50 WHEN 30 THEN 10 WHEN 15 THEN 5 ELSE 1 END, r.max_standing_2, r.is_team_award_2,
    CASE r.value_2 WHEN 250 THEN 50 WHEN 30 THEN 10 WHEN 15 THEN 5 ELSE 1 END, r.team_dependent
FROM creature_def n JOIN creature_kill_reputation r ON r.creature_def_id = n.heroic_entry
WHERE r.value_1 > 0 AND (n.id = 26668 OR n.id IN (SELECT def_id FROM creature_spawn WHERE map IN (575, 578)))
    AND NOT EXISTS (SELECT 1 FROM creature_kill_reputation o WHERE o.creature_def_id = n.id);

-- The Violet Hold's heroic forms and both modes of the Trial of the Champion had none at all. No source lists them; 250 for a
-- boss and 15 for an elite is what every other dungeon of that level gives.
INSERT IGNORE INTO creature_kill_reputation (creature_def_id, faction_1, faction_2, max_standing_1, is_team_award_1, value_1, max_standing_2, is_team_award_2, value_2, team_dependent)
SELECT id, 1037, 1052, 7, 0, 250, 7, 0, 250, 1 FROM creature_def WHERE id IN (31506, 31507, 31508, 31509, 31510, 31511, 31512, 34928, 35119, 35451, 35490, 35517, 35518);
INSERT IGNORE INTO creature_kill_reputation (creature_def_id, faction_1, faction_2, max_standing_1, is_team_award_1, value_1, max_standing_2, is_team_award_2, value_2, team_dependent)
SELECT id, 1037, 1052, 7, 0, 15, 7, 0, 15, 1 FROM creature_def WHERE id IN (31483, 31486, 31487, 31490, 31491, 31493, 31494, 31497, 31501, 31503, 32192, 35305, 35306, 35307, 35308, 35309, 35310);

-- The Lashh'an Kaliri of Veil Lashh are called by the Talonites in combat; none stands there (2.4.3).
DELETE FROM creature_spawn_addon WHERE creature_spawn_id IN (SELECT id FROM creature_spawn WHERE def_id = 20109);
DELETE FROM creature_spawn WHERE def_id = 20109;
