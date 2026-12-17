-- Training dummies stand still, never strike back and never die: a blow leaves them at 1 health, which is all they have,
-- so that they always show full health. (The Heroic and Nemesis ones keep their millions.) Safe to run twice.
DELETE e FROM creature_ai_event e JOIN creature_def d ON d.id = e.creature_def_id
WHERE d.script_name = 'npc_wrath_combat_practice_target' AND e.event_type = 11;
INSERT INTO creature_ai_event (id, creature_def_id, event_type, event_chance, action_1_type, action_1_param_1,
    action_2_type, action_2_param_1, action_3_type, action_3_param_1, comment)
SELECT d.id * 100 + 11, d.id, 11, 100, 42, 1, 20, 0, 21, 0, CONCAT(d.name, ' - cannot die, strike or chase')
FROM creature_def d WHERE d.script_name = 'npc_wrath_combat_practice_target';
UPDATE creature_def SET min_level_health = 1, max_level_health = 1
WHERE script_name = 'npc_wrath_combat_practice_target' AND max_level_health < 1000;
