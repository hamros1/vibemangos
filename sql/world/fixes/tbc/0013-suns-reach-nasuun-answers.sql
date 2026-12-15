-- Exarch Nasuun's questions on the Sun's Reach reclamation: the anvil's (24224, shown while the anvil is unbuilt, event
-- 308) led to the Harbor's answer (menu 51002, 24228, shown in the Armory's phase, event 306) and the Harbor's (24227,
-- event 306) to the anvil's (51001, 24225, event 308): each question now has its own answer. (CMaNGOS-tbc's rows too.)
UPDATE gossip_menu_option SET action_menu_id = 51001 WHERE menu_id = 9046 AND id = 1;
UPDATE gossip_menu_option SET action_menu_id = 51002 WHERE menu_id = 9046 AND id = 2;
