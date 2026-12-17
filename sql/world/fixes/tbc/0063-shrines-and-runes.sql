-- Placements that code here looks up and did not find. Safe to run twice.

-- Arathi Basin's runes: each of the five places shows one of its three (speed, food, berserking), as on 1.12.1, whose groups
-- these are. Without them all three lay there together.
INSERT IGNORE INTO pool (id, max_active, description) VALUES
    (47501, 1, 'Arathi Basin - Speed/Food/Berserk Buff - Stables'),
    (47502, 1, 'Arathi Basin - Speed/Food/Berserk Buff - Gold Mine'),
    (47503, 1, 'Arathi Basin - Speed/Food/Berserk Buff - Blacksmith'),
    (47504, 1, 'Arathi Basin - Speed/Food/Berserk Buff - Lumber Mill'),
    (47505, 1, 'Arathi Basin - Speed/Food/Berserk Buff - Farm');
INSERT IGNORE INTO pool_gameobject (gameobject_spawn_id, pool_id, chance_percent, description) VALUES
    (5290303, 47501, 0, 'Arathi Basin - rune'),
    (5290308, 47501, 0, 'Arathi Basin - rune'),
    (5290312, 47501, 0, 'Arathi Basin - rune'),
    (5290304, 47502, 0, 'Arathi Basin - rune'),
    (5290309, 47502, 0, 'Arathi Basin - rune'),
    (5290314, 47502, 0, 'Arathi Basin - rune'),
    (5290302, 47503, 0, 'Arathi Basin - rune'),
    (5290307, 47503, 0, 'Arathi Basin - rune'),
    (5290311, 47503, 0, 'Arathi Basin - rune'),
    (5290301, 47504, 0, 'Arathi Basin - rune'),
    (5290306, 47504, 0, 'Arathi Basin - rune'),
    (5290310, 47504, 0, 'Arathi Basin - rune'),
    (5290300, 47505, 0, 'Arathi Basin - rune'),
    (5290305, 47505, 0, 'Arathi Basin - rune'),
    (5290313, 47505, 0, 'Arathi Basin - rune');

-- Northpass Tower's shrines of Lordaeron's Blessing, one for each side: the capture of the tower raises the holder's
-- (`dmangos.world.events.worldpvp`, by these numbers), and neither was placed.
INSERT IGNORE INTO gameobject_spawn (id, def_id, map, spawn_mask, x, y, z, orientation, rotation_0, rotation_1, rotation_2, rotation_3, respawn_min_seconds, respawn_max_seconds, phase_mask) VALUES
    (80004, 181955, 0, 1, 3167.5, -4356.2402, 138.821, 1.693, 0, 0, 0, 1, -180, -180, 1),
    (80005, 181682, 0, 1, 3167.72, -4355.9102, 138.785, 1.693, 0, 0, 0, 1, -180, -180, 1);
