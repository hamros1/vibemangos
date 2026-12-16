-- 3.3.5a's holidays: what their scripts (dmangos.content.holidays_*) and the Dungeon Finder need of the world.
-- Menu options, their texts and area triggers are TrinityCore 3.3.5's; the quests' training spells, Spell.dbc's.
START TRANSACTION;

-- Pilgrim's Bounty: "Turkey Hunter!" to "TURKEY TRIUMPH!": to the hunter alone, across the screen.
UPDATE broadcast_text SET chat_type_id = 5 WHERE id IN (33163, 33164, 33165, 33167);

-- The Crown Chemical Co.: "Begin the battle."; the Crazed Apothecaries' script sees to their leaving.
REPLACE INTO gossip_menu_option (menu_id, id, option_icon, option_text, option_broadcast_text_id, option_id, npc_flag,
        action_menu_id, action_script_id, condition_id) VALUES
    (10847, 0, 0, 'Begin the battle.', 36652, 1, 1, 0, 0, 0);
UPDATE creature_def SET script_name = 'npc_wrath_crazed_apothecary' WHERE id = 36568;
DELETE FROM creature_ai_event WHERE creature_def_id = 36568;

-- Love is in the Air: another disguise, Snivel's ledger, a charm collector's kit.
REPLACE INTO world_condition (id, type, value_1, value_2, flags, comment) VALUES
    (9301601, 9, 24656, 0, 0, 'Quest 24656 taken'), (9301602, 9, 24541, 0, 0, 'Quest 24541 taken'),
    (9301603, -2, 9301601, 9301602, 0, 'Pilfering Perfume taken'),
    (9301604, 9, 24657, 0, 0, 'A Friendly Chat taken');
REPLACE INTO db_script (kind, id, step, delay, command, data_long_1, comment) VALUES
    ('gossip', 7003701, 0, 0, 15, 71450, 'Crown Parcel Service Uniform'),
    ('gossip', 7003702, 0, 0, 15, 70646, 'Create Snivel''s Ledger'),
    ('gossip', 7003703, 0, 0, 15, 70648, 'Create Lovely Charm Collector''s Kit');
REPLACE INTO gossip_menu_option (menu_id, id, option_icon, option_text, option_broadcast_text_id, option_id, npc_flag,
        action_menu_id, action_script_id, condition_id) VALUES
    (10976, 0, 0, 'I need another disguise.', 38026, 1, 1, -1, 7003701, 9301603),
    (10946, 0, 0, 'Where were they delivered?', 37557, 1, 1, 10947, 7003702, 9301604),
    (10948, 0, 0, 'I''d like a Lovely Charm Collector''s Kit.', 37561, 1, 1, -1, 7003703, 0);
-- The trail: Pilfering Perfume's crates and deliveries, Hot On The Trail's six places.
REPLACE INTO area_trigger_script (area_trigger_id, script_name) VALUES
    (5703, 'at_wrath_crown_chemical_trail'), (5704, 'at_wrath_crown_chemical_trail'),
    (5705, 'at_wrath_crown_chemical_trail'), (5706, 'at_wrath_crown_chemical_trail'),
    (5710, 'at_wrath_crown_chemical_trail'), (5711, 'at_wrath_crown_chemical_trail'),
    (5712, 'at_wrath_crown_chemical_trail'), (5714, 'at_wrath_crown_chemical_trail'),
    (5715, 'at_wrath_crown_chemical_trail'), (5716, 'at_wrath_crown_chemical_trail');
UPDATE creature_def SET script_name = 'npc_wrath_crown_supply_guard' WHERE id IN (37671, 38065);
UPDATE creature_def SET script_name = 'npc_wrath_snivel_on_the_run' WHERE id IN (38334, 38335, 38337, 38338);

-- Midsummer: the torch quests begin their training; Northrend's bonfires are lit and stamped out as the others.
UPDATE quest SET source_spell = 45716 WHERE id IN (11731, 11922);
UPDATE quest SET source_spell = 46630 WHERE id IN (11921, 11926);
UPDATE gameobject_def SET script_name = 'go_midsummer_bonfire'
    WHERE id BETWEEN 194032 AND 194049 AND name IN ('Alliance Bonfire', 'Horde Bonfire');
INSERT IGNORE INTO spell_script_target (spell_id, type, target_id, inverse_effect_mask)
    SELECT spell.id, 0, object.id, 0 FROM gameobject_def AS object,
        (SELECT 45437 AS id UNION SELECT 46903 UNION SELECT 46904) AS spell
    WHERE object.id BETWEEN 194032 AND 194049 AND object.name IN ('Alliance Bonfire', 'Horde Bonfire');

-- Spells whose scripts name their ids themselves (a row here hides them).
DELETE FROM spell_script WHERE spell_id IN (42144, 45644, 45671, 45819, 45907, 46054, 46747, 49466);

-- Brewfest: Coren Direbrew may be insulted to his face.
UPDATE creature_def SET gossip_menu_id = 11387, npc_flags = npc_flags | 1 WHERE id = 23872;
UPDATE gossip_menu_option SET action_menu_id = 11388 WHERE menu_id = 11387 AND id = 0;
REPLACE INTO gossip_menu (menu_id, npc_text_id, script_id, condition_id) VALUES (11388, 15859, 0, 0);
REPLACE INTO gossip_menu_option (menu_id, id, option_icon, option_text, option_broadcast_text_id, option_id, npc_flag,
        action_menu_id, action_script_id, condition_id) VALUES
    (11388, 0, 0, 'Fight.', 40433, 1, 1, 0, 0, 0), (11388, 1, 0, 'Apologize.', 40434, 1, 1, 0, 0, 0);

-- Midsummer's ribbon poles: their template's spell (29710) is not in 3.3.5a's Spell.dbc.
UPDATE gameobject_def SET script_name = 'go_wrath_ribbon_pole' WHERE id = 181605;

-- Hallow's End: the Headless Horseman called at the Pumpkin Shrine, as the quest's end calls him.
REPLACE INTO gossip_menu_option (menu_id, id, option_icon, option_text, option_broadcast_text_id, option_id, npc_flag,
        action_menu_id, action_script_id, condition_id) VALUES
    (8891, 0, 0, 'Call the Headless Horseman.', 22746, 1, 1, -1, 7003710, 0);
REPLACE INTO db_script SELECT 'gossip', 7003710, step, delay, priority, command, data_long_1, data_long_2, data_long_3,
        buddy_creature_def_id, search_radius, data_flags, data_int_1, data_int_2, data_int_3, data_int_4, x, y, z,
        orientation, condition_id, comment
    FROM db_script WHERE kind = 'quest_end' AND id = 11405;

-- Ahune: his Ice Stone's menu.
UPDATE gameobject_def SET data_3 = 11389 WHERE id = 187882;
-- Ahune: who disturbs his Ice Stone casts the Summoning Rhyme on itself (4: the source is the target).
REPLACE INTO db_script (kind, id, step, delay, command, data_long_1, data_flags, comment) VALUES
    ('gossip', 1138901, 0, 0, 15, 45926, 4, 'Ahune - Summoning Rhyme Aura');

-- The holidays' dungeons of the Dungeon Finder end with their bosses' deaths (DungeonEncounter.dbc has none of them).
REPLACE INTO instance_encounter (id, credit_type, credit_entry, last_of_dungeon) VALUES
    (100285, 0, 23682, 285), (100286, 0, 25740, 286), (100287, 0, 23872, 287), (100288, 0, 36296, 288);

COMMIT;
