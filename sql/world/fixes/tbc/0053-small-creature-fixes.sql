-- One Alien Egg lies in the Thousand Needles at a time, in one of its places (AzerothCore issue 13474; upstream only).
INSERT IGNORE INTO pool (id, max_active, description) VALUES (60001, 1, 'Thousand Needles - Alien Egg');
INSERT IGNORE INTO pool_gameobject (gameobject_spawn_id, pool_id, chance_percent, description)
SELECT id, 60001, 0, 'Alien Egg' FROM gameobject_spawn WHERE def_id = 175565;

-- The cats of Silvermoon stroll (CMaNGOS issue 3773; upstream only).
UPDATE creature_spawn SET movement_type = 1, wander_distance = 5
WHERE id IN (40350, 40362, 40363, 40364) AND def_id = 6368 AND movement_type = 0;

-- The Tempest-Forge Patroller calls the packs beside him, 10 to 15 yards off (CMaNGOS issue 4099, after a video).
UPDATE creature_def SET call_for_help = 15 WHERE id IN (19166, 21543) AND call_for_help = 0;

-- The Shattered Hand Heathen thrashes like the Brawler beside him (AzerothCore issue 19908, after Wowhead's TBC page).
INSERT IGNORE INTO creature_ai_event
    (id, creature_def_id, event_type, event_chance, action_1_type, action_1_param_1, action_1_param_3, comment, position)
VALUES
    (17420900, 17420, 4, 100, 11, 8876, 34, 'Shattered Hand Heathen - Cast Thrash on Aggro', 4);

-- Heroic Blackheart the Inciter strikes for up to 4,990, as Wowhead's bestiary had him (CMaNGOS issue 4087): the multiplier
-- here was half again above his neighbours'.
UPDATE creature_def SET damage_multiplier = 10 WHERE id = 20637 AND damage_multiplier > 14;

-- The Idol of Brutality is Magistrate Barthilas's, bound when picked up: the one such thing in the lists of world drops
-- (AzerothCore issue 8670).
DELETE FROM loot WHERE item_id = 23198 AND NOT (source = 'creature' AND loot_id IN (10435, 1010435));

-- The calls to the concerts begin 12 minutes before them and end as they start (CMaNGOS issue 1669): at 24 minutes they
-- went on into the show.
UPDATE game_event SET length = 12 WHERE id IN (57, 59, 61) AND length = 24;

-- Festival Dumplings (Dim Sum) go together with other food and drink, as in 1.12, whose table has them in neither group
-- (AzerothCore issue 26350).
DELETE FROM spell_group_spell WHERE spell_id = 26263 AND spell_group_id IN (1, 2);
