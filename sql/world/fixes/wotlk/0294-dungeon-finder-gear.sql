-- Dungeon Finder thresholds shared by TDB and CMaNGOS WotLK (access_requirement).
-- Fill missing maps and difficulties on existing worlds. Keep any imported requirement.
INSERT IGNORE INTO dungeon_finder_gear (map_id, difficulty, item_level) VALUES
    (574, 1, 180), (575, 1, 180), (576, 1, 180), (578, 1, 180),
    (595, 1, 180), (599, 1, 180), (600, 1, 180), (601, 1, 180),
    (602, 1, 180), (604, 1, 180), (608, 1, 180), (619, 1, 180),
    (632, 0, 200), (632, 1, 200), (650, 0, 200), (650, 1, 200),
    (658, 0, 200), (658, 1, 200), (668, 0, 219), (668, 1, 219);
