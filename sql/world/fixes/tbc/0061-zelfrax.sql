-- Cleansing Witch Hill ends with the Witchbane Torch (event 15452): it lit the cauldron and cast Jarl's beam, then moved a Zelfrax
-- that never came. He comes between the two, and attacks who woke him.
DELETE FROM db_script WHERE kind = 'event' AND id = 15452 AND step > 2;
INSERT INTO db_script (kind, id, step, delay, command, data_long_1, data_long_2, buddy_creature_def_id, search_radius, data_flags,
    x, y, z, orientation, comment) VALUES
    ('event', 15452, 3, 15000, 10, 23864, 300000, 0, 0, 0, -2984.98, -3853.72, 45.7142, 5.44525, 'Zelfrax comes'),
    ('event', 15452, 4, 25000, 3, 0, 0, 23864, 50, 0, -2966.32, -3873.33, 33.222, 5.45, 'Move In'),
    ('event', 15452, 5, 38000, 5, 46, 768, 23864, 50, 7, 0, 0, 0, 0, 'Remove Flags'),
    ('event', 15452, 6, 38500, 26, 0, 0, 23864, 50, 3, 0, 0, 0, 0, 'Zelfrax attacks who woke him');
