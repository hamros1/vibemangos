-- Ulduar's and the dungeons' spells: the way to Val'anyr, and creatures of Northrend's dungeons that named a script
-- nobody wrote and only struck. The abilities and their intervals are TrinityCore 3.3.5's (its scripts of the Violet
-- Hold, Utgarde, Gundrak and Razorscale's adds), each spell checked against the client's Spell.dbc.

-- "Ancient History": the fragments thrown into Yogg-Saron's maw come back as the Reforged Hammer (ulduar.d answers).
DELETE FROM world_condition WHERE id = 9300608;
INSERT INTO world_condition (id, type, value_1, comment) VALUES
(9300608, 18, 608, 'Ulduar: Val''anyr''s fragments thrown into Yogg-Saron''s maw');
DELETE FROM loot WHERE source = 'creature' AND loot_id = 1033955 AND item_id = 45897;
INSERT INTO loot (source, loot_id, item_id, chance_percent, group_id, min_count_or_reference, max_count, condition_id)
VALUES ('creature', 1033955, 45897, -100, 0, 1, 1, 9300608);

-- The scripts of the Assembly's clouds and runes, and of the Flame Warders, cast these themselves.
DELETE FROM creature_ai_event WHERE id IN (2000003915, 2000003998) AND creature_def_id IN (33051, 33705);
DELETE FROM creature_ai_event WHERE creature_def_id = 35143;
UPDATE creature_def SET script_name = 'npc_wrath_flame_warder' WHERE id = 35143;
UPDATE creature_def SET script_name = 'npc_wrath_bomb_bot' WHERE id = 33836;

-- (Target 1: the one it fights; 2: itself; 100: any of its enemies.)
DELETE FROM creature_spell_list WHERE id IN (
    3066101, 3096101, 3066301, 3091801, 3066401, 3096301, 3066201, 3096201, 3066601, 3066701, 3066801, 3219101,
    2408301, 2983001, 2655501, 3338801, 3345301, 3384601);
INSERT INTO creature_spell_list (id, position, spell_id, flags, combat_condition, target_id, script_id, availability,
    probability, initial_min, initial_max, repeat_min, repeat_max, comment) VALUES
