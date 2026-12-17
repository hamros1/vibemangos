-- Blacksmithing plans of Blackrock Depths: eight places, the plans for Dark Iron Mail on four and for Dark Iron Shoulders on
-- four, one of them in use (AzerothCore a7575dce, the places as in our 1.12 table; upstream only for the one).
INSERT IGNORE INTO pool (id, max_active, description) VALUES (60000, 1, 'Blackrock Depths - Blacksmithing Plans');
INSERT IGNORE INTO pool_gameobject (gameobject_spawn_id, pool_id, chance_percent, description) VALUES
    (2300118, 60000, 0, 'Plans: Dark Iron Mail'),
    (2300119, 60000, 0, 'Plans: Dark Iron Mail'),
    (2300120, 60000, 0, 'Plans: Dark Iron Mail'),
    (2300121, 60000, 0, 'Plans: Dark Iron Mail'),
    (2300122, 60000, 0, 'Plans: Dark Iron Shoulders'),
    (2300123, 60000, 0, 'Plans: Dark Iron Shoulders'),
    (2300124, 60000, 0, 'Plans: Dark Iron Shoulders'),
    (2300125, 60000, 0, 'Plans: Dark Iron Shoulders');
