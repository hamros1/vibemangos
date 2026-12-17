-- What creatures offer, where TrinityCore and CMaNGOS agree against ours. Safe to run twice.
-- Stable masters and two others that would not talk: a stable master's click had nothing to open.
UPDATE creature_def SET npc_flags = npc_flags | 0x1 WHERE id IN (
    6749, 9976, 9977, 9978, 9980, 9981, 9982, 9984, 9985, 9987, 9988, 9989, 10045, 10046, 10047, 10050, 10051,
    10052, 10053, 10054, 10055, 10056, 10059, 10060, 10062, 10063, 10085, 11069, 11119, 16094, 16185, 16656,
    16764, 16824, 17485, 17666, 17896, 18250, 19171, 21517, 21518, 22421);
-- Innkeepers' food vendor flag.
UPDATE creature_def SET npc_flags = npc_flags | 0x200 WHERE id IN (16739, 17553, 18906);
-- The demon trainers, whose grimoires are gone since 3.0: they sell nothing and have nothing to say.
UPDATE creature_def SET npc_flags = npc_flags & ~0x80 WHERE id IN (
    5520, 5749, 5750, 5753, 5815, 6027, 6328, 6373, 6374, 6376, 6382, 12776, 12807, 15494, 16267, 16649,
    16729, 23535);
UPDATE creature_def SET npc_flags = npc_flags & ~0x1 WHERE id IN (
    5520, 5749, 5750, 5753, 5815, 6027, 6328, 6373, 6374, 6382, 12776, 15494, 16267, 16649, 23535);
-- Others that sell nothing; the Shen'dralar Provisioner, but no food; nothing like 0x4 for Xan'tish.
UPDATE creature_def SET npc_flags = npc_flags & ~0x80 WHERE id IN (2910, 4963);
UPDATE creature_def SET npc_flags = npc_flags & ~0x280 WHERE id = 21088;
UPDATE creature_def SET npc_flags = npc_flags & ~0x200 WHERE id = 14371;
UPDATE creature_def SET npc_flags = npc_flags & ~0x4 WHERE id = 8404;
-- 166 marked as quest givers that neither give nor take one here: their click opened an empty quest window.
UPDATE creature_def d SET d.npc_flags = d.npc_flags & ~0x2
WHERE NOT EXISTS (SELECT 1 FROM quest_starter_creature s WHERE s.creature_def_id = d.id)
  AND NOT EXISTS (SELECT 1 FROM quest_finisher_creature f WHERE f.creature_def_id = d.id) AND d.id IN (
    222, 223, 372, 543, 771, 851, 954, 1214, 1215, 1218, 1237, 1238, 1241, 1245, 1247, 1263, 1276, 1277, 1278,
    1279, 1280, 1281, 1282, 1283, 1329, 1330, 1331, 1332, 1334, 1335, 1336, 1337, 1338, 1355, 1358, 1360,
    1407, 1437, 1448, 1451, 1452, 1453, 1454, 1456, 1457, 1458, 1459, 1460, 1461, 1462, 1463, 1464, 1465,
    1466, 1469, 1474, 1476, 1479, 1480, 1481, 1482, 1483, 1484, 1571, 1671, 1679, 1682, 1683, 1684, 1685,
    1687, 1690, 1691, 1692, 1695, 1697, 1699, 1700, 1701, 1702, 1745, 1777, 1901, 1949, 2084, 2099, 2105,
    2113, 2114, 2115, 2118, 2127, 2132, 2134, 2137, 2140, 2153, 2238, 2239, 2299, 2303, 2326, 2352, 2361,
    2362, 2363, 2364, 2365, 2366, 2367, 2378, 2379, 2380, 2381, 2383, 2388, 2389, 2390, 2394, 2399, 2401,
    2432, 2466, 2468, 2469, 2480, 2481, 2489, 2492, 2506, 2507, 2508, 2509, 2510, 2511, 2512, 2513, 2514,
    2515, 2516, 2517, 2518, 2524, 2525, 2526, 2527, 2528, 2607, 2608, 2612, 2679, 2682, 2684, 2688, 2697,
    2698, 2704, 2738, 2780, 2781, 2782, 2798, 2805, 2806, 4980, 17249);