(3066101, 1, 15496, 0, -1, 1, 0, 100, 0, 5000, 5000, 5000, 5000, 'Azure Invader - Cleave'),
(3066101, 2, 58459, 0, -1, 1, 0, 100, 0, 4000, 4000, 4000, 4000, 'Azure Invader - Impale'),
(3096101, 1, 58460, 0, -1, 1, 0, 100, 0, 5000, 5000, 5000, 5000, 'Azure Invader - Brutal Strike'),
(3096101, 2, 58461, 0, -1, 1, 0, 100, 0, 4000, 4000, 8000, 10000, 'Azure Invader - Sunder Armor'),
(3066301, 1, 58455, 0, -1, 2, 0, 100, 0, 5000, 5000, 5000, 5000, 'Azure Binder - Arcane Explosion'),
(3066301, 2, 58456, 0, -1, 100, 0, 100, 0, 4000, 4000, 6000, 6000, 'Azure Binder - Arcane Barrage'),
(3091801, 1, 58458, 0, -1, 2, 0, 100, 0, 5000, 5000, 5000, 5000, 'Azure Binder - Frost Nova'),
(3091801, 2, 58457, 0, -1, 100, 0, 100, 0, 4000, 4000, 6000, 6000, 'Azure Binder - Frostbolt'),
(3066401, 1, 58469, 0, -1, 2, 0, 100, 0, 5000, 5000, 14000, 14000, 'Azure Mage Slayer - Arcane Empowerment'),
(3096301, 1, 30849, 0, -1, 100, 0, 100, 0, 5000, 5000, 9000, 9000, 'Azure Mage Slayer - Spell Lock'),
(3066201, 1, 58462, 0, -1, 100, 0, 100, 0, 5000, 5000, 6000, 6000, 'Azure Spellbreaker - Arcane Blast'),
(3066201, 2, 25603, 0, -1, 100, 0, 100, 0, 4000, 4000, 5000, 5000, 'Azure Spellbreaker - Slow'),
(3096201, 1, 58464, 0, -1, 100, 0, 100, 0, 5000, 5000, 7000, 7000, 'Azure Spellbreaker - Chains of Ice'),
(3096201, 2, 58463, 0, -1, 2, 0, 100, 0, 4000, 4000, 5000, 5000, 'Azure Spellbreaker - Cone of Cold'),
(3066601, 1, 32736, 0, -1, 1, 0, 100, 0, 5000, 5000, 5000, 5000, 'Azure Captain - Mortal Strike'),
(3066601, 2, 41057, 0, -1, 2, 0, 100, 0, 8000, 8000, 8000, 8000, 'Azure Captain - Whirlwind'),
(3066701, 1, 60181, 0, -1, 100, 0, 100, 0, 4000, 4000, 5000, 10000, 'Azure Sorceror - Arcane Stream'),
(3066701, 2, 60182, 0, -1, 2, 0, 100, 0, 2000, 2000, 2000, 6000, 'Azure Sorceror - Mana Detonation'),
(3066801, 1, 52719, 0, -1, 1, 0, 100, 0, 5000, 5000, 5000, 5000, 'Azure Raider - Concussion Blow'),
(3066801, 2, 60158, 0, -1, 2, 0, 100, 0, 8000, 8000, 10000, 15000, 'Azure Raider - Magic Reflection'),
(3219101, 1, 58470, 0, -1, 1, 0, 100, 0, 8000, 8000, 8000, 8000, 'Azure Stalker - Tactical Blink'),
(3219101, 2, 58471, 0, -1, 1, 0, 100, 0, 9300, 9300, 8000, 8000, 'Azure Stalker - Backstab'),
(2408301, 1, 43931, 0, -1, 1, 0, 100, 0, 2000, 3000, 15000, 20000, 'Enslaved Proto-Drake - Rend'),
(2408301, 2, 50653, 0, -1, 1, 0, 100, 0, 5500, 7000, 11000, 12000, 'Enslaved Proto-Drake - Flame Breath'),
(2408301, 3, 49722, 0, -1, 1, 0, 100, 0, 3500, 6000, 7000, 8500, 'Enslaved Proto-Drake - Knock Away'),
(2983001, 1, 55626, 0, -1, 1, 0, 100, 0, 2000, 2000, 15000, 15000, 'Living Mojo - Mojo Wave'),
(2983001, 2, 55627, 0, -1, 1, 0, 100, 0, 7000, 7000, 18000, 18000, 'Living Mojo - Mojo Puddle'),
(2655501, 1, 48697, 0, -1, 1, 0, 100, 0, 4000, 9000, 12000, 17000, 'Scourge Hulk - Mighty Blow'),
(2655501, 2, 56785, 0, -1, 1, 0, 100, 0, 10000, 14000, 13000, 17000, 'Scourge Hulk - Volatile Infection'),
(3338801, 1, 64757, 0, -1, 1, 0, 100, 0, 23000, 23000, 23000, 23000, 'Dark Rune Guardian - Stormstrike'),
(3345301, 1, 63809, 0, -1, 1, 0, 100, 0, 5000, 5000, 5000, 5000, 'Dark Rune Watcher - Lightning Bolt'),
(3345301, 2, 64758, 0, -1, 1, 0, 100, 0, 34000, 34000, 34000, 34000, 'Dark Rune Watcher - Chain Lightning'),
(3384601, 1, 45026, 0, -1, 1, 0, 100, 0, 9000, 9000, 9000, 9000, 'Dark Rune Sentinel - Heroic Strike'),
(3384601, 2, 46763, 0, -1, 2, 0, 100, 0, 15000, 15000, 30000, 30000, 'Dark Rune Sentinel - Battle Shout'),
(3384601, 3, 63808, 0, -1, 2, 0, 100, 0, 17000, 17000, 17000, 17000, 'Dark Rune Sentinel - Whirlwind');
UPDATE creature_def SET spell_list = id * 100 + 1 WHERE id IN (
    30661, 30961, 30663, 30918, 30664, 30963, 30662, 30962, 30666, 30667, 30668, 32191, 24083, 29830, 26555,
    33388, 33453, 33846);

-- The Ruby Drake's Evasive Maneuvers: its charges go with the blows that miss it (proc_ex 4: a miss).
DELETE FROM spell_proc WHERE spell_id = 50240;
INSERT INTO spell_proc (spell_id, proc_ex) VALUES (50240, 4);
