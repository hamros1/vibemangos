UPDATE creature_def SET script_name = 'npc_wrath_last_rites_thassarian' WHERE id = 26170 AND script_name = '';
UPDATE creature_def SET script_name = 'npc_wrath_last_rites_valanar' WHERE id = 28189 AND script_name = '';
UPDATE creature_def SET script_name = 'npc_wrath_borean_mammoth_calf' WHERE id = 25850 AND script_name = '';
UPDATE creature_def SET script_name = 'npc_wrath_borean_shortened_magnataur'
WHERE id IN (25432,25434) AND script_name = '';
UPDATE creature_def SET script_name = 'npc_wrath_borean_nerubar_victim' WHERE id = 25284 AND script_name = '';
UPDATE creature_def SET script_name = 'npc_wrath_borean_freed_warsong_captive'
WHERE id IN (25270,25414,25420,25421) AND script_name = '';

UPDATE gameobject_def AS trap JOIN spell_script_target AS target ON target.target_id = trap.id AND target.type = 0
SET trap.script_name = 'go_wrath_borean_caribou_trap'
WHERE target.spell_id = 46085 AND trap.script_name = '';

UPDATE gameobject_def AS trap JOIN spell_script_target AS target ON target.target_id = trap.id AND target.type = 0
SET trap.script_name = 'go_wrath_borean_mammoth_trap'
WHERE target.spell_id = 46201 AND trap.script_name = '';

INSERT IGNORE INTO event_script (event_id,script_name) VALUES (17077,'event_wrath_bloodspore_ruination');

INSERT IGNORE INTO spell_script (spell_id,script_name) VALUES
    (45668,'spell_wrath_borean_shortening_blaster'),(51912,'spell_wrath_borean_shortening_beam');
