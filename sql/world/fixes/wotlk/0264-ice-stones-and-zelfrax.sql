-- Midsummer's Striking Back dailies (11917, 11947, 11948, 11952-11954) and Cleansing Witch Hill (11183) asked for creatures
-- nothing brought: the Ice Stones' choice did nothing, and the torch on Witch Hill woke no one. Safe to run twice.
DELETE FROM world_condition WHERE id BETWEEN 9425570 AND 9425575;
INSERT INTO world_condition (id, type, value_1, value_2, value_3, value_4, flags, comment) VALUES
    (9425570, 9, 11917, 0, 0, 0, 0, 'On Striking Back (11917)'),
    (9425571, 9, 11947, 0, 0, 0, 0, 'On Striking Back (11947)'),
    (9425572, 9, 11948, 0, 0, 0, 0, 'On Striking Back (11948)'),
    (9425573, 9, 11952, 0, 0, 0, 0, 'On Striking Back (11952)'),
    (9425574, 9, 11953, 0, 0, 0, 0, 'On Striking Back (11953)'),
    (9425575, 9, 11954, 0, 0, 0, 0, 'On Striking Back (11954)');
UPDATE gossip_menu_option SET condition_id = 9425570, option_text = 'Lay your hand on the Ice Stone.', option_broadcast_text_id = 25218, action_menu_id = -1
WHERE id = 0 AND menu_id IN (9213, 9256, 9257);
UPDATE gossip_menu_option SET condition_id = 9425571, option_text = 'Lay your hand on the Ice Stone.', option_broadcast_text_id = 25218, action_menu_id = -1
WHERE id = 0 AND menu_id IN (9254, 9255, 9258);
UPDATE gossip_menu_option SET condition_id = 9425572, option_text = 'Lay your hand on the Ice Stone.', option_broadcast_text_id = 25218, action_menu_id = -1
WHERE id = 0 AND menu_id IN (9264, 9265);
UPDATE gossip_menu_option SET condition_id = 9425573, option_text = 'Lay your hand on the Ice Stone.', option_broadcast_text_id = 25218, action_menu_id = -1
WHERE id = 0 AND menu_id IN (9266, 9267, 9268);
UPDATE gossip_menu_option SET condition_id = 9425574, option_text = 'Lay your hand on the Ice Stone.', option_broadcast_text_id = 25218, action_menu_id = -1
WHERE id = 0 AND menu_id IN (9269, 9271, 9272);
UPDATE gossip_menu_option SET condition_id = 9425575, option_text = 'Lay your hand on the Ice Stone.', option_broadcast_text_id = 25218, action_menu_id = -1
WHERE id = 0 AND menu_id IN (9273, 9274, 9275, 9276);
UPDATE gameobject_def SET script_name = 'rule_driven' WHERE id IN (
    188049, 188134, 188135, 188137, 188138, 188139, 188143, 188144, 188145, 188146, 188147, 188148, 188149, 188150, 188151, 188152, 188153, 188154);
DELETE FROM creature_rule WHERE kind = 'object' AND owner IN (
    188049, 188134, 188135, 188137, 188138, 188139, 188143, 188144, 188145, 188146, 188147, 188148, 188149, 188150, 188151, 188152, 188153, 188154);
