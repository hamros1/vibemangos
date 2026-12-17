-- The old world's and Outland's objects as they are on 3.3.5a, where 2.4.3's row differs and TrinityCore's and CMaNGOS's
-- 3.3.5a data agree against it: locks of doors and chests, meeting stones for levels 15 and up, altars that one player
-- can use, the maps portals lead to, traps' levels, seats, and size, model, faction and flags. Scenery is no longer clickable.
-- Not the loot lists' numbers (ours differ) nor the closing times (0220).
UPDATE gameobject_def SET data_0 = 15 WHERE id IN (
    178824, 178825, 178826, 178828, 178829, 178831, 178832, 178833, 178834, 178844, 178845, 178884, 179554, 179555,
    179584, 179585, 179595, 182558, 182559, 182560, 184455, 184456, 184458, 184462, 184463, 185321, 185322, 185433,
    185550, 186251, 188171, 188172);
UPDATE gameobject_def SET data_0 = 1 WHERE id IN (
    20900, 130511, 133234, 164725, 175528, 175529, 175530, 175531, 175532, 175533, 175706, 180904, 181126, 181496);
UPDATE gameobject_def SET data_0 = 0 WHERE id IN (
    174764, 176511, 177324, 177425, 181203, 182585, 183768, 183997, 184578, 184794, 188126, 188127);
UPDATE gameobject_def SET data_0 = 2 WHERE id IN (
    186896, 186897, 186899, 186900, 186901, 186902, 186903, 186904);
UPDATE gameobject_def SET data_0 = 1634 WHERE id IN (
    181366, 185168, 185169, 187892);
UPDATE gameobject_def SET data_0 = 542 WHERE id IN (
    184129, 184130, 184175, 184176);
UPDATE gameobject_def SET data_0 = 543 WHERE id IN (
    184131, 184132, 184179, 184180);
UPDATE gameobject_def SET data_0 = 560 WHERE id IN (
    184173, 184174, 184526, 184527);
UPDATE gameobject_def SET data_0 = 557 WHERE id IN (
    184181, 184182, 184193, 184194);
UPDATE gameobject_def SET data_0 = 558 WHERE id IN (
    184183, 184184, 184191, 184192);
UPDATE gameobject_def SET data_0 = 556 WHERE id IN (
    184185, 184186, 184189, 184190);
UPDATE gameobject_def SET data_0 = 555 WHERE id IN (
    184187, 184188, 184195, 184196);
UPDATE gameobject_def SET data_0 = 546 WHERE id IN (
    184199, 184200, 184208, 184209);
UPDATE gameobject_def SET data_0 = 545 WHERE id IN (
    184201, 184202, 184206, 184207);
UPDATE gameobject_def SET data_0 = 540 WHERE id IN (
    184127, 184128);
UPDATE gameobject_def SET data_0 = 547 WHERE id IN (
    184210, 184211);
UPDATE gameobject_def SET data_0 = 585 WHERE id IN (
    188177, 188178);
UPDATE gameobject_def SET data_0 = 99 WHERE id IN (
    141832);
UPDATE gameobject_def SET data_0 = 4 WHERE id IN (
    174863);
UPDATE gameobject_def SET data_0 = 967 WHERE id IN (
    176310);
UPDATE gameobject_def SET data_0 = 43 WHERE id IN (
    182053);
UPDATE gameobject_def SET data_0 = 3 WHERE id IN (
    184044);
UPDATE gameobject_def SET data_0 = 1649 WHERE id IN (
    185877);
UPDATE gameobject_def SET data_5 = 1 WHERE id IN (
    130511, 133234, 175706, 176231, 176244, 176310, 177233, 181646);
UPDATE gameobject_def SET flags = 32 WHERE id IN (
    19027, 104600, 148883, 148937, 164725, 175947, 175967, 177211, 177212, 177213, 177215, 178107, 178108, 178932,
    178947, 178948, 179115, 179424, 179425, 179440, 179444, 179450, 179454, 179458, 180005, 180064, 180066, 180068,
    180072, 180074, 180078, 180087, 180088, 180089, 180090, 180091, 180097, 180218, 180219, 180220, 180222, 180223,
    180224, 180225, 180226, 180227, 180420, 180421, 180422, 180423, 180703, 180704, 180707, 180708, 180720, 180721,
    180722, 180723, 180724, 180725, 180726, 180727, 180729, 180730, 180731, 180733, 180736, 180737, 180738, 180739,
    180740, 180741, 180749, 181198, 181199, 181200, 181201, 181202, 181203, 181714, 182090, 183051, 183411, 184212,
    186685);
