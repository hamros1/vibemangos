-- From how far a creature notices a foe: those with a distance of their own. The import from TrinityCore's data, which has
-- no such column, gave all of them the usual 18. The young beasts of the starting zones notice at 10 yards, hyenas at 24,
-- Black Temple's packs at 30 to 40, raid bosses at 40 to 100. These are our 2.4.3 data's. Left at 18: the Azure Dragons
-- and Drakes (27608, 27682), which CMaNGOS alone lets notice at 70, from where they reach the visitors of Wyrmrest Temple.
UPDATE creature_def SET detection = 30 WHERE id IN (
    2270, 3794, 3795, 11673, 12129, 15262, 15320, 15323, 15335, 15336, 15338, 15343, 15690, 15751, 16485, 16504,
    17308, 17723, 17772, 17852, 17854, 17895, 17897, 17898, 17899, 17905, 17908, 17916, 17919, 17920, 17921, 17922,
    17928, 17931, 17932, 17933, 17934, 17935, 17936, 17937, 17943, 17944, 17945, 17948, 18433, 18487, 18696, 20031,
    20032, 20033, 20034, 20035, 20036, 20037, 20038, 20039, 20043, 20044, 20045, 20046, 20047, 20048, 20049, 20050,
    20164, 20465, 20898, 21214, 21215, 21216, 21218, 21220, 21221, 21224, 21225, 21226, 21227, 21228, 21229, 21230,
    21231, 21232, 21246, 21251, 21263, 21298, 21299, 21301, 21339, 21508, 21598, 21694, 21806, 21863, 21914, 21943,
    21964, 21965, 21966, 22253, 22281, 22297, 22301, 22302, 22303, 22844, 22845, 22846, 22847, 22848, 22853, 22855,
    22869, 22873, 22874, 22875, 22876, 22877, 22878, 22879, 22880, 22881, 22882, 22883, 22884, 22885, 22939, 22945,
    22946, 22948, 22953, 22954, 22955, 22956, 22957, 22959, 22960, 22962, 22963, 22964, 22965, 23018, 23028, 23047,
    23049, 23147, 23172, 23196, 23222, 23223, 23232, 23235, 23236, 23237, 23239, 23337, 23339, 23353, 23354, 23355,
    23374, 23394, 23397, 23398, 23399, 23400, 23401, 23402, 23403, 23436, 23542, 23580, 23581, 23582, 23863, 24994,
    25372, 25373, 25483, 25485, 25486, 25506, 25507, 25509, 25591, 25592, 25593, 25595, 25597, 25599, 25837, 26101);
UPDATE creature_def SET detection = 25 WHERE id IN (
    9457, 9458, 10440, 11448, 11450, 14386, 15687, 15747, 15748, 15750, 15806, 15812, 15813, 15814, 15815, 15816,
    18470, 18732, 18831, 18832, 18834, 18835, 18836, 20653, 20873, 20875, 20896, 20897, 20901, 20902, 21596, 21597,
    21604, 21605, 21610, 21611, 21702, 22346, 23440, 23441, 23574, 23576, 23578, 24374, 24553, 24554, 24555, 24556,
    24557, 24558, 24559, 24560, 24561, 25030, 25165, 25166, 25363, 25367, 25368, 25369, 25370, 25371, 25541, 25549,
    25550, 25555, 25556, 25560, 25574, 25578, 25579, 25851, 25867);
UPDATE creature_def SET detection = 10 WHERE id IN (
    6, 38, 69, 80, 103, 257, 299, 704, 705, 706, 707, 708, 724, 808, 946, 1501, 1502, 1504, 1505, 1506, 1507, 1508,
    1509, 1512, 1513, 1667, 1688, 1890, 1916, 1917, 1918, 1919, 1984, 1985, 1986, 1988, 1989, 1994, 2031, 2032,
    2952, 2953, 2954, 2955, 2961, 2966, 3098, 3101, 3102, 3124, 3183, 3229, 3281, 3973, 8554, 15271, 15273, 15294,
    15298, 15367, 15638, 15644, 15949, 16295, 16517, 16521, 16522, 16537, 23241, 23242, 23430);
UPDATE creature_def SET detection = 24 WHERE id IN (
    213, 1133, 2829, 4127, 4248, 4534, 4688, 4689, 5425, 5426, 5984, 5985, 12418, 13959, 15344, 15387, 16347, 16544,
    16545, 16879, 18125, 19519, 22604);
