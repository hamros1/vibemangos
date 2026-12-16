INSERT IGNORE INTO spell_script (spell_id,script_name) VALUES
    (63791,'spell_wrath_tournament_stabled_mount'),(63792,'spell_wrath_tournament_stabled_mount'),
    (63663,'spell_wrath_tournament_stabled_mount'),(62575,'spell_wrath_tournament_shield_breaker'),
    (62960,'spell_wrath_tournament_training_charge');

INSERT IGNORE INTO gossip_menu_option
    (menu_id,id,option_icon,option_text,option_id,npc_flag,action_menu_id,condition_id) VALUES
    (10398,0,0,'Show me how to practice Thrust.',1,1,-1,1001065),
    (10402,0,0,'Show me how to practice Shield-Breaker.',1,1,-1,1001065);
