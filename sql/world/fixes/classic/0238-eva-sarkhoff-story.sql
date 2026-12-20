-- The original Scholomance quest guide describes hearing Eva's story before she offers 5382.
-- Finish the existing conversation, and record the choice on the listener rather than on the NPC.
INSERT INTO spell_override
    (id, spell_name, school_mask, attributes, attributes_ex_3, attributes_serverside,
     casting_time_index, duration_index, effect_1, effect_implicit_target_a_1, effect_apply_aura_name_1)
VALUES
    (33031, 'Heard Eva Sarkhoff', 1, 2147483648, 1048576, 2147483648, 1, 21, 6, 1, 4)
ON DUPLICATE KEY UPDATE id = VALUES(id);

INSERT INTO world_condition (id, type, value_1, value_2, flags)
VALUES (7105382, 1, 33031, 0, 0), (7105383, 8, 5382, 0, 1)
ON DUPLICATE KEY UPDATE type = VALUES(type), value_1 = VALUES(value_1), value_2 = VALUES(value_2), flags = VALUES(flags);

INSERT INTO db_script (kind, id, step, command, data_long_1, data_flags, comment)
VALUES ('gossip', 3302, 0, 15, 33031, 6, 'Eva Sarkhoff: the listener finished the story')
ON DUPLICATE KEY UPDATE command = VALUES(command), data_long_1 = VALUES(data_long_1), data_flags = VALUES(data_flags);

UPDATE gossip_menu_option SET action_menu_id = -1, action_script_id = 3302 WHERE menu_id = 3302 AND id = 0;
UPDATE gossip_menu_option SET condition_id = 7105383 WHERE menu_id = 3310 AND id = 0;
UPDATE quest SET required_condition = 7105382 WHERE id = 5382;
