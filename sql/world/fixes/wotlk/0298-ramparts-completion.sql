-- DungeonEncounter.dbc 396/397, Vazruden the Herald. The rider's death alone does not finish the event.
-- Credit type 2 completes the Dungeon Finder run when the instance script records the finale's encounter bit.
UPDATE instance_encounter SET credit_type = 2, credit_entry = 0 WHERE id IN (396, 397);

-- The two Reinforced Fel Iron Chests are script-spawned rewards, as in the CMaNGOS WotLK data.
UPDATE gameobject_spawn SET respawn_min_seconds = -600, respawn_max_seconds = -600
    WHERE map = 543 AND def_id IN (185168, 185169);
-- The script makes the chest appear when it can be looted.
UPDATE gameobject_def SET flags = flags & ~16 WHERE id IN (185168, 185169);
