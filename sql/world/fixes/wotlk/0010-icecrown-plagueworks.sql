UPDATE creature_def
SET script_name = 'npc_wrath_rotface_sticky_ooze'
WHERE id = 37006 AND script_name = '';

UPDATE creature_def
SET script_name = 'npc_wrath_festergut_goo_stalker'
WHERE id = 38556 AND script_name = '';

UPDATE creature_def
SET script_name = 'npc_wrath_putricide_puddle'
WHERE id = 37690 AND script_name = '';

UPDATE creature_def
SET script_name = 'npc_wrath_putricide_gas_bomb'
WHERE id = 38159 AND script_name = '';

UPDATE creature_def
SET script_name = 'npc_wrath_putricide_abomination'
WHERE id IN (37672, 38285) AND script_name = '';

UPDATE gameobject_def
SET script_name = 'go_icecrown_plague_valve'
WHERE id IN (201615, 201616) AND script_name = '';

UPDATE gameobject_def
SET script_name = 'go_icecrown_scourge_transporter'
WHERE id = 202235 AND script_name = '';

UPDATE gameobject_def
SET script_name = 'go_icecrown_drink_me'
WHERE id = 201584 AND script_name = '';

INSERT IGNORE INTO area_trigger_script (area_trigger_id, script_name) VALUES
(5698, 'icecrown_rise_portal'),
(5649, 'icecrown_clear_coldflame_jets'),
(5647, 'icecrown_plague_airlock');
