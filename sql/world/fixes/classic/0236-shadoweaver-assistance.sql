-- Shadoweaver (3379): Raze lends the Staff of Command and follows the questing player.
UPDATE creature_def SET script_name = 'npc_raze_shadoweaver' WHERE id = 8441;

INSERT INTO world_condition (id, type, value_1, value_2, comment)
VALUES (8337901, 9, 3379, 1, 'Shadoweaver active')
ON DUPLICATE KEY UPDATE type = VALUES(type), value_1 = VALUES(value_1), value_2 = VALUES(value_2),
    comment = VALUES(comment);

INSERT INTO gossip_menu_option (menu_id, id, option_broadcast_text_id, option_id, npc_flag, condition_id)
VALUES (2306, 0, 5306, 1, 1, 8337901)
ON DUPLICATE KEY UPDATE option_broadcast_text_id = VALUES(option_broadcast_text_id),
    option_id = VALUES(option_id), npc_flag = VALUES(npc_flag), condition_id = VALUES(condition_id);

INSERT INTO spell_script (spell_id, script_name) VALUES (12347, 'spell_raze_staff_of_command')
ON DUPLICATE KEY UPDATE script_name = VALUES(script_name);
