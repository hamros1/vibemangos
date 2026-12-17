-- Creatures of Icecrown Citadel that only swung. What each casts and how often is CMaNGOS's observation; the spells are in the
-- 3.3.5a Spell.dbc, their larger versions in SpellDifficulty.dbc. Safe to run twice.

DELETE FROM creature_ai_event WHERE creature_def_id IN (37028, 37545, 37782, 37928, 37996);
INSERT INTO creature_ai_event (id, creature_def_id, event_type, event_inverse_phase_mask, event_chance, event_flags,
    event_param_1, event_param_2, event_param_3, event_param_4, event_param_5, event_param_6,
    action_1_type, action_1_param_1, action_1_param_2, action_1_param_3, action_2_type, action_2_param_1, action_2_param_2,
    action_2_param_3, action_3_type, action_3_param_1, action_3_param_2, action_3_param_3, comment, position) VALUES
    (3702801, 37028, 9, 0, 100, 1025, 0, 5, 12000, 18000, 0, 0, 11, 69920, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 'Kor''kron Stalker - Sinister Strike', 0),
    (3702802, 37028, 0, 0, 100, 1025, 5000, 9000, 32000, 48000, 0, 0, 11, 69921, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 'Kor''kron Stalker - Fan of Knives', 1),
    (3754501, 37545, 9, 0, 100, 1025, 0, 5, 6000, 9000, 0, 0, 11, 70396, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 'Spire Minion - Ghoul Slash', 0),
    (3754502, 37545, 2, 0, 100, 1025, 50, 0, 15000, 24000, 0, 0, 11, 70363, 4, 0, 0, 0, 0, 0, 0, 0, 0, 0, 'Spire Minion - Cannibalize at 50% health', 1),
    (3778201, 37782, 0, 0, 100, 1025, 5000, 5000, 7000, 12000, 0, 0, 11, 72967, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 'Flesh-eating Insect - Flesh-eating Bite', 0),
    (3792801, 37928, 4, 0, 100, 0, 0, 0, 0, 0, 0, 0, 11, 53625, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 'Argent Champion - Heroic Leap on aggro', 0),
    (3799601, 37996, 0, 0, 100, 1057, 1000, 6000, 18000, 26000, 0, 0, 11, 66047, 1, 0, 11, 66021, 1, 0, 0, 0, 0, 0, 'Ebon Champion - Frost Strike or Icy Touch', 0),
    (3799602, 37996, 0, 0, 100, 1025, 14000, 16000, 32000, 48000, 0, 0, 11, 66019, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 'Ebon Champion - Death Coil', 1),
    (3799603, 37996, 2, 0, 100, 1024, 20, 0, 0, 0, 0, 0, 11, 66023, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 'Ebon Champion - Icebound Fortitude at 20% health', 2);
