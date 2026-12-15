-- Both Tesla Coils are fixed to their platforms. Their imported waypoints repeat the spawn location.
UPDATE creature_spawn
SET movement_type = 0
WHERE map = 533 AND def_id = 16218 AND id IN (5330759, 5330760) AND movement_type = 2;
