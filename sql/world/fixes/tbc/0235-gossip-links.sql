-- Gossip options that led nowhere, though the menu they open is here: Brewfest's Tapper Swindlekeg, Darnassus'
-- directions, the priestesses' word on the blight, Thrall's answers. Safe to run twice.
CREATE TEMPORARY TABLE leads (menu_id INT UNSIGNED, id INT UNSIGNED, next_menu INT UNSIGNED, PRIMARY KEY (menu_id, id));
INSERT INTO leads VALUES
    (2352, 0, 3101), (2352, 4, 2325), (2352, 5, 2326), (2352, 7, 3722), (2352, 8, 8221), (2352, 9, 2343),
    (3183, 0, 3241), (3184, 0, 3241), (7829, 0, 7831), (7830, 0, 7829), (8991, 2, 9023), (8999, 0, 9026),
    (8999, 1, 9000), (8999, 2, 9001), (8999, 3, 9002), (8999, 4, 9559), (8999, 5, 9017), (9000, 0, 9026),
    (9000, 1, 9001), (9000, 2, 9002), (9000, 3, 9559), (9000, 4, 9017), (9001, 0, 9026), (9001, 1, 9000),
    (9001, 2, 9002), (9001, 3, 9559), (9001, 4, 9017), (9002, 0, 9026), (9002, 1, 9000), (9002, 2, 9001),
    (9002, 3, 9559), (9002, 4, 9017), (9017, 0, 9026), (9017, 1, 9000), (9017, 2, 9001), (9017, 3, 9002),
    (9017, 4, 9559), (9026, 0, 9000), (9026, 1, 9001), (9026, 2, 9002), (9026, 3, 9559), (9026, 4, 9017),
    (9559, 0, 9026), (9559, 1, 9000), (9559, 2, 9001), (9559, 3, 9002), (9559, 4, 9017);
UPDATE gossip_menu_option o JOIN leads l ON l.menu_id = o.menu_id AND l.id = o.id
SET o.action_menu_id = l.next_menu WHERE o.action_menu_id = 0 AND o.action_script_id = 0;
DROP TEMPORARY TABLE leads;
INSERT IGNORE INTO point_of_interest (id, x, y, icon, flags, data, icon_name) VALUES
    (130, 5857, 595.421, 7, 99, 0, 'Dalaran Sunreaver''s Sanctuary'),
    (451, 1174.56, -4292.92, 7, 75, 0, 'Goblin Brewfest Souvenirs'),
    (452, 1282.99, -4410.59, 7, 75, 0, 'Goblin Brewfest Ram Racing'),
    (453, 1473.56, -4211.43, 7, 75, 0, 'Brew of the Month Club, Orgrimmar');
CREATE TEMPORARY TABLE flags (menu_id INT UNSIGNED, id INT UNSIGNED, flag INT UNSIGNED, PRIMARY KEY (menu_id, id));
INSERT INTO flags VALUES
    (2352, 0, 89), (2352, 4, 93), (2352, 5, 94), (2352, 7, 96), (2352, 8, 97), (8999, 2, 451),
    (8999, 3, 452), (8999, 4, 453), (9000, 1, 451), (9000, 2, 452), (9000, 3, 453), (9001, 2, 452),
    (9001, 3, 453), (9002, 2, 451), (9002, 3, 453), (9017, 2, 451), (9017, 3, 452), (9017, 4, 453),
    (9026, 1, 451), (9026, 2, 452), (9026, 3, 453), (9559, 2, 451), (9559, 3, 452);
UPDATE gossip_menu_option o JOIN flags f ON f.menu_id = o.menu_id AND f.id = o.id
SET o.action_point_of_interest_id = f.flag WHERE o.action_point_of_interest_id = 0;
DROP TEMPORARY TABLE flags;
