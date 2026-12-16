-- The scripts of the Storm Peaks' riders, the Wild Wyrm, Dalaran's and the tournament's guards, Minigob Manabonk and
-- the Lake Frogs. Their creatures' script names are in 0003-creature-script-names.sql.

-- Thrusting Hodir's Spear: the rider's bar on the wyrm's back (Grab On, Dodge Claws, Thrust Spear, Mighty Spear
-- Thrust) and, as control set 1, in its jaws (Pry Jaws Open, Fatal Strike); TrinityCore 3.3.5's slots.
INSERT IGNORE INTO vehicle_spell (creature_def_id, slot, spell_id) VALUES
    (30275, 0, 60533), (30275, 1, 56704), (30275, 2, 56690), (30275, 3, 60586);
INSERT IGNORE INTO creature_def_spells (creature_def_id, set_id, spell_1, spell_2, spell_3) VALUES
    (30275, 1, 56706, 0, 60587);

INSERT IGNORE INTO spell_script (spell_id, script_name) VALUES
    (56672, 'spell_wrath_wyrm_player_mount'),
    (56689, 'spell_wrath_wyrm_grip'),
    (60533, 'spell_wrath_wyrm_grab_on'),
    (56690, 'spell_wrath_wyrm_thrust'),
    (60586, 'spell_wrath_wyrm_thrust'),
    (60776, 'spell_wrath_wyrm_health_share'),
    (60864, 'spell_wrath_wyrm_health_share'),
    (60865, 'spell_wrath_wyrm_jaws_bar'),
    (60587, 'spell_wrath_wyrm_fatal_strike');

-- The wyrm's warnings are shown to its rider alone, large (5: a raid boss's whisper; TrinityCore 3.3.5's type 42).
UPDATE broadcast_text SET chat_type_id = 5 WHERE id IN (32763, 32784, 32794, 32795, 32813) AND chat_type_id = 0;

-- Minigob Manabonk's letter (MailTemplate.dbc 264) carries The Mischief Maker.
INSERT IGNORE INTO loot (source, loot_id, item_id, chance_percent, group_id, min_count_or_reference, max_count)
VALUES ('mail', 264, 44817, 100, 0, 1, 1);
