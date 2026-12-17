-- 3.3.5a: the quests whose quest before is a condition. TrinityCore holds "after either of two", "while another is in
-- the log" and the like in `conditions` (source 19), and its own quest before is then 0: the import took that 0 over the
-- 2.4.3 data's quest, and not the condition. So Covert Ops (1079, 1080), the Orb of Orahil's shards (4962, 4963),
-- Nathanos' Ruse (6146), The Journey Has Just Begun (7493, 7497) and others were open to all. Made with the Conditions
-- class of tools/world/import-trinity.py; conditions from 9,420,000. TrinityCore 3.3.5; our 2.4.3 data agrees on the
-- eighteen it had a quest before for.
REPLACE INTO world_condition (id, `type`, value_1, value_2, value_3, value_4, `flags`, comment) VALUES
    (9420000, 8, 4822, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420001, 8, 2, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420002, 8, 23, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420003, 8, 24, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420004, -1, 9420001, 9420002, 9420003, 0, 0, 'TrinityCore 3.3.5'),
    (9420005, 8, 253, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420006, -3, 9420005, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420007, 9, 253, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420008, -3, 9420007, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420009, 47, 314, 200, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420010, -3, 9420009, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420011, -1, 9420006, 9420008, 9420010, 0, 0, 'TrinityCore 3.3.5'),
    (9420012, 9, 348, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420013, 9, 310, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420014, 9, 409, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420015, 9, 592, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420016, 9, 618, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420017, 9, 8554, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420018, -2, 9420016, 9420017, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420019, 9, 717, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420020, 9, 793, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420021, 9, 812, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420022, 9, 924, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420023, 23, 6637, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420024, -3, 9420023, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420025, 22, 96, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420026, 9, 96, 0, 0, 0, 1, 'TrinityCore 3.3.5'),
    (9420027, -1, 9420025, 9420026, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420028, -1, 9420024, 9420027, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420029, 22, 1062, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420030, 9, 1062, 0, 0, 0, 1, 'TrinityCore 3.3.5'),
    (9420031, -1, 9420029, 9420030, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420032, 8, 1074, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420033, 8, 1077, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420034, -1, 9420032, 9420033, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420035, 9, 1119, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420036, 8, 1301, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420037, -3, 9420036, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420038, 8, 1282, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420039, -3, 9420038, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420040, 9, 1520, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420041, 23, 6635, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420042, -3, 9420041, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420043, 9, 1517, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420044, -1, 9420042, 9420043, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420045, 23, 6636, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420046, -3, 9420045, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420047, 9, 1526, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420048, -1, 9420046, 9420047, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420049, 9, 1712, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420050, 22, 2865, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420051, 9, 2865, 0, 0, 0, 1, 'TrinityCore 3.3.5'),
    (9420052, -1, 9420050, 9420051, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420053, 22, 1275, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420054, 9, 1275, 0, 0, 0, 1, 'TrinityCore 3.3.5'),
    (9420055, -1, 9420053, 9420054, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420056, 23, 10575, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420057, -3, 9420056, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420058, 9, 3909, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420059, 9, 4294, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420060, 9, 4293, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420061, 9, 1799, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420062, 9, 1799, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420063, 8, 1799, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420064, -2, 9420061, 9420062, 9420063, 0, 0, 'TrinityCore 3.3.5'),
    (9420065, 22, 5092, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420066, 9, 5092, 0, 0, 0, 1, 'TrinityCore 3.3.5'),
    (9420067, -1, 9420065, 9420066, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420068, 22, 5096, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420069, 9, 5096, 0, 0, 0, 1, 'TrinityCore 3.3.5'),
    (9420070, -1, 9420068, 9420069, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420071, 8, 925, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420072, 8, 6145, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420073, 8, 14350, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420074, -2, 9420072, 9420073, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420075, 9, 6543, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420076, 9, 6571, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420077, 8, 7021, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420078, 8, 7024, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420079, 8, 6961, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420080, -2, 9420077, 9420078, 9420079, 0, 0, 'TrinityCore 3.3.5'),
    (9420081, 8, 7022, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420082, 8, 7023, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420083, -2, 9420081, 9420082, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420084, 8, 7491, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420085, 8, 24429, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420086, -2, 9420084, 9420085, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420087, 8, 7496, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420088, 8, 24428, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420089, -2, 9420087, 9420088, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420090, 9, 7643, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420091, 15, 49, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420092, 15, 39, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420093, 15, 29, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420094, 12, 12, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420095, 9, 8507, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420096, 9, 8731, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420097, 8, 8962, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420098, 8, 8963, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420099, 8, 8964, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420100, 8, 8965, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420101, -2, 9420097, 9420098, 9420099, 9420100, 0, 'TrinityCore 3.3.5'),
    (9420102, 8, 9327, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420103, 8, 9329, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420104, -2, 9420102, 9420103, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420105, 9, 9472, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420106, 8, 9506, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420107, 8, 9512, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420108, -2, 9420106, 9420107, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420109, 9, 9668, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420110, -3, 9420109, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420111, 8, 9280, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420112, 8, 9369, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420113, -2, 9420111, 9420112, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420114, 9, 10855, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420115, 22, 10897, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420116, 9, 10897, 0, 0, 0, 1, 'TrinityCore 3.3.5'),
    (9420117, -1, 9420115, 9420116, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420118, 22, 10902, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420119, 9, 10902, 0, 0, 0, 1, 'TrinityCore 3.3.5'),
    (9420120, -1, 9420118, 9420119, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420121, 22, 10899, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420122, 9, 10899, 0, 0, 0, 1, 'TrinityCore 3.3.5'),
    (9420123, -1, 9420121, 9420122, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420124, 9, 10916, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420125, 8, 10962, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9420126, 8, 10963, 0, 0, 0, 0, 'TrinityCore 3.3.5');
