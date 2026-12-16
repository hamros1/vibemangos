UPDATE creature_def
SET script_name = CASE id
    WHEN 36633 THEN 'npc_wrath_frozen_throne_ice_sphere'
    WHEN 37799 THEN 'npc_wrath_frozen_throne_vile_spirit'
    WHEN 39190 THEN 'npc_wrath_frozen_throne_vile_spirit'
    WHEN 38757 THEN 'npc_wrath_frozen_throne_defile'
    WHEN 39137 THEN 'npc_wrath_frozen_throne_shadow_trap'
END
WHERE id IN (36633, 37799, 38757, 39137, 39190) AND script_name = '';

INSERT IGNORE INTO area_trigger_script (area_trigger_id, script_name) VALUES
(5718, 'icecrown_frozen_throne_entrance');