UPDATE creature_def SET detection = 40 WHERE id IN (
    5764, 15047, 15264, 15339, 15689, 15740, 15741, 15742, 15753, 15757, 15758, 15817, 15818, 15932, 16028, 17734,
    20187, 22295, 23030, 23330, 24850, 25508, 25588);
UPDATE creature_def SET detection = 35 WHERE id IN (
    5709, 15229, 15324, 15511, 15543, 15544, 15754, 15931, 16011, 16061, 18338, 18472, 20690, 21213, 22947, 23577);
UPDATE creature_def SET detection = 50 WHERE id IN (
    14887, 14888, 14889, 14890, 15230, 15233, 15240, 15277, 15312, 15348, 15369, 15509, 15743, 15954, 18728, 19516);
UPDATE creature_def SET detection = 45 WHERE id IN (
    13021, 15953, 19044, 21212, 24239, 24240, 24241, 24242, 24243, 24244, 24245, 24246, 24247);
UPDATE creature_def SET detection = 28 WHERE id IN (
    20040, 20041, 20042, 20052, 20879, 20880, 20900, 21594, 21595, 21621);
UPDATE creature_def SET detection = 60 WHERE id IN (
    15341, 15691, 15952, 17906, 22338, 22849);
UPDATE creature_def SET detection = 15 WHERE id IN (
    16389, 16409, 16468, 24723, 25484, 25562);
UPDATE creature_def SET detection = 5 WHERE id IN (
    3678, 3971, 18506, 20316, 23795);
UPDATE creature_def SET detection = 80 WHERE id IN (
    15510, 16062, 16063, 16064, 16065);
UPDATE creature_def SET detection = 13 WHERE id IN (
    16406, 16408, 16410, 16415, 25087);
UPDATE creature_def SET detection = 70 WHERE id IN (
    12397, 13358, 13359, 15956);
UPDATE creature_def SET detection = 66 WHERE id IN (
    18099, 18100, 18101, 18102);
UPDATE creature_def SET detection = 37 WHERE id IN (
    22949, 22950, 22951, 22952);
UPDATE creature_def SET detection = 55 WHERE id IN (
    8127, 22898, 24882);
UPDATE creature_def SET detection = 7 WHERE id IN (
    3972, 16236);
UPDATE creature_def SET detection = 3 WHERE id IN (
    16056, 16057);
UPDATE creature_def SET detection = 16 WHERE id IN (
    16424, 16425);
UPDATE creature_def SET detection = 0 WHERE id IN (
    1449);
UPDATE creature_def SET detection = 65 WHERE id IN (
    15340);
UPDATE creature_def SET detection = 95 WHERE id IN (
    15589);
UPDATE creature_def SET detection = 75 WHERE id IN (
    15989);
UPDATE creature_def SET detection = 11 WHERE id IN (
    16407);
UPDATE creature_def SET detection = 27 WHERE id IN (
    16457);
UPDATE creature_def SET detection = 85 WHERE id IN (
    17907);
UPDATE creature_def SET detection = 100 WHERE id IN (
    17968);
UPDATE creature_def SET detection = 42 WHERE id IN (
    18805);
UPDATE creature_def SET detection = 58 WHERE id IN (
    19622);
UPDATE creature_def SET detection = 26 WHERE id IN (
    22871);
UPDATE creature_def SET detection = 32 WHERE id IN (
    25741);
-- Northrend's own, from CMaNGOS's 3.3.5a data alone. (Its 100 and 150 yards, on tournament champions and Icecrown's
-- battle troops, are left out: nothing else speaks for them.)
UPDATE creature_def SET detection = 5 WHERE id IN (
    25026, 27712, 27791, 29351, 29358, 29460, 29500);
UPDATE creature_def SET detection = 10 WHERE id IN (
    29475, 30689, 31326, 31327);
UPDATE creature_def SET detection = 15 WHERE id IN (
    36612, 37957, 37958, 37959);
UPDATE creature_def SET detection = 60 WHERE id IN (
    23667, 23668, 23669);
UPDATE creature_def SET detection = 40 WHERE id IN (
    27417, 28667, 28668);
UPDATE creature_def SET detection = 3 WHERE id IN (
    28782);
UPDATE creature_def SET detection = 50 WHERE id IN (
    29104);
UPDATE creature_def SET detection = 25 WHERE id IN (
    34915);
