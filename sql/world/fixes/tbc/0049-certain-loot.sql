-- A Darkmoon prize holds one thing, always: its rows were rolled each by itself, so most Lesser Prizes opened empty and some
-- held two things. One group, the shares kept (AzerothCore f0c4bc57; upstream only).
UPDATE loot SET group_id = 1, chance_percent = chance_percent * 100 / 97.8
WHERE source = 'item' AND loot_id = 19296 AND group_id IN (0, 9);
UPDATE loot SET group_id = 1, chance_percent = chance_percent * 100 / 51.9
WHERE source = 'item' AND loot_id = 19297 AND group_id = 0;

-- The Shadowforge Flame Keeper always carries his torch (7332bb54).
UPDATE loot SET chance_percent = 100 WHERE source = 'creature' AND loot_id IN (9956, 1009956) AND item_id = 11885;

-- A Steeljaw Snapper's skin gives one leather or hide, and its scale beside (283f3ae9).
UPDATE loot SET group_id = 1 WHERE source = 'skinning' AND loot_id = 14123 AND item_id IN (4234, 4235, 4304, 8169);
