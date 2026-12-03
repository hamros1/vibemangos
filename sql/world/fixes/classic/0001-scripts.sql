-- What Classic-DB lacks, applied after each import (tools/world/import.py --fixes). Safe to run again.

-- Jeziba introduces the nearby catalogue after the player accepts quest 5164.
SET @dmangos_jeziba_scene = EXISTS (
    SELECT 1 FROM quest WHERE id = 5164 AND start_script = 0
) AND NOT EXISTS (
    SELECT 1 FROM db_script WHERE kind = 'quest_start' AND id = 5164
);

INSERT INTO db_script
    (kind, id, step, delay, command, data_long_1, buddy_creature_def_id, search_radius, data_flags, data_int_1, comment)
SELECT 'quest_start', 5164, 1, 1000, 36, 0, 176192, 10, 1025, 0, 'Jeziba faces the catalogue'
WHERE @dmangos_jeziba_scene
UNION ALL
SELECT 'quest_start', 5164, 2, 2000, 0, 0, 0, 0, 0, 6332, 'Jeziba addresses the player'
WHERE @dmangos_jeziba_scene
UNION ALL
SELECT 'quest_start', 5164, 3, 3000, 1, 25, 0, 0, 0, 0, 'Jeziba points at the catalogue'
WHERE @dmangos_jeziba_scene
UNION ALL
SELECT 'quest_start', 5164, 4, 5000, 36, 1, 0, 0, 4, 0, 'Jeziba returns to her original facing'
WHERE @dmangos_jeziba_scene;

UPDATE quest SET start_script = 5164 WHERE id = 5164 AND start_script = 0 AND @dmangos_jeziba_scene;

-- Both Lava Bomb spells leave the same Conflagration trap in Molten Core.
UPDATE gameobject_def SET script_name = 'go_magmadar_lava_bomb'
WHERE id = 177704 AND script_name = '';

-- The Relic Bundle starts the battle, whose redeemed Joseph starts the reunion.
UPDATE gameobject_def SET script_name = 'go_darrowshire_relic_bundle'
WHERE id = 177526 AND script_name = '';

UPDATE creature_def SET script_name = 'npc_darrowshire_controller'
WHERE id = 15384 AND script_name = '';

UPDATE creature_def SET script_name = 'npc_darrowshire_combatant'
WHERE id IN (10937, 10938, 10939, 10944, 10948, 10949, 10950, 10954) AND script_name = '';

UPDATE creature_def SET script_name = 'npc_darrowshire_joseph'
WHERE id = 10936 AND script_name = '';

UPDATE creature_def SET script_name = 'npc_darrowshire_pamela'
WHERE id = 10926 AND script_name = '';
