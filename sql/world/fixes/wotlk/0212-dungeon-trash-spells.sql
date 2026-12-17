-- Dungeon creatures that only swung at their enemies: the spells each has on 3.3.5a (every one checked against the
-- client's Spell.dbc; the heroic version follows by itself, from SpellDifficulty.dbc), and Shill Dinger's and Jaz's in
-- Blackrock Depths, which the older clients' worlds have. Safe to run twice.
DELETE FROM creature_ai_event WHERE id IN (3688601, 3689101, 3689301, 3689302, 3689303, 2743101, 2743102, 2743103,
    2992001, 2992002, 2764103);
INSERT INTO creature_ai_event (id, creature_def_id, event_type, event_flags, event_param_1, event_param_2,
    event_param_3, event_param_4, action_1_type, action_1_param_1, action_1_param_2, comment) VALUES
    (3688601, 36886, 9, 1030, 5, 30, 0, 0, 11, 69504, 1, 'Geist Ambusher - Leaping Face Maul, once'),
    (3689101, 36891, 0, 1031, 3000, 6000, 9000, 14000, 11, 69527, 1, 'Iceborn Proto-Drake - Frost Breath'),
    (3689301, 36893, 0, 1031, 1000, 3000, 4000, 6000, 11, 69583, 1, 'Ymirjar Flamebearer - Fireball'),
    (3689302, 36893, 9, 1031, 0, 5, 20000, 30000, 11, 69584, 0, 'Ymirjar Flamebearer - Tactical Blink'),
    (3689303, 36893, 9, 1031, 0, 8, 20000, 30000, 11, 69586, 0, 'Ymirjar Flamebearer - Hellfire'),
    (2743101, 27431, 0, 1031, 5000, 8000, 40000, 60000, 11, 49724, 0, 'Drakkari Commander - Battle Shout'),
    (2743102, 27431, 0, 1031, 9000, 16000, 18000, 32000, 11, 49807, 0, 'Drakkari Commander - Whirlwind'),
    (2743103, 27431, 2, 1030, 20, 0, 0, 0, 11, 8269, 0, 'Drakkari Commander - Frenzy'),
    (2992001, 29920, 9, 1030, 5, 30, 0, 0, 11, 55652, 1, 'Ruins Dweller - Spring, once'),
    (2992002, 29920, 0, 1031, 7000, 14000, 60000, 65000, 11, 55643, 1, 'Ruins Dweller - Regurgitate'),
    (2764103, 27641, 4, 0, 0, 0, 0, 0, 11, 50044, 0, 'Centrifuge Construct - Empowering Blows');
DELETE FROM creature_rule WHERE kind = 'creature' AND owner = 26626 AND id = 3;
INSERT INTO creature_rule (kind, owner, id, event, chance, flags, when_1, when_2, when_3, when_4, action, what_1,
    target) VALUES ('creature', 26626, 3, 0, 100, 6, 4000, 8000, 10000, 15000, 11, 50379, 5); -- Scourge Reanimator: Cripple
-- (names of scripts no one wrote: the rows above are what they do)
UPDATE creature_def SET script_name = '' WHERE id IN (36886, 36891, 36893)
    AND script_name IN ('npc_wrath_geist_ambusher', 'npc_wrath_iceborn_proto_drake', 'npc_wrath_ymirjar_flamebearer');
UPDATE creature_def SET script_name = 'npc_wrath_oculus_arcane_beam' WHERE id = 28239;
UPDATE creature_def SET script_name = 'npc_wrath_risen_champion' WHERE id = 35590;

DELETE FROM creature_spell_list WHERE id IN (967801, 968101);
INSERT INTO creature_spell_list (id, position, spell_id, flags, combat_condition, target_id, script_id, availability,
    probability, initial_min, initial_max, repeat_min, repeat_max, comment) VALUES
    (967801, 1, 12040, 0, -1, 2, 0, 100, 0, 9000, 10000, 9000, 10000, 'Shill Dinger - Shadow Shield - self'),
    (967801, 2, 15472, 0, -1, 1, 0, 100, 0, 5000, 5000, 3000, 4000, 'Shill Dinger - Shadow Bolt - current target'),
    (968101, 1, 6742, 0, -1, 5, 0, 100, 0, 10000, 11000, 10000, 11000, 'Jaz - Bloodlust - friend missing it'),
    (968101, 2, 15618, 0, -1, 1, 0, 100, 0, 19000, 20000, 19000, 20000, 'Jaz - Snap Kick - current target');
UPDATE creature_def SET spell_list = id * 100 + 1 WHERE id IN (9678, 9681) AND spell_list = 0;
