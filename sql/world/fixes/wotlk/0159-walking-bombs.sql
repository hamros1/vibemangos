-- Gnomeregan's Walking Bombs explode beside the players, as in 1.12 (the row is 1.12's): the spell they were to wear for it,
-- 11830, is not in 3.3.5a's client, so they rolled up and did nothing (CMaNGOS issue 4108).
UPDATE creature_ai_event
SET event_type = 9, event_flags = 1024, event_param_1 = 0, event_param_2 = 5, action_1_param_1 = 11504, action_1_param_3 = 6,
    comment = 'Walking Bomb - Cast Walking Bomb Effect'
WHERE id = 791501 AND creature_def_id = 7915 AND action_1_param_1 = 11830;
