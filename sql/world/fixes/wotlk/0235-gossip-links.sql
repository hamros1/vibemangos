-- 83 gossip options led nowhere: their rows came without the menu they open, though the menu and its text are here.
-- Among them the two that stopped quest chains: Shaman Vekjik's (Making Peace, 12573) and Thorim's story of Sif (Sibling
-- Rivalry, 13064); then Dalaran's guards, Brewfest's Tapper Swindlekeg, Captain Torgoley, Chromie and others. And the
-- stable masters' "lost companion", whose menu (9820) had nothing leading to it. Safe to run twice.
CREATE TEMPORARY TABLE leads (menu_id INT UNSIGNED, id INT UNSIGNED, next_menu INT UNSIGNED, PRIMARY KEY (menu_id, id));
INSERT INTO leads VALUES
    (2352, 0, 3101), (2352, 2, 2323), (2352, 3, 2324), (2352, 4, 2325), (2352, 5, 2326), (2352, 6, 4921),
    (2352, 7, 3722), (2352, 8, 8221), (2352, 9, 2343), (2405, 0, 2406), (3183, 0, 3241), (3184, 0, 3241),
    (7769, 0, 7770), (7829, 0, 7831), (7830, 0, 7829), (8886, 0, 8928), (8991, 2, 9023), (8999, 0, 9026),
    (8999, 1, 9000), (8999, 2, 9001), (8999, 3, 9002), (8999, 4, 9559), (8999, 5, 9017), (9000, 0, 9026),
    (9000, 1, 9001), (9000, 2, 9002), (9000, 3, 9559), (9000, 4, 9017), (9001, 0, 9026), (9001, 1, 9000),
    (9001, 2, 9002), (9001, 3, 9559), (9001, 4, 9017), (9002, 0, 9026), (9002, 1, 9000), (9002, 2, 9001),
    (9002, 3, 9559), (9002, 4, 9017), (9017, 0, 9026), (9017, 1, 9000), (9017, 2, 9001), (9017, 3, 9002),
    (9017, 4, 9559), (9026, 0, 9000), (9026, 1, 9001), (9026, 2, 9002), (9026, 3, 9559), (9026, 4, 9017),
    (9038, 0, 9040), (9038, 1, 9041), (9038, 2, 9042), (9038, 3, 9043), (9559, 0, 9026), (9559, 1, 9000),
    (9559, 2, 9001), (9559, 3, 9002), (9559, 4, 9017), (9573, 5, 9704), (9574, 0, 9786), (9574, 4, 9701),
    (9574, 5, 9702), (9586, 0, 9594), (9586, 2, 11277), (9594, 0, 9595), (9595, 0, 9596), (9610, 0, 9611),
    (9678, 0, 9686), (9680, 0, 9681), (9708, 0, 9575), (9754, 0, 9753), (9821, 1, 9820), (9924, 0, 9927),
    (9926, 0, 9925), (9927, 0, 9926), (10097, 1, 10053), (10118, 2, 10136), (10118, 4, 10138), (10170, 1, 10165),
    (10170, 2, 10164), (10170, 3, 10163), (10170, 4, 10161), (10354, 0, 10353), (10996, 0, 10997);
UPDATE gossip_menu_option o JOIN leads l ON l.menu_id = o.menu_id AND l.id = o.id
SET o.action_menu_id = l.next_menu WHERE o.action_menu_id = 0 AND o.action_script_id = 0;
DROP TEMPORARY TABLE leads;
INSERT IGNORE INTO gossip_menu (menu_id, npc_text_id) VALUES (2323, 3018); -- Darnassus' hippogryph master
UPDATE gossip_menu_option SET option_text = 'I''m looking for a lost companion.', option_broadcast_text_id = 0
WHERE menu_id = 9821 AND id = 1;
-- The flags their guides put on the map, and two city directions that were missing.
INSERT IGNORE INTO point_of_interest (id, x, y, icon, flags, data, icon_name) VALUES
    (130, 5857, 595.421, 7, 99, 0, 'Dalaran Sunreaver''s Sanctuary'),
    (451, 1174.56, -4292.92, 7, 75, 0, 'Goblin Brewfest Souvenirs'),
    (452, 1282.99, -4410.59, 7, 75, 0, 'Goblin Brewfest Ram Racing'),
    (453, 1473.56, -4211.43, 7, 75, 0, 'Brew of the Month Club, Orgrimmar');
CREATE TEMPORARY TABLE flags (menu_id INT UNSIGNED, id INT UNSIGNED, flag INT UNSIGNED, PRIMARY KEY (menu_id, id));
INSERT INTO flags VALUES
    (2352, 0, 89), (2352, 2, 91), (2352, 4, 93), (2352, 5, 94), (2352, 7, 96), (2352, 8, 97),
    (8999, 2, 451), (8999, 3, 452), (8999, 4, 453), (9000, 1, 451), (9000, 2, 452), (9000, 3, 453),
    (9001, 2, 452), (9001, 3, 453), (9002, 2, 451), (9002, 3, 453), (9017, 2, 451), (9017, 3, 452),
    (9017, 4, 453), (9026, 1, 451), (9026, 2, 452), (9026, 3, 453), (9559, 2, 451), (9559, 3, 452),
    (10097, 1, 130), (10170, 1, 238), (10170, 2, 238), (10170, 3, 239), (10170, 4, 239);
UPDATE gossip_menu_option o JOIN flags f ON f.menu_id = o.menu_id AND f.id = o.id
SET o.action_point_of_interest_id = f.flag WHERE o.action_point_of_interest_id = 0;
DROP TEMPORARY TABLE flags;
INSERT IGNORE INTO gossip_menu_option
    (menu_id, id, option_icon, option_text, option_id, npc_flag, action_menu_id, action_point_of_interest_id) VALUES
    (2351, 6, 0, 'Inscription', 1, 1, 10015, 0),
    (2352, 11, 0, 'Lexicon of Power', 1, 1, 10205, 0);
