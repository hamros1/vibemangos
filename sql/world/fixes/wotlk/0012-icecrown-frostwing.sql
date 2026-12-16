UPDATE creature_def
SET script_name = CASE id
    WHEN 37918 THEN 'npc_wrath_dreamwalker_column'
    WHEN 38068 THEN 'npc_wrath_dreamwalker_mana_void'
    WHEN 37186 THEN 'npc_wrath_sindragosa_frost_bomb'
    WHEN 38186 THEN 'npc_wrath_dreamwalker_side_portal'
    WHEN 38429 THEN 'npc_wrath_dreamwalker_side_portal'
    WHEN 37491 THEN 'npc_wrath_captain_arnath'
    WHEN 37493 THEN 'npc_wrath_captain_brandon'
    WHEN 37494 THEN 'npc_wrath_captain_grondel'
    WHEN 37495 THEN 'npc_wrath_captain_rupert'
END
WHERE id IN (37918, 38068, 37186, 38186, 38429, 37491, 37493, 37494, 37495) AND script_name = '';

UPDATE gameobject_def SET script_name = 'go_icecrown_scourge_transporter' WHERE id = 202246 AND script_name = '';

INSERT IGNORE INTO area_trigger_script (area_trigger_id, script_name) VALUES
(5616, 'icecrown_begin_frostwing'),
(5617, 'icecrown_begin_frostwing'),
(5618, 'icecrown_begin_frostwing'),
(5749, 'icecrown_begin_frostwing'),
(5604, 'icecrown_sindragosa_lair'),
(5623, 'icecrown_sindragosa_lair');
