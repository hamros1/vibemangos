-- The dated 365-day recurrence drifts after a leap year and ends before midnight.
-- Keep the nightly show on December 31 through the next morning, as in the VMaNGOS fireworks window.
UPDATE game_event SET schedule_type = 11, occurrence = 525600, length = 720
WHERE id = 6 AND description = 'New Year''s Eve';
UPDATE game_event_time SET start_time = '2020-12-31 18:00:00', end_time = '2021-01-01 06:00:00'
WHERE game_event_id = 6;

UPDATE gameobject_def SET script_name = 'go_new_year_cheer_speaker' WHERE id = 180749;

-- Booty Bay already has four speakers. Let the calendar spawn them, as it does the festivity's tables.
UPDATE gameobject_spawn SET respawn_min_seconds = 0, respawn_max_seconds = 0
WHERE def_id = 180749 AND id IN (170991, 170992, 170993, 170994);

-- The January 1, 2006 account also places the show in Stormwind and Thunder Bluff.
-- Their speaker placements come from VMaNGOS 20200301140338_world.sql.
INSERT IGNORE INTO gameobject_spawn
    (id, def_id, map, x, y, z, orientation, rotation_2, rotation_3, respawn_min_seconds, respawn_max_seconds)
VALUES
    (363838, 180749, 0, -8862.08, 653.898, 96.1996, 5.34071, -0.45399, 0.891007, 0, 0),
    (363878, 180749, 0, -8862.22, 583.098, 93.5466, 5.44543, -0.406736, 0.913545, 0, 0),
    (363921, 180749, 0, -9044.08, 412.507, 120.382, 3.89209, -0.930417, 0.366502, 0, 0),
    (363949, 180749, 0, -8983.39, 552.922, 93.8514, 5.84685, -0.216439, 0.976296, 0, 0),
    (370458, 180749, 1, -1096.49, 104.139, 141.721, 2.91469, 0.993571, 0.113208, 0, 0),
    (370473, 180749, 1, -1085.63, -43.5678, 141.442, 2.40855, 0.93358, 0.358368, 0, 0);
INSERT IGNORE INTO game_event_gameobject (gameobject_spawn_id, game_event_id)
SELECT id, 6 FROM gameobject_spawn
WHERE def_id = 180749 AND id IN (363838, 363878, 363921, 363949, 370458, 370473);
