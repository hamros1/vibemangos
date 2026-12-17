-- 3.3.5a: the tabard vendors make a lost tabard again (menu 9832; the Create spells are the client's, the options
-- TrinityCore 3.3.5's).
DELETE FROM `db_script` WHERE `kind` = 'gossip' AND `id` BETWEEN 8600001 AND 8600010;
INSERT INTO `db_script` (`kind`, `id`, `step`, `command`, `data_long_1`, `data_flags`, `comment`) VALUES
    ('gossip', 8600001, 0, 15, 54974, 10, 'Blood Knight Tabard'),
    ('gossip', 8600002, 0, 15, 54976, 10, 'Tabard of the Hand'),
    ('gossip', 8600003, 0, 15, 55008, 10, 'Tabard of the Protector'),
    ('gossip', 8600004, 0, 15, 54977, 10, 'Green Trophy Tabard of the Illidari'),
    ('gossip', 8600005, 0, 15, 54982, 10, 'Purple Trophy Tabard of the Illidari'),
    ('gossip', 8600006, 0, 15, 62768, 10, 'Tabard of Summer Skies'),
    ('gossip', 8600007, 0, 15, 62769, 10, 'Tabard of Summer Flames'),
    ('gossip', 8600008, 0, 15, 58194, 10, 'Loremaster''s Colors'),
    ('gossip', 8600009, 0, 15, 58224, 10, 'Tabard of the Explorer'),
    ('gossip', 8600010, 0, 15, 55006, 10, 'Tabard of the Achiever');
UPDATE `gossip_menu_option` SET `action_script_id` = 8600000 + `id` WHERE `menu_id` = 9832 AND `id` BETWEEN 1 AND 10;
