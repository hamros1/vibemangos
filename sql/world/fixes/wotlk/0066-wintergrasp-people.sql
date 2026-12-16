-- Wintergrasp's engineers and registrars: which text each shows, and the workshop's arms at work.
-- The texts are npc_text's, told apart as TrinityCore 3.3.5's npc_wg_queue and npc_wg_demolisher_engineer do: the
-- registrar by who holds the keep and whether its queue or its battle is on; the engineer by the player's rank and
-- whether the side may build. Of a menu's texts the one with the highest condition met is shown.
-- A vehicle ordered: the engineer casts Activate Robotic Arms (49899) at the Control Arms (27852), which play
-- ONESHOT_CUSTOMSPELL05 (Emotes.dbc 406).
START TRANSACTION;
REPLACE INTO world_condition (id, type, value_1, value_2, value_3, value_4, flags, comment) VALUES
    (4197020, 38, 4197, 0, 0, 0, 1, 'Wintergrasp: the Alliance may not build a vehicle'),
    (4197021, 38, 4197, 1, 0, 0, 1, 'Wintergrasp: the Horde may not build a vehicle'),
    (4197022, -3, 4197014, 0, 0, 0, 0, 'Wintergrasp: neither a Corporal nor a First Lieutenant'),
    (4197023, 38, 4197, 2, 0, 0, 0, 'Wintergrasp: the queue open, the battle not begun'),
    (4197024, -1, 4197001, 4197023, 0, 0, 0, 'Wintergrasp: the queue open, the keep the Alliance''s'),
    (4197025, -1, 4197002, 4197023, 0, 0, 0, 'Wintergrasp: the queue open, the keep the Horde''s'),
    (4197026, 38, 4197, 3, 0, 0, 0, 'Wintergrasp: a battle for the Alliance''s keep'),
    (4197027, 38, 4197, 4, 0, 0, 0, 'Wintergrasp: a battle for the Horde''s keep');

DELETE FROM gossip_menu WHERE menu_id IN (9904, 9923, 10662, 10666);
INSERT INTO gossip_menu (menu_id, npc_text_id, script_id, condition_id) VALUES
    (9904, 13759, 0, 4197014), (9904, 13786, 0, 4197021), (9904, 13761, 0, 4197022),
    (9923, 13798, 0, 4197014), (9923, 13786, 0, 4197020), (9923, 14172, 0, 4197022),
    (10662, 14782, 0, 4197001), (10662, 14775, 0, 4197002), (10662, 14791, 0, 4197024),
    (10662, 14790, 0, 4197025), (10662, 14781, 0, 4197026), (10662, 14777, 0, 4197027),
    (10666, 14782, 0, 4197001), (10666, 14775, 0, 4197002), (10666, 14791, 0, 4197024),
    (10666, 14790, 0, 4197025), (10666, 14781, 0, 4197026), (10666, 14777, 0, 4197027);

REPLACE INTO spell_script_target (spell_id, type, target_id, inverse_effect_mask) VALUES (49899, 1, 27852, 0);
DELETE FROM db_script WHERE kind = 'gossip' AND id BETWEEN 4197101 AND 4197104 AND step > 0;
INSERT INTO db_script (kind, id, step, command, data_long_1, buddy_creature_def_id, search_radius, data_flags, comment)
VALUES
    ('gossip', 4197101, 1, 15, 49899, 27852, 30, 1, 'Wintergrasp: the engineer starts the workshop''s arms'),
    ('gossip', 4197101, 2, 1, 406, 27852, 30, 0, 'Wintergrasp: the workshop''s arms at work'),
    ('gossip', 4197102, 1, 15, 49899, 27852, 30, 1, 'Wintergrasp: the engineer starts the workshop''s arms'),
    ('gossip', 4197102, 2, 1, 406, 27852, 30, 0, 'Wintergrasp: the workshop''s arms at work'),
    ('gossip', 4197103, 1, 15, 49899, 27852, 30, 1, 'Wintergrasp: the engineer starts the workshop''s arms'),
    ('gossip', 4197103, 2, 1, 406, 27852, 30, 0, 'Wintergrasp: the workshop''s arms at work'),
    ('gossip', 4197104, 1, 15, 49899, 27852, 30, 1, 'Wintergrasp: the engineer starts the workshop''s arms'),
    ('gossip', 4197104, 2, 1, 406, 27852, 30, 0, 'Wintergrasp: the workshop''s arms at work');
COMMIT;