UPDATE gameobject_def SET flags = 0 WHERE id IN (
    386, 2561, 153556, 164639, 165578, 175970, 177704, 178388, 178929, 179286, 179435, 179439, 179465, 179468,
    181982, 185059, 185060, 185061, 185474);
UPDATE gameobject_def SET flags = 34 WHERE id IN (
    13965, 16399, 16400, 170558, 175353, 175356, 175357, 184275, 187764, 187765, 187766);
UPDATE gameobject_def SET flags = 4 WHERE id IN (
    19021, 20352, 178090, 179005, 179553, 180916, 180919, 180920, 182532, 183941);
UPDATE gameobject_def SET flags = 36 WHERE id IN (
    184415, 184468);
UPDATE gameobject_def SET flags = 1 WHERE id IN (
    186482, 188508);
UPDATE gameobject_def SET flags = 20 WHERE id IN (
    179545);
UPDATE gameobject_def SET flags = 64 WHERE id IN (
    181146);
UPDATE gameobject_def SET flags = 2 WHERE id IN (
    184566);
UPDATE gameobject_def SET flags = 16 WHERE id IN (
    185168);
UPDATE gameobject_def SET data_1 = 80 WHERE id IN (
    176513, 176514, 176515, 176809, 176810, 176811, 176812, 176813, 176814, 176815, 176816, 176817, 176818, 176819,
    176820, 176821, 176822, 176823, 176824, 176825, 176826, 176827, 176828, 176829, 176830, 176831, 176832, 176833,
    176834, 176835, 176836, 176837, 176838, 176839, 176840, 176841, 176842, 176908, 176909, 176910, 176911, 176912,
    176913, 176914, 176915, 176916, 176917, 176918, 176919, 176920, 176921, 176922);
UPDATE gameobject_def SET data_1 = 255 WHERE id IN (
    178824, 178825, 178826, 178828, 178829, 178831, 178832, 178833, 178834, 178844, 178845, 178884, 179554, 179584,
    179585, 179595, 179596, 182558, 182559, 182560, 184455, 184456, 184458, 184462, 184463, 185321, 185322, 185433,
    185550, 186251, 188171, 188172);
UPDATE gameobject_def SET data_1 = 2 WHERE id IN (
    184044, 186896, 186897, 186899, 186900, 186901, 186902, 186903, 186904);
UPDATE gameobject_def SET data_1 = 1634 WHERE id IN (
    175967, 175968, 176194);
UPDATE gameobject_def SET data_1 = 25 WHERE id IN (
    181621, 183510, 183511);
UPDATE gameobject_def SET data_1 = 1172 WHERE id IN (
    20359);
UPDATE gameobject_def SET data_1 = 1 WHERE id IN (
    103661);
UPDATE gameobject_def SET data_1 = 2230 WHERE id IN (
    141980);
UPDATE gameobject_def SET data_1 = 10 WHERE id IN (
    174764);
UPDATE gameobject_def SET data_1 = 1804 WHERE id IN (
    184912);
UPDATE gameobject_def SET data_2 = 0 WHERE id IN (
    177324, 178404);
UPDATE gameobject_def SET faction = 114 WHERE id IN (
    169264, 178107, 178108, 179115, 180755, 180756, 180758, 181015, 181172, 181199, 181227, 181852, 185903);
UPDATE gameobject_def SET faction = 94 WHERE id IN (
    153463, 180691, 181981);
UPDATE gameobject_def SET faction = 54 WHERE id IN (
    177764, 178164, 178194);
UPDATE gameobject_def SET faction = 35 WHERE id IN (
    180515, 190351);
UPDATE gameobject_def SET faction = 1375 WHERE id IN (
    181126);
UPDATE gameobject_def SET faction = 2059 WHERE id IN (
    184142);
UPDATE gameobject_def SET data_10 = 1 WHERE id IN (
    180691, 187892);
UPDATE gameobject_def SET data_11 = 1 WHERE id IN (
    187892);
