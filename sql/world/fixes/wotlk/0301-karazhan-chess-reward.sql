-- The Dust Covered Chest appears after the Chess Event, as in the CMaNGOS WotLK Karazhan data.
UPDATE gameobject_spawn SET respawn_min_seconds = -86400, respawn_max_seconds = -86400
    WHERE map = 532 AND def_id = 185119;
