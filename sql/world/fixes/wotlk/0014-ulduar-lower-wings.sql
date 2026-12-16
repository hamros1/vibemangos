-- The siege, Formation Grounds, Antechamber and entrance to the Keeper wings.
UPDATE instance_template SET script_name = 'wrath_ulduar'
WHERE map = 603 AND script_name = '';

UPDATE creature_def
SET npc_flags = npc_flags | 16777216, script_name = 'npc_wrath_ulduar_siege_vehicle'
WHERE id IN (33060, 33062, 33109, 33167) AND script_name = '';

-- The mechanic enters the Demolisher through its separately controlled seat.
UPDATE creature_def SET unit_flags = unit_flags & ~33554432
WHERE id = 33167 AND script_name = 'npc_wrath_ulduar_siege_vehicle';

INSERT IGNORE INTO vehicle_accessory
(creature_def_id, seat, accessory_creature_def_id, minion, summon_type, summon_timer_ms, description)
VALUES (33114, 1, 33142, 1, 3, 30000, 'Leviathan turret'),
       (33114, 2, 33143, 1, 3, 30000, 'Leviathan overload device');

UPDATE gameobject_def SET script_name = 'go_wrath_razorscale_harpoon'
WHERE id IN (194519, 194541, 194542, 194543) AND script_name = '';

-- The expedition's native summon placement is the players' entry point to the fight.
INSERT IGNORE INTO creature_spawn (id, def_id, map, spawn_mask, x, y, z, orientation)
VALUES (9299300, 33210, 603, 3, 585.667, -104.448, 391.6, 1.51844);

UPDATE gameobject_def SET script_name = 'go_wrath_ulduar_teleporter'
WHERE id = 194569 AND script_name = '';

UPDATE creature_def
SET script_name = CASE id
    WHEN 32933 THEN 'npc_wrath_kologarn_left_arm'
    WHEN 32934 THEN 'npc_wrath_kologarn_right_arm'
    ELSE 'npc_wrath_kologarn_focused_eyebeam'
END
WHERE id IN (32933, 32934, 33632, 33802) AND script_name = '';

UPDATE creature_def
SET script_name = CASE id
    WHEN 32958 THEN 'npc_wrath_assembly_lightning_elemental'
    WHEN 33051 THEN 'npc_wrath_assembly_summoning_rune'
    WHEN 33705 THEN 'npc_wrath_assembly_rune_of_power'
END
WHERE id IN (32958, 33051, 33705) AND script_name = '';
