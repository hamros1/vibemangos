-- What more of Northrend's creatures do at rest: they work, talk and look about (emotes of the client's Emotes.dbc), and guards
-- answer a player's emote. Only for those that had nothing of the kind. Safe to run twice.
DELETE FROM creature_ai_event WHERE id IN (
    2641171, 2919371, 2414271);
INSERT INTO creature_ai_event (id, creature_def_id, event_type, event_inverse_phase_mask, event_chance, event_flags,
    event_param_1, event_param_2, event_param_3, event_param_4, event_param_5, event_param_6,
    action_1_type, action_1_param_1, action_1_param_2, action_1_param_3, action_2_type, action_2_param_1, action_2_param_2,
    action_2_param_3, action_3_type, action_3_param_1, action_3_param_2, action_3_param_3, comment, position) VALUES
    (2641171, 26411, 1, 0, 80, 1, 4000, 25000, 36000, 72000, 0, 0, 5, 36, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 'Deranged Indu''le Villager: idle, an emote', 70),
    (2919371, 29193, 1, 0, 75, 33, 1000, 5000, 11000, 20000, 0, 0, 10, 14, 20, 18, 10, 20, 15, 14, 0, 0, 0, 0, 'Scarlet Deserter: idle, an emote', 70),
    (2414271, 24142, 1, 0, 100, 33, 3000, 9000, 12000, 24000, 0, 0, 10, 396, 92, 153, 10, 25, 5, 6, 0, 0, 0, 0, 'Camp Winterhoof Wind Rider: idle, an emote', 70);

DELETE FROM creature_rule WHERE kind = 'creature' AND (owner, id) IN (
    (29351, 1));
INSERT INTO creature_rule (kind, owner, id, event, chance, flags, when_1, when_2, when_3, when_4, action, what_1, what_2, what_3,
    target) VALUES
    ('creature', 29351, 1, 1, 75, 0, 5000, 60000, 90000, 180000, 5, 53, 0, 0, 1);
