-- It Goes to 11... (11421): the captured harpoon guns had no abilities, the mechanism that seats a player had no gun to find,
-- the harpoon no building to hit, and nothing kept the guns in place. And the Sickly Deer and Gazelles of the old
-- world, which run from a fight (the client's static flag). Safe to run twice.
DELETE FROM vehicle_spell WHERE creature_def_id IN (27992, 27993);
INSERT INTO vehicle_spell (creature_def_id, slot, spell_id) VALUES
    (27992, 0, 43986), (27992, 1, 43997), (27993, 0, 43986), (27993, 1, 43997);
DELETE FROM spell_script_target WHERE (spell_id = 50331 AND target_id IN (27992, 27993))
    OR (spell_id = 43990 AND target_id IN (24538, 24646, 24647));
INSERT INTO spell_script_target (spell_id, type, target_id, inverse_effect_mask) VALUES
    (50331, 1, 27992, 0), (50331, 1, 27993, 0), (43990, 1, 24538, 0), (43990, 1, 24646, 0), (43990, 1, 24647, 0);
DELETE FROM creature_ai_event WHERE creature_def_id IN (27992, 27993);
INSERT INTO creature_ai_event (id, creature_def_id, event_type, event_chance, action_1_type, action_1_param_1, comment) VALUES
    (2799201, 27992, 11, 100, 61, 1, 'Vrykul Harpoon Gun: on spawning, held'),
    (2799301, 27993, 11, 100, 61, 1, 'Vrykul Harpoon Gun: on spawning, held');
UPDATE creature_def SET static_flags_1 = static_flags_1 | 0x100000 WHERE id IN (12296, 12298);
UPDATE creature_def SET script_name = 'npc_wrath_iron_dwarf_relic' WHERE id IN (24820, 24824);
