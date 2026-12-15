-- Icecrown Citadel and its first two encounter introductions.
START TRANSACTION;
UPDATE instance_template
SET script_name = 'wrath_icecrown_citadel'
WHERE map = 631 AND script_name = '';

INSERT IGNORE INTO area_trigger_script (area_trigger_id, script_name)
VALUES (5709, 'icecrown_deathwhisper_entrance'), (5732, 'icecrown_marrowgar_entrance');

-- Combat damage drains this encounter's mana pool. The barrier cannot regenerate it between hits.
UPDATE creature_def SET regenerate_stats = regenerate_stats & ~8
WHERE id IN (36855, 38106, 38296, 38297) AND regenerate_stats & 8;
COMMIT;