UPDATE gameobject_def SET data_12 = 1 WHERE id IN (
    180691, 187892);
UPDATE gameobject_def SET data_13 = 1 WHERE id IN (
    180087, 180088, 180089, 180090, 180091, 187892);
UPDATE gameobject_def SET data_15 = 1 WHERE id IN (
    153463, 179703, 180691, 187892);
UPDATE gameobject_def SET size = 0.82 WHERE id IN (
    176810, 176813, 176815, 176817, 176819, 176820, 176822, 176823, 176825, 176826, 176828, 176835, 176836, 176837,
    176840, 176908, 176909, 176912, 176919, 176920, 177985, 177991, 177993, 177995, 177997, 177998, 178000, 178001,
    178003, 178004, 178006, 178013, 178014, 178015, 178018, 178034, 178035, 178038, 178045, 178046, 181870);
UPDATE gameobject_def SET size = 0.85 WHERE id IN (
    176514, 176832, 176914, 177988, 178010, 178040);
UPDATE gameobject_def SET size = 2 WHERE id IN (
    153556, 174617, 180432, 181019, 181283);
UPDATE gameobject_def SET size = 1.5 WHERE id IN (
    1605, 178670, 180249, 181060);
UPDATE gameobject_def SET size = 0.81 WHERE id IN (
    176515, 176834, 177989, 178012);
UPDATE gameobject_def SET size = 0.45 WHERE id IN (
    182215, 182217, 182218, 182220);
UPDATE gameobject_def SET size = 1.3 WHERE id IN (
    178108, 181932, 182019);
UPDATE gameobject_def SET size = 1 WHERE id IN (
    178465, 179561, 179562);
UPDATE gameobject_def SET size = 1.2 WHERE id IN (
    181071, 181072, 181491);
UPDATE gameobject_def SET size = 0.75 WHERE id IN (
    178649, 178924);
UPDATE gameobject_def SET size = 0.5 WHERE id IN (
    180450, 181487);
UPDATE gameobject_def SET size = 0.6 WHERE id IN (
    181480, 181484);
UPDATE gameobject_def SET size = 0.65 WHERE id IN (
    181490, 182029);
UPDATE gameobject_def SET size = 0.78 WHERE id IN (
    181494, 185047);
UPDATE gameobject_def SET size = 5 WHERE id IN (
    1607);
UPDATE gameobject_def SET size = 0.9 WHERE id IN (
    178669);
UPDATE gameobject_def SET size = 0.4 WHERE id IN (
    180024);
UPDATE gameobject_def SET size = 1.75 WHERE id IN (
    180250);
UPDATE gameobject_def SET size = 0.64 WHERE id IN (
    181481);
UPDATE gameobject_def SET size = 0.77 WHERE id IN (
    181483);
UPDATE gameobject_def SET size = 0.92 WHERE id IN (
    181485);
UPDATE gameobject_def SET size = 0.59 WHERE id IN (
    181486);
UPDATE gameobject_def SET size = 0.67 WHERE id IN (
    181493);
UPDATE gameobject_def SET size = 2.75 WHERE id IN (
    181780);
UPDATE gameobject_def SET size = 2.5 WHERE id IN (
    181806);
UPDATE gameobject_def SET size = 1.33 WHERE id IN (
    181954);
UPDATE gameobject_def SET size = 8.22 WHERE id IN (
    181964);
UPDATE gameobject_def SET size = 1.9 WHERE id IN (
    181985);
UPDATE gameobject_def SET size = 0.84 WHERE id IN (
    182017);
UPDATE gameobject_def SET size = 1.15 WHERE id IN (
    182018);
UPDATE gameobject_def SET size = 0.91 WHERE id IN (
    182020);
UPDATE gameobject_def SET size = 1.34 WHERE id IN (
    182021);
UPDATE gameobject_def SET size = 1.21 WHERE id IN (
    182022);
UPDATE gameobject_def SET size = 1.1 WHERE id IN (
    182023);
UPDATE gameobject_def SET size = 0.86 WHERE id IN (
    182028);
UPDATE gameobject_def SET data_3 = 1 WHERE id IN (
    176296, 176497, 176498, 176499, 176500, 176501, 178225, 182351, 182352, 183317, 183321, 183322, 183323, 183324,
    183325, 183326, 183327, 183384, 184594, 184604, 187056, 189993, 189994);