-- The stone's lieutenant, two minutes; the stone is gone until it comes again.
INSERT INTO creature_rule (kind, owner, id, link, event, when_1, action, what_1, what_2, what_3, what_4, target, x, y, z, orientation) VALUES
    ('object', 188049, 0, 1, 62, 9213, 12, 26116, 3, 120000, 0, 8, 4203.16, 1147.51, 8.54913, 2.01831),
    ('object', 188049, 1, 0, 61, 0, 41, 0, 0, 0, 0, 1, 0, 0, 0, 0),
    ('object', 188134, 0, 1, 62, 9254, 12, 26178, 3, 120000, 0, 8, -458.957, 2471.24, 106.895, 5.97983),
    ('object', 188134, 1, 0, 61, 0, 41, 0, 0, 0, 0, 1, 0, 0, 0, 0),
    ('object', 188135, 0, 1, 62, 9255, 12, 26178, 3, 120000, 0, 8, -441.233, 2451.24, 105.241, 2.94271),
    ('object', 188135, 1, 0, 61, 0, 41, 0, 0, 0, 0, 1, 0, 0, 0, 0),
    ('object', 188137, 0, 1, 62, 9256, 12, 26116, 3, 120000, 0, 8, 4228.96, 1167.38, 8.09577, 2.70711),
    ('object', 188137, 1, 0, 61, 0, 41, 0, 0, 0, 0, 1, 0, 0, 0, 0),
    ('object', 188138, 0, 1, 62, 9257, 12, 26116, 3, 120000, 0, 8, 4240.97, 1144.13, 10.0436, 2.7024),
    ('object', 188138, 1, 0, 61, 0, 41, 0, 0, 0, 0, 1, 0, 0, 0, 0),
    ('object', 188139, 0, 1, 62, 9258, 12, 26178, 3, 120000, 0, 8, -463.071, 2454.06, 102.003, 0.519758),
    ('object', 188139, 1, 0, 61, 0, 41, 0, 0, 0, 0, 1, 0, 0, 0, 0),
    ('object', 188143, 0, 1, 62, 9264, 12, 26204, 3, 120000, 0, 8, -12199.2, 893.045, 1.3433, 1.3433),
    ('object', 188143, 1, 0, 61, 0, 41, 0, 0, 0, 0, 1, 0, 0, 0, 0),
    ('object', 188144, 0, 1, 62, 9265, 12, 26204, 3, 120000, 0, 8, -12176.8, 860.724, 19.7635, -1.84976),
    ('object', 188144, 1, 0, 61, 0, 41, 0, 0, 0, 0, 1, 0, 0, 0, 0),
    ('object', 188145, 0, 1, 62, 9266, 12, 26214, 3, 120000, 0, 8, -6631.12, -661.678, 234.804, 0.5),
    ('object', 188145, 1, 0, 61, 0, 41, 0, 0, 0, 0, 1, 0, 0, 0, 0),
    ('object', 188146, 0, 1, 62, 9267, 12, 26214, 3, 120000, 0, 8, -6607.44, -648.12, 235.142, 3.40001),
    ('object', 188146, 1, 0, 61, 0, 41, 0, 0, 0, 0, 1, 0, 0, 0, 0),
    ('object', 188147, 0, 1, 62, 9268, 12, 26214, 3, 120000, 0, 8, -6620.22, -631.247, 234.566, 4.944),
    ('object', 188147, 1, 0, 61, 0, 41, 0, 0, 0, 0, 1, 0, 0, 0, 0),
    ('object', 188148, 0, 1, 62, 9269, 12, 26215, 3, 120000, 0, 8, -6439.84, 215.266, 5.14465, 3.77688),
    ('object', 188148, 1, 0, 61, 0, 41, 0, 0, 0, 0, 1, 0, 0, 0, 0),
    ('object', 188149, 0, 1, 62, 9271, 12, 26215, 3, 120000, 0, 8, -6424.71, 190.183, 7.24113, 0.689485),
    ('object', 188149, 1, 0, 61, 0, 41, 0, 0, 0, 0, 1, 0, 0, 0, 0),
    ('object', 188150, 0, 1, 62, 9272, 12, 26215, 3, 120000, 0, 8, -6395.99, 204.005, 4.29302, 2.75155),
    ('object', 188150, 1, 0, 61, 0, 41, 0, 0, 0, 0, 1, 0, 0, 0, 0),
    ('object', 188151, 0, 1, 62, 9273, 12, 26216, 3, 120000, 0, 8, -153.333, 1142.61, 41.4977, 0.898327),
    ('object', 188151, 1, 0, 61, 0, 41, 0, 0, 0, 0, 1, 0, 0, 0, 0),
    ('object', 188152, 0, 1, 62, 9274, 12, 26216, 3, 120000, 0, 8, -349.365, 1135.74, 40.7126, 2.44833),
    ('object', 188152, 1, 0, 61, 0, 41, 0, 0, 0, 0, 1, 0, 0, 0, 0),
    ('object', 188153, 0, 1, 62, 9275, 12, 26216, 3, 120000, 0, 8, -133.914, 1199.37, 41.5145, 4.36586),
    ('object', 188153, 1, 0, 61, 0, 41, 0, 0, 0, 0, 1, 0, 0, 0, 0),
    ('object', 188154, 0, 1, 62, 9276, 12, 26216, 3, 120000, 0, 8, -355.553, 1204.58, 40.3496, 1.81568),
    ('object', 188154, 1, 0, 61, 0, 41, 0, 0, 0, 0, 1, 0, 0, 0, 0);
-- The Witchbane Torch's event (15452) lit the cauldron and cast Jarl's beam, then moved a Zelfrax that never came: he does now,
-- between the two, and says his lines.
DELETE FROM db_script WHERE kind = 'event' AND id = 15452 AND step > 2;
INSERT INTO db_script (kind, id, step, delay, command, data_long_1, data_long_2, buddy_creature_def_id, search_radius, data_flags,
    x, y, z, orientation, comment) VALUES
    ('event', 15452, 3, 15000, 10, 23864, 300000, 0, 0, 0, -2984.98, -3853.72, 45.7142, 5.44525, 'Zelfrax comes'),
    ('event', 15452, 4, 25000, 3, 0, 0, 23864, 50, 0, -2966.32, -3873.33, 33.222, 5.45, 'Move In'),
    ('event', 15452, 5, 38000, 5, 59, 768, 23864, 50, 7, 0, 0, 0, 0, 'Remove Flags'),
    ('event', 15452, 6, 38500, 26, 0, 0, 23864, 50, 3, 0, 0, 0, 0, 'Zelfrax attacks who woke him');
UPDATE creature_def SET script_name = 'rule_driven' WHERE id = 23864;
DELETE FROM creature_rule WHERE (kind = 'creature' AND owner = 23864) OR (kind = 'list' AND owner = 2386400);
INSERT INTO creature_rule (kind, owner, id, event, when_1, when_2, action, what_1, target) VALUES
    ('creature', 23864, 0, 54, 0, 0, 80, 2386400, 1),
    ('list', 2386400, 0, 0, 1000, 1000, 1, 0, 1),
    ('list', 2386400, 1, 0, 5000, 5000, 1, 1, 1);
REPLACE INTO creature_rule_text (creature_def_id, text_group, position, broadcast_text_id) VALUES
    (23864, 0, 0, 22370), (23864, 1, 0, 22371);
