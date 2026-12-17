-- One Alien Egg lies in the Thousand Needles at a time, in one of its places (AzerothCore issue 13474; upstream only).
INSERT IGNORE INTO pool (id, max_active, description) VALUES (60001, 1, 'Thousand Needles - Alien Egg');
INSERT IGNORE INTO pool_gameobject (gameobject_spawn_id, pool_id, chance_percent, description)
SELECT id, 60001, 0, 'Alien Egg' FROM gameobject_spawn WHERE def_id = 175565;

-- The Idol of Brutality is Magistrate Barthilas's, bound when picked up: the one such thing in the lists of world drops
-- (AzerothCore issue 8670).
DELETE FROM loot WHERE item_id = 23198 AND NOT (source = 'creature' AND loot_id IN (10435, 1010435));