UPDATE quest SET required_condition = 9420000 WHERE required_condition = 0 AND id IN (171);
UPDATE quest SET required_condition = 9420004 WHERE required_condition = 0 AND id IN (247);
UPDATE quest SET required_condition = 9420011 WHERE required_condition = 0 AND id IN (254);
UPDATE quest SET required_condition = 9420012 WHERE required_condition = 0 AND id IN (349);
UPDATE quest SET required_condition = 9420013 WHERE required_condition = 0 AND id IN (403);
UPDATE quest SET required_condition = 9420014 WHERE required_condition = 0 AND id IN (410, 431);
UPDATE quest SET required_condition = 9420015 WHERE required_condition = 0 AND id IN (593);
UPDATE quest SET required_condition = 9420018 WHERE required_condition = 0 AND id IN (619);
UPDATE quest SET required_condition = 9420019 WHERE required_condition = 0 AND id IN (779);
UPDATE quest SET required_condition = 9420020 WHERE required_condition = 0 AND id IN (795);
UPDATE quest SET required_condition = 9420021 WHERE required_condition = 0 AND id IN (813);
UPDATE quest SET required_condition = 9420022 WHERE required_condition = 0 AND id IN (926);
UPDATE quest SET required_condition = 9420028 WHERE required_condition = 0 AND id IN (972);
UPDATE quest SET required_condition = 9420031 WHERE required_condition = 0 AND id IN (1061);
UPDATE quest SET required_condition = 9420034 WHERE required_condition = 0 AND id IN (1079, 1080);
UPDATE quest SET required_condition = 9420035 WHERE required_condition = 0 AND id IN (1127);
UPDATE quest SET required_condition = 9420037 WHERE required_condition = 0 AND id IN (1282);
UPDATE quest SET required_condition = 9420039 WHERE required_condition = 0 AND id IN (1301);
UPDATE quest SET required_condition = 9420040 WHERE required_condition = 0 AND id IN (1462);
UPDATE quest SET required_condition = 9420044 WHERE required_condition = 0 AND id IN (1463);
UPDATE quest SET required_condition = 9420048 WHERE required_condition = 0 AND id IN (1464);
UPDATE quest SET required_condition = 9420049 WHERE required_condition = 0 AND id IN (1714);
UPDATE quest SET required_condition = 9420052 WHERE required_condition = 0 AND id IN (2864);
UPDATE quest SET required_condition = 9420055 WHERE required_condition = 0 AND id IN (3765);
UPDATE quest SET required_condition = 9420056 WHERE required_condition = 0 AND id IN (4022);
UPDATE quest SET required_condition = 9420057 WHERE required_condition = 0 AND id IN (4023);
UPDATE quest SET required_condition = 9420058 WHERE required_condition = 0 AND id IN (4041);
UPDATE quest SET required_condition = 9420059 WHERE required_condition = 0 AND id IN (4561);
UPDATE quest SET required_condition = 9420060 WHERE required_condition = 0 AND id IN (4661);
UPDATE quest SET required_condition = 9420064 WHERE required_condition = 0 AND id IN (4962, 4963);
UPDATE quest SET required_condition = 9420067 WHERE required_condition = 0 AND id IN (5066, 5090, 5091, 10373);
UPDATE quest SET required_condition = 9420070 WHERE required_condition = 0 AND id IN (5093, 5094, 5095, 10374);
UPDATE quest SET required_condition = 9420071 WHERE required_condition = 0 AND id IN (5502);
UPDATE quest SET required_condition = 9420074 WHERE required_condition = 0 AND id IN (6146);
UPDATE quest SET required_condition = 9420075 WHERE required_condition = 0 AND id IN (6545, 6546, 6547);
UPDATE quest SET required_condition = 9420076 WHERE required_condition = 0 AND id IN (6581);
UPDATE quest SET required_condition = 9420080 WHERE required_condition = 0 AND id IN (6962);
UPDATE quest SET required_condition = 9420083 WHERE required_condition = 0 AND id IN (7025);
UPDATE quest SET required_condition = 9420086 WHERE required_condition = 0 AND id IN (7493);
UPDATE quest SET required_condition = 9420089 WHERE required_condition = 0 AND id IN (7497);
UPDATE quest SET required_condition = 9420090 WHERE required_condition = 0 AND id IN (7645);
UPDATE quest SET required_condition = 9420091 WHERE required_condition = 0 AND id IN (8166, 8169);
UPDATE quest SET required_condition = 9420092 WHERE required_condition = 0 AND id IN (8167, 8170);
UPDATE quest SET required_condition = 9420093 WHERE required_condition = 0 AND id IN (8168, 8171);
UPDATE quest SET required_condition = 9420094 WHERE required_condition = 0 AND id IN (8353, 8354, 8355, 8356, 8357, 8358, 8359, 8360);
UPDATE quest SET required_condition = 9420095 WHERE required_condition = 0 AND id IN (8508);
UPDATE quest SET required_condition = 9420096 WHERE required_condition = 0 AND id IN (8732);
UPDATE quest SET required_condition = 9420101 WHERE required_condition = 0 AND id IN (8966);
UPDATE quest SET required_condition = 9420104 WHERE required_condition = 0 AND id IN (9149, 9150, 9155, 9160, 9192);
UPDATE quest SET required_condition = 9420105 WHERE required_condition = 0 AND id IN (9483);
UPDATE quest SET required_condition = 9420108 WHERE required_condition = 0 AND id IN (9513, 9523);
UPDATE quest SET required_condition = 9420110 WHERE required_condition = 0 AND id IN (9693);
UPDATE quest SET required_condition = 9420113 WHERE required_condition = 0 AND id IN (10302);
UPDATE quest SET required_condition = 9420114 WHERE required_condition = 0 AND id IN (10850);
UPDATE quest SET required_condition = 9420117 WHERE required_condition = 0 AND id IN (10905);
UPDATE quest SET required_condition = 9420120 WHERE required_condition = 0 AND id IN (10906);
UPDATE quest SET required_condition = 9420123 WHERE required_condition = 0 AND id IN (10907);
UPDATE quest SET required_condition = 9420124 WHERE required_condition = 0 AND id IN (10919);
UPDATE quest SET required_condition = 9420125 WHERE required_condition = 0 AND id IN (10966);
UPDATE quest SET required_condition = 9420126 WHERE required_condition = 0 AND id IN (10967);
