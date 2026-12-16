-- Icecrown Citadel: the rows the scripts of its weekly quests and its lesser foes need (icecrownweeklies.d,
-- icecrowntrash.d). Plain UPDATE, REPLACE and DELETE: to run it twice changes nothing.
START TRANSACTION;

-- The Deathbound Wards sleep as stone until a Spirit Alarm sounds; their script casts what their events did.
UPDATE creature_def SET script_name = 'npc_icecrown_deathbound_ward' WHERE id = 37007;
DELETE FROM creature_ai_event WHERE creature_def_id = 37007;

-- The Empowering Blood Orbs open to the raid as their pack of Darkfallen turns on it.
UPDATE gameobject_def SET script_name = 'go_icecrown_empowering_orb' WHERE id = 201741;

-- Where the raid walks beneath the Nerub'ar Broodkeepers, and where it reaches the Crimson Hall (Blood Quickening).
REPLACE INTO area_trigger_script (area_trigger_id, script_name) VALUES
    (5611, 'icecrown_broodkeepers'),
    (5612, 'icecrown_broodkeepers'),
    (5729, 'icecrown_crimson_hall_reached');

-- Sindragosa holds her essence only if the raid's Life Crystals preserved it (Respite for a Tormented Soul).
REPLACE INTO world_condition (id, type, value_1, value_2, value_3, value_4, flags, comment) VALUES
    (9371001, 18, 6310001, 0, 0, 0, 0, 'Icecrown Citadel: Sindragosa''s essence was preserved');
UPDATE loot SET condition_id = 9371001
    WHERE source = 'creature' AND loot_id IN (1036853, 1038265, 1038266, 1038267) AND item_id IN (51026, 51027);
COMMIT;