UPDATE gameobject_def SET data_3 = 64446 WHERE id IN (
    129);
UPDATE gameobject_def SET data_3 = 63487 WHERE id IN (
    164639);
UPDATE gameobject_def SET data_3 = 0 WHERE id IN (
    176110);
UPDATE gameobject_def SET data_7 = 1 WHERE id IN (
    2561, 164638, 164639, 164839, 164872, 164873, 164874, 164875, 164876, 164877, 164879, 164880, 181030, 181031,
    183957);
UPDATE gameobject_def SET data_7 = 194047 WHERE id IN (
    113768, 113769, 113770, 113771);
UPDATE gameobject_def SET data_14 = 1 WHERE id IN (
    2561, 164638, 164639, 164839, 164872, 164873, 164874, 164875, 164876, 164877, 164879, 164880, 181030, 181031,
    183957);
UPDATE gameobject_def SET data_14 = 23645 WHERE id IN (
    19904, 19905, 19906);
UPDATE gameobject_def SET data_14 = 26365 WHERE id IN (
    179828);
UPDATE gameobject_def SET data_14 = 19676 WHERE id IN (
    179922);
UPDATE gameobject_def SET data_8 = 1 WHERE id IN (
    103575, 128972, 160842, 176592, 176750, 177493, 177529, 178124, 178248, 178963, 181214, 181831, 181838, 181840,
    181842, 181844, 184718, 184722);
UPDATE gameobject_def SET data_8 = 0 WHERE id IN (
    176110, 179553);
UPDATE gameobject_def SET data_4 = 0 WHERE id IN (
    128972, 181699);
UPDATE gameobject_def SET data_6 = 264 WHERE id IN (
    1562);
UPDATE gameobject_def SET data_18 = 0 WHERE id IN (
    181069);
UPDATE gameobject_def SET data_19 = 0 WHERE id IN (
    181069);
UPDATE gameobject_def SET data_20 = 50 WHERE id IN (
    184380, 184381, 184382);
UPDATE gameobject_def SET display_id = 233 WHERE id IN (
    1745, 2015, 2573, 2575, 2727, 2728, 3223, 17190, 19902, 20738, 24745, 51949, 130668, 141838, 141841, 142078,
    144133, 153459, 175144, 176509, 177727, 179844, 179863, 179886, 180913, 181130, 181716, 181990, 182056, 182270,
    182278, 182860, 183121, 183345, 183484, 183818, 184617, 184687, 186138, 186231, 186630);
UPDATE gameobject_def SET display_id = 349 WHERE id IN (
    3852, 3853, 3855, 3856, 3857, 174846);
UPDATE gameobject_def SET display_id = 751 WHERE id IN (
    2163, 2165, 2166, 25328, 130125);
UPDATE gameobject_def SET display_id = 7721 WHERE id IN (
    28044, 28045, 28046, 28047, 126046);
UPDATE gameobject_def SET display_id = 7722 WHERE id IN (
    25336, 25337, 25346, 25347);
UPDATE gameobject_def SET display_id = 7724 WHERE id IN (
    25348, 25349, 25350, 25351);
UPDATE gameobject_def SET display_id = 7723 WHERE id IN (
    25341, 25353, 25354);
UPDATE gameobject_def SET display_id = 9167 WHERE id IN (
    180100, 180421);
UPDATE gameobject_def SET display_id = 9166 WHERE id IN (
    180101, 180422);
UPDATE gameobject_def SET display_id = 9165 WHERE id IN (
    180102, 180423);
UPDATE gameobject_def SET display_id = 7719 WHERE id IN (
    2145);
UPDATE gameobject_def SET display_id = 9262 WHERE id IN (
    15885);
UPDATE gameobject_def SET display_id = 7718 WHERE id IN (
    105188);
UPDATE gameobject_def SET display_id = 7720 WHERE id IN (
    111094);
UPDATE gameobject_def SET display_id = 406 WHERE id IN (
    153556);
UPDATE gameobject_def SET display_id = 6543 WHERE id IN (
    180859);
UPDATE gameobject_def SET display_id = 8093 WHERE id IN (
    181444);
UPDATE gameobject_def SET display_id = 327 WHERE id IN (
    185223);
