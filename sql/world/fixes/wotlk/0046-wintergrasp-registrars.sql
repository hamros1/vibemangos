UPDATE gossip_menu_option SET option_id = 19
WHERE menu_id = 10662 AND id = 0 AND option_broadcast_text_id = 35869 AND option_id = 1;

INSERT IGNORE INTO gossip_menu_option (menu_id, id, option_icon, option_text, option_broadcast_text_id, option_id, npc_flag)
SELECT 10666, id, option_icon, option_text, option_broadcast_text_id, option_id, npc_flag
FROM gossip_menu_option WHERE menu_id = 10662 AND id = 0 AND option_id = 19;
