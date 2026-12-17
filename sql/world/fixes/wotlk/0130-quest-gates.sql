-- Quests of 3.3.5a offered or held back at the wrong point of their chain, and wrong quest fields.
-- Unless a line says otherwise the source is AzerothCore's or TrinityCore's later correction (upstream
-- only). Every chain was checked: each quest here can still be taken by doing what comes before it.
-- Safe to run twice.

-- After the wrong quest, or after none.
UPDATE quest SET prev_quest_id = 10299 WHERE id = 10246; -- Attack on Manaforge Coruu: after Shutting Down Manaforge B'naar
UPDATE quest SET prev_quest_id = 12510 WHERE id = 12527; -- Gluttonous Lurkers: after Precious Elemental Fluids
UPDATE quest SET prev_quest_id = 12507 WHERE id = 12562; -- The Drakkari Do Not Need Water Elementals!: after Strange Mojo
UPDATE quest SET prev_quest_id = 12627 WHERE id = 12635; -- Relics of the Snow Leopard Goddess: after Breaking Through Jin'Alai
UPDATE quest SET prev_quest_id = 12821 WHERE id = 12823; -- A Flawless Plan: after Opening the Backdoor
UPDATE quest SET prev_quest_id = 11261 WHERE id = 11265; -- Of Keys and Cages: after The Conqueror of Skorn!
UPDATE quest SET prev_quest_id = 13348 WHERE id = 13359; -- Where Dragons Fell (Horde): after Futility
UPDATE quest SET prev_quest_id = 13396 WHERE id = 13398; -- Where Dragons Fell (Alliance): after Futility
UPDATE quest SET prev_quest_id = 12894 WHERE id = 12904; -- Light Won't Grant Me Vengeance: after Crusader Forward Camp
UPDATE quest SET prev_quest_id = 12867 WHERE id = 12869; -- Pushed Too Far: after Baby Stealers
UPDATE quest SET prev_quest_id = 12611 WHERE id = 12805; -- Salvaging Life's Strength: after Returned Sevenfold
UPDATE quest SET prev_quest_id = 12623 WHERE id = 12622; -- The Leaders at Jin'Alai: after To the Witch Doctor
UPDATE quest SET prev_quest_id = 12640 WHERE id = 12662; -- Bringing Down Heb'Jin: after Sealing the Rifts
UPDATE quest SET prev_quest_id = 17 WHERE id = 2501; -- Badlands Reagent Run II: after Uldaman Reagent Run
UPDATE quest SET prev_quest_id = 4735 WHERE id = 5522; -- Leonid Barthalomew: after Egg Collection, as on 1.12 and 2.4.3
UPDATE quest SET prev_quest_id = 527 WHERE id = 546; -- Souvenirs of Death: after Battle of Hillsbrad, as on 1.12
UPDATE quest SET prev_quest_id = 6144 WHERE id = 6145; -- The Crimson Courier: after The Call to Command, as on 1.12 and 2.4.3

-- Held back by a quest that only leads there, or by none at all: Burning to Help, The Artifacts of Steel
-- Gate, What's in That Brew?, Suppressing the Elements, To Conquest Hold, For Posterity, Jagged Shards,
-- Elixir of Pain and Elixir of Agony (both also free on 2.4.3), Gammerita, Mon! (also on 2.4.3),
-- Observing the Sporelings.
UPDATE quest SET prev_quest_id = 0 WHERE id IN (12683, 11286, 11298, 11311, 12487, 13098, 13136, 501, 509, 7816, 9701);

-- A quest that leads to another made it needed: News From the East, the two taunka quests before Into the
-- Fold, and the three before The Eyes of Skettis (0 on 2.4.3).
UPDATE quest SET next_quest_id = 0 WHERE (id, next_quest_id) IN ((11501, 11157), (11977, 11978), (11979, 11978), (10862, 10847), (10863, 10847), (10908, 10847));

-- The Poison Water chain is the Tauren's, as on 1.12 (748 is already).
UPDATE quest SET required_races = 32 WHERE id IN (748, 756, 759);

-- Fine Gold Thread replaces a lost thread: it can be done again.
UPDATE quest SET special_flags = special_flags | 1 WHERE id = 4785;

-- Again Into the Great Ossuary: the shaman's way to another Divination Scryer had no giver. Sagorne
-- Creststrider offers it after The Darkreaver Menace, as often as needed.
UPDATE quest SET prev_quest_id = 8258, special_flags = special_flags | 1 WHERE id = 7669;
INSERT IGNORE INTO quest_starter_creature (creature_def_id, quest_id) VALUES (13417, 7669);
INSERT IGNORE INTO quest_finisher_creature (creature_def_id, quest_id) VALUES (13417, 7669);

-- Beer Basted Boar Ribs asks for no cooking (1.12 and 2.4.3).
UPDATE quest SET required_skill = 0, required_skill_value = 0 WHERE id = 384;

-- Every Troll Patrol puts On Patrol (51573) on its taker, which Congratulations! (12604) asks for; only one
-- of the three did.
UPDATE quest SET source_spell = 51573 WHERE id IN (12501, 12563) AND source_spell = 0;

-- The rings of the Violet Eye are the reward of the quest before, not given with the next one: dropping
-- that quest took the ring away (2.4.3 gives none).
UPDATE quest SET source_item_id = 0, source_item_count = 0 WHERE id IN (10725, 10738);

-- A Bear of an Appetite: the fish lies on the ground for Griselda once it is handed in (place from the
-- upstream report).
INSERT IGNORE INTO gameobject_spawn (id, def_id, map, spawn_mask, x, y, z, orientation, rotation_0, rotation_1, rotation_2, rotation_3, respawn_min_seconds, respawn_max_seconds, phase_mask) VALUES
    (9616000, 188504, 571, 1, 4113.74, -4735.37, 100.79, 0, 0, 0, 0, 1, -60, -60, 1);
UPDATE quest SET complete_script = 12279 WHERE id = 12279 AND complete_script = 0;
DELETE FROM db_script WHERE kind = 'quest_end' AND id = 12279;
INSERT INTO db_script (kind, id, step, delay, command, data_long_1, data_long_2, comment) VALUES
    ('quest_end', 12279, 1, 1000, 9, 9616000, 30, 'A Bear of an Appetite - the Northern Salmon is laid down');

-- The map's marks for Enchanted Thorium Platemail: Volume II, Falrin's Vendetta and The Instigator's
-- Enchantment stood in Silverpine, far from Dire Maul. One mark each, at the gate of Dire Maul's library wing in Feralas
-- (AreaTrigger.dbc 3189; WorldMapArea.dbc 121).
DELETE FROM quest_poi_point WHERE quest_id IN (7650, 8949, 8950);
DELETE FROM quest_poi WHERE quest_id IN (7650, 8949, 8950);
INSERT INTO quest_poi (quest_id, id, objective_index, map_id, world_map_area_id, floor, priority, flags) VALUES
    (7650, 0, -1, 1, 121, 0, 0, 1),
    (8949, 0, -1, 1, 121, 0, 0, 1),
    (8950, 0, -1, 1, 121, 0, 0, 1);
INSERT INTO quest_poi_point (quest_id, poi_id, idx, x, y) VALUES (7650, 0, 0, -3521, 1069), (8949, 0, 0, -3521, 1069), (8950, 0, 0, -3521, 1069);

-- Mount Hyjal's gate asks for level 70 on 3.3.5a and said 65.
UPDATE area_trigger_teleport SET failed_text = 'You must be at least level 70 and in a raid group to enter.' WHERE area_trigger_id = 4319;
