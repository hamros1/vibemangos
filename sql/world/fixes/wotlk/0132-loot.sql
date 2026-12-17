-- Loot of 3.3.5a. Where a note gives no other source, the rows follow AzerothCore's corrections made from
-- kill statistics and Wowhead's drop rates (upstream only). Tables and items only; nothing the server's
-- scripts read changes its name. Safe to run twice.

-- Raid bosses of 25 (and Algalon's 10) drew two to four times from one pool, so one item could drop twice. Each
-- pool is split into the parts that always gave one item each, and is drawn from once. Alexstrasza's Gift
-- of 10 holds the Azure Drake, the Oculus's chest the blue one; and the Boots of the Renewed Flight are
-- 25-man loot, the Valorous Dreadnaught Legguards are not.
DELETE FROM loot WHERE source = 'gameobject' AND loot_id = 1026094 AND item_id IN (43953);
DELETE FROM loot WHERE source = 'reference' AND loot_id = 1034175 AND item_id IN (40547);
UPDATE loot SET max_count = 1 WHERE source = 'creature' AND loot_id IN (1029249, 1029268, 1029278, 1029324, 1029373, 1029615, 1029701, 1029940, 1029955, 1029991, 1030061, 1031311) AND item_id IN (1);
UPDATE loot SET max_count = 1 WHERE source = 'gameobject' AND loot_id IN (1026097, 1026974, 1027030) AND item_id IN (1);
UPDATE loot SET group_id = 2 WHERE source = 'reference' AND loot_id IN (1012023) AND item_id IN (45609, 45610, 45611, 45617, 45619, 45620);
UPDATE loot SET group_id = 3 WHERE source = 'reference' AND loot_id IN (1012023) AND item_id IN (45612, 45613, 45615, 45616, 45665);
UPDATE loot SET group_id = 2 WHERE source = 'reference' AND loot_id IN (1034134) AND item_id IN (46042, 46043, 46044, 46045, 46046);
UPDATE loot SET group_id = 3 WHERE source = 'reference' AND loot_id IN (1034134) AND item_id IN (46047, 46048, 46049, 46050, 46051);
UPDATE loot SET group_id = 2 WHERE source = 'reference' AND loot_id IN (1034135) AND item_id IN (40368, 40369, 40370, 40371, 40372);
UPDATE loot SET group_id = 3 WHERE source = 'reference' AND loot_id IN (1034135) AND item_id IN (40373, 40374, 40375, 40376, 40377);
UPDATE loot SET group_id = 4 WHERE source = 'reference' AND loot_id IN (1034135) AND item_id IN (40378, 40379, 40380, 40381, 40382);
UPDATE loot SET group_id = 3 WHERE source = 'reference' AND loot_id IN (1034136) AND item_id IN (40388, 40395, 40396, 40398, 40399);
UPDATE loot SET group_id = 2 WHERE source = 'reference' AND loot_id IN (1034136) AND item_id IN (40400, 40401, 40402, 40403, 40405);
UPDATE loot SET group_id = 2 WHERE source = 'reference' AND loot_id IN (1034137) AND item_id IN (39712, 39714, 39716, 39717);
UPDATE loot SET group_id = 3 WHERE source = 'reference' AND loot_id IN (1034137) AND item_id IN (39718, 39719, 39720, 39721, 39722);
UPDATE loot SET group_id = 4 WHERE source = 'reference' AND loot_id IN (1034137, 1034138, 1034140, 1034144, 1034147) AND item_id IN (40064, 40065, 40069, 40071, 40074, 40075, 40080, 40107, 40108);
UPDATE loot SET group_id = 2 WHERE source = 'reference' AND loot_id IN (1034138) AND item_id IN (39728, 39729, 39730, 39731, 39732);
UPDATE loot SET group_id = 3 WHERE source = 'reference' AND loot_id IN (1034138) AND item_id IN (39733, 39734, 39735, 39756, 39757);
UPDATE loot SET group_id = 2 WHERE source = 'reference' AND loot_id IN (1034139) AND item_id IN (39763, 39764, 39765, 39766, 39767);
UPDATE loot SET group_id = 3 WHERE source = 'reference' AND loot_id IN (1034139) AND item_id IN (39768, 40060, 40061, 40062, 40063);
UPDATE loot SET group_id = 4 WHERE source = 'reference' AND loot_id IN (1034139, 1034141, 1034145, 1034148) AND item_id IN (40250, 40251, 40252, 40253, 40254, 40255, 40256, 40257, 40258);
UPDATE loot SET group_id = 2 WHERE source = 'reference' AND loot_id IN (1034140) AND item_id IN (40264, 40265, 40266, 40267, 40268);
UPDATE loot SET group_id = 3 WHERE source = 'reference' AND loot_id IN (1034140) AND item_id IN (40269, 40270, 40271, 40272, 40273);
UPDATE loot SET group_id = 2 WHERE source = 'reference' AND loot_id IN (1034141) AND item_id IN (40280, 40281, 40282, 40283, 40284);
UPDATE loot SET group_id = 3 WHERE source = 'reference' AND loot_id IN (1034141) AND item_id IN (40285, 40287, 40288, 40289, 40351);
UPDATE loot SET group_id = 2 WHERE source = 'reference' AND loot_id IN (1034144) AND item_id IN (40318, 40319, 40320, 40321, 40322);
UPDATE loot SET group_id = 3 WHERE source = 'reference' AND loot_id IN (1034144) AND item_id IN (40323, 40324, 40325, 40326, 40327);
UPDATE loot SET group_id = 2 WHERE source = 'reference' AND loot_id IN (1034145) AND item_id IN (40333, 40334, 40335, 40336, 40337);
UPDATE loot SET group_id = 3 WHERE source = 'reference' AND loot_id IN (1034145) AND item_id IN (40338, 40339, 40340, 40341, 40342);
UPDATE loot SET group_id = 2 WHERE source = 'reference' AND loot_id IN (1034147) AND item_id IN (40189, 40190, 40191, 40192, 40193);
UPDATE loot SET group_id = 3 WHERE source = 'reference' AND loot_id IN (1034147) AND item_id IN (40196, 40197, 40198, 40200, 40602);
UPDATE loot SET group_id = 2 WHERE source = 'reference' AND loot_id IN (1034148) AND item_id IN (40207, 40208, 40209, 40210, 40233);
UPDATE loot SET group_id = 3 WHERE source = 'reference' AND loot_id IN (1034148) AND item_id IN (40234, 40235, 40236, 40237, 40238);
UPDATE loot SET group_id = 2 WHERE source = 'reference' AND loot_id IN (1034166) AND item_id IN (40432, 40433, 40438, 40439, 40455);
UPDATE loot SET group_id = 2 WHERE source = 'reference' AND loot_id IN (1034175) AND item_id IN (40194, 40555, 40558, 40560, 40561);
UPDATE loot SET group_id = 3 WHERE source = 'reference' AND loot_id IN (1034175) AND item_id IN (40532, 40562, 40564, 40566, 40588);
UPDATE loot SET group_id = 4 WHERE source = 'reference' AND loot_id IN (1034175) AND item_id IN (40589, 40590, 40591, 40592, 40594);
INSERT INTO loot (source, loot_id, item_id, chance_percent, group_id, min_count_or_reference, max_count) VALUES
    ('gameobject', 1026094, 43952, 1, 0, 1, 1),
    ('reference', 1034175, 40549, 0, 1, 1, 1)
ON DUPLICATE KEY UPDATE chance_percent = VALUES(chance_percent), group_id = VALUES(group_id), min_count_or_reference = VALUES(min_count_or_reference), max_count = VALUES(max_count);

-- Ulduar: Guardian of Life, Winter Jormungar and Faceless Horror had the pool of the other raid size or none;
-- Titanstone Pendant and the bracers of Hodir's 25-man cache lay in the 10-man pools; Hodir's 25-man cache
-- holds two tier tokens; Vezax's and Flame Leviathan's plain weapons dropped only in hard mode.
DELETE FROM loot WHERE source = 'creature' AND loot_id = 1033449 AND item_id IN (45498, 45511);
DELETE FROM loot WHERE source = 'creature' AND loot_id = 1034003 AND item_id IN (45086, 45110);
DELETE FROM loot WHERE source = 'reference' AND loot_id = 1034111 AND item_id IN (45538);
DELETE FROM loot WHERE source = 'reference' AND loot_id = 1034367 AND item_id IN (45454);
UPDATE loot SET max_count = 2 WHERE source = 'gameobject' AND loot_id IN (1026946) AND item_id IN (2);
INSERT INTO loot (source, loot_id, item_id, chance_percent, group_id, min_count_or_reference, max_count) VALUES
    ('creature', 1033528, 1, 100, 0, -1034112, 1),
    ('creature', 1033733, 1, 100, 0, -1034156, 1),
    ('creature', 1033772, 1, 100, 0, -1034112, 1),
    ('creature', 1033773, 1, 100, 0, -1034156, 1),
    ('creature', 1033773, 45912, 0.1, 0, 1, 1),
    ('creature', 1034137, 1, 40, 0, -1034106, 1),
    ('creature', 1034137, 2, 40, 0, -1034106, 1),
    ('creature', 1034137, 3, 20, 0, -1034107, 1),
    ('creature', 1034137, 4, 7, 0, -1034108, 1),
    ('creature', 1034137, 5, 10, 0, -1034109, 1),
    ('creature', 1034137, 6, 3, 0, -1034110, 1),
    ('creature', 1034137, 45912, 0.1, 0, 1, 1),
    ('creature', 1034140, 1, 40, 0, -1034106, 1),
    ('creature', 1034140, 2, 40, 0, -1034106, 1),
    ('creature', 1034140, 3, 30, 0, -1034107, 1),
    ('creature', 1034140, 4, 15, 0, -1034108, 1),
    ('creature', 1034140, 5, 20, 0, -1034109, 1),
    ('creature', 1034140, 6, 5, 0, -1034110, 1),
    ('reference', 1034111, 46339, 0, 1, 1, 1),
    ('reference', 1034352, 45086, 0, 1, 1, 1),
    ('reference', 1034352, 45110, 0, 1, 1, 1),
    ('reference', 1034367, 45464, 0, 1, 1, 1),
    ('reference', 1034374, 45498, 0, 1, 1, 1),
    ('reference', 1034374, 45511, 0, 1, 1, 1)
ON DUPLICATE KEY UPDATE chance_percent = VALUES(chance_percent), group_id = VALUES(group_id), min_count_or_reference = VALUES(min_count_or_reference), max_count = VALUES(max_count);
UPDATE creature_def SET loot_id = 1033773 WHERE id = 33773;
UPDATE creature_def SET loot_id = 1034137 WHERE id = 34137;

-- Freya's Elders pay an emblem when killed before her; Kologarn's 25-man chest holds one, not up to two.
UPDATE loot SET max_count = 1 WHERE source = 'gameobject' AND loot_id IN (1026929) AND item_id IN (47241);
INSERT INTO loot (source, loot_id, item_id, chance_percent, group_id, min_count_or_reference, max_count) VALUES
    ('creature', 1032913, 47241, 100, 0, 1, 1),
    ('creature', 1032914, 47241, 100, 0, 1, 1),
    ('creature', 1032915, 47241, 100, 0, 1, 1),
    ('creature', 1033392, 47241, 100, 0, 1, 1),
    ('creature', 1033393, 47241, 100, 0, 1, 1)
ON DUPLICATE KEY UPDATE chance_percent = VALUES(chance_percent), group_id = VALUES(group_id), min_count_or_reference = VALUES(min_count_or_reference), max_count = VALUES(max_count);
UPDATE creature_def SET loot_id = 1000000 + id WHERE id IN (32913, 32914, 33392, 33393);

-- Sartharion of 10 pays one emblem, and one more for each drake still up at the pull, as of 25.
UPDATE loot SET min_count_or_reference = 1, max_count = 1 WHERE source = 'creature' AND loot_id = 1028860 AND item_id = 47241;
DELETE FROM loot WHERE source = 'creature' AND loot_id = 1028860 AND item_id IN (6, 7, 8);
INSERT INTO loot (source, loot_id, item_id, chance_percent, group_id, min_count_or_reference, max_count, condition_id) VALUES
    ('creature', 1028860, 6, 100, 0, -1034349, 1, 9300611),
    ('creature', 1028860, 7, 100, 0, -1034349, 1, 9300612),
    ('creature', 1028860, 8, 100, 0, -1034349, 1, 9300613);

-- Relic of Ulduar from the creatures of Halls of Stone and Halls of Lightning.
INSERT INTO loot (source, loot_id, item_id, chance_percent, group_id, min_count_or_reference, max_count) VALUES
    ('creature', 1027960, 42780, 35, 0, 1, 3),
    ('creature', 1027961, 42780, 36, 0, 1, 3),
    ('creature', 1027962, 42780, 36, 0, 1, 3),
    ('creature', 1027963, 42780, 36, 0, 1, 3),
    ('creature', 1027964, 42780, 36, 0, 1, 3),
    ('creature', 1027965, 42780, 38, 0, 1, 3),
    ('creature', 1027969, 42780, 30, 0, 1, 3),
    ('creature', 1027970, 42780, 18, 0, 1, 3),
    ('creature', 1027971, 42780, 22, 0, 1, 3),
    ('creature', 1027972, 42780, 19, 0, 1, 3),
    ('creature', 1028547, 42780, 23, 0, 1, 3),
    ('creature', 1028578, 42780, 29, 0, 1, 3),
    ('creature', 1028579, 42780, 28, 0, 1, 3),
    ('creature', 1028580, 42780, 27, 0, 1, 3),
    ('creature', 1028581, 42780, 30, 0, 1, 3),
    ('creature', 1028582, 42780, 30, 0, 1, 3),
    ('creature', 1028583, 42780, 23, 0, 1, 3),
    ('creature', 1028584, 42780, 20, 0, 1, 3),
    ('creature', 1028826, 42780, 21, 0, 1, 3),
    ('creature', 1028835, 42780, 20, 0, 1, 3),
    ('creature', 1028836, 42780, 34, 0, 1, 3),
    ('creature', 1028837, 42780, 31, 0, 1, 3),
    ('creature', 1028838, 42780, 34, 0, 1, 3),
    ('creature', 1028920, 42780, 33, 0, 1, 3),
    ('creature', 1028961, 42780, 34, 0, 1, 3),
    ('creature', 1028965, 42780, 31, 0, 1, 3)
ON DUPLICATE KEY UPDATE chance_percent = VALUES(chance_percent), group_id = VALUES(group_id), min_count_or_reference = VALUES(min_count_or_reference), max_count = VALUES(max_count);

-- Kael'thas always leaves a recipe that binds, of a craft the looter knows.
UPDATE loot SET chance_percent = 100 WHERE source = 'creature' AND loot_id IN (1024664, 1024857) AND item_id IN (35008);
-- The two alchemy recipes asked for blacksmithing.
UPDATE loot SET condition_id = 1000012 WHERE source = 'reference' AND loot_id = 1035008 AND item_id IN (35294, 35295);

-- Chances of quest items and other drops: Design: Infused Twilight Opal, Power Cells, Shoveltusk Ligament,
-- Jotunheim Cage Key, Spiritsbreath, Shadowforge Torch, Scourge Curio, and the emblems of the Cache of the
-- Ley-Guardian.
UPDATE loot SET chance_percent = 100 WHERE source = 'creature' AND loot_id IN (1009956) AND item_id IN (11885);
UPDATE loot SET chance_percent = -40 WHERE source = 'creature' AND loot_id IN (1023690, 1023691) AND item_id IN (33611);
UPDATE loot SET chance_percent = -20 WHERE source = 'creature' AND loot_id IN (1024791) AND item_id IN (33611);
UPDATE loot SET chance_percent = -100 WHERE source = 'creature' AND loot_id IN (1026409) AND item_id IN (36857);
UPDATE loot SET chance_percent = -100 WHERE source = 'creature' AND loot_id IN (1026410) AND item_id IN (36858);
UPDATE loot SET chance_percent = -100 WHERE source = 'creature' AND loot_id IN (1026681) AND item_id IN (36740);
UPDATE loot SET chance_percent = -40 WHERE source = 'creature' AND loot_id IN (1029880, 1030037, 1030243, 1030250, 1030632, 1030725) AND item_id IN (42422);
UPDATE loot SET chance_percent = 100, group_id = 0 WHERE source = 'creature' AND loot_id IN (1031610) AND item_id IN (41796);
INSERT INTO loot (source, loot_id, item_id, chance_percent, group_id, min_count_or_reference, max_count) VALUES
    ('creature', 1031231, 42108, -33, 0, 1, 1),
    ('item', 52676, 47241, 100, 0, 2, 2)
ON DUPLICATE KEY UPDATE chance_percent = VALUES(chance_percent), group_id = VALUES(group_id), min_count_or_reference = VALUES(min_count_or_reference), max_count = VALUES(max_count);
-- The 25-man Heart of Magic also starts the quest of the 10-man raid.
INSERT IGNORE INTO loot (source, loot_id, item_id, chance_percent, group_id, min_count_or_reference, max_count) VALUES ('gameobject', 1026860, 44650, -100, 0, 1, 1);

-- The Small Velvet Bag holds exactly one gem; the Abandoned Adventurer's Satchel its cloth and crystals of one kind
-- at most; Lord Alexei Barov always one of his rares.
DELETE FROM loot WHERE source = 'item' AND loot_id = 44663 AND item_id IN (37700, 37701, 37702, 37703, 37704, 37705);
UPDATE loot SET chance_percent = 0 WHERE source = 'creature' AND loot_id IN (1010504) AND item_id IN (35031);
UPDATE loot SET chance_percent = 0, group_id = 1 WHERE source = 'item' AND loot_id IN (41888) AND item_id IN (41450, 41452, 41466, 41468, 41492, 41497);
UPDATE loot SET chance_percent = 100 WHERE source = 'item' AND loot_id IN (44663) AND item_id IN (33470);
INSERT INTO loot (source, loot_id, item_id, chance_percent, group_id, min_count_or_reference, max_count) VALUES
    ('item', 44663, 1, 37.5, 1, -1044663, 1),
    ('item', 44663, 2, 12.5, 1, -1044663, 2),
    ('reference', 1044663, 37700, 0, 1, 3, 5),
    ('reference', 1044663, 37701, 0, 1, 3, 5),
    ('reference', 1044663, 37702, 0, 1, 3, 5),
    ('reference', 1044663, 37703, 0, 1, 3, 5),
    ('reference', 1044663, 37704, 0, 1, 3, 5),
    ('reference', 1044663, 37705, 0, 1, 3, 5)
ON DUPLICATE KEY UPDATE chance_percent = VALUES(chance_percent), group_id = VALUES(group_id), min_count_or_reference = VALUES(min_count_or_reference), max_count = VALUES(max_count);

-- Fel Creep comes out of Felwood's herbs only for who carries the Cenarion Beacon, as on 1.12 and 2.4.3.
UPDATE loot SET condition_id = 1000017 WHERE source = 'gameobject' AND loot_id BETWEEN 1013965 AND 1013971 AND item_id = 11514;

-- Rares of Northrend disenchant into dream shards, not into the shards of old.
UPDATE item_def SET disenchant_id = 1000053 WHERE id IN (35664, 35665, 35666);
UPDATE item_def SET disenchant_id = 1000054 WHERE id IN (34138, 34139, 44391, 44392, 49227);

-- Gan'arg Analyzer carries money, as on 2.4.3.
UPDATE creature_def SET loot_min_copper = 1222, loot_max_copper = 1425 WHERE id = 23386;

-- Humbert's Sword is hard to find (1.12 and 2.4.3: 8%).
UPDATE loot SET chance_percent = -8 WHERE source = 'creature' AND loot_id IN (1002344, 1002345, 1002346, 1014275) AND item_id = 3693;

-- The Oozing Bags hold money (2.4.3).
UPDATE item_def SET min_money_loot = 100, max_money_loot = 1000 WHERE id = 20766;
UPDATE item_def SET min_money_loot = 500, max_money_loot = 1500 WHERE id = 20767;
UPDATE item_def SET min_money_loot = 1000, max_money_loot = 2500 WHERE id = 20768;

-- Duggan Wildhammer, a rare, always drops an uncommon item (1.12 and 2.4.3).
DELETE FROM loot WHERE source = 'creature' AND loot_id = 1010817 AND item_id = 24024;
INSERT IGNORE INTO loot (source, loot_id, item_id, chance_percent, group_id, min_count_or_reference, max_count) VALUES ('creature', 1010817, 60194, 100, 0, -60194, 1);

-- The Heavy Fel Iron and Adamantite Bound Chests of Outland held the goods of old Azeroth; these are 2.4.3's.
DELETE FROM loot WHERE source = 'gameobject' AND loot_id = 1022342;
INSERT INTO loot (source, loot_id, item_id, chance_percent, group_id, min_count_or_reference, max_count) VALUES
    ('gameobject', 1022342, 18300, 43, 0, 1, 4),
    ('gameobject', 1022342, 13468, 1, 0, 1, 1),
    ('gameobject', 1022342, 14047, 1, 0, 2, 3),
    ('gameobject', 1022342, 21840, 7, 0, 1, 1),
    ('gameobject', 1022342, 21877, 4, 0, 1, 4),
    ('gameobject', 1022342, 21887, 5, 0, 1, 3),
    ('gameobject', 1022342, 22785, 4, 0, 2, 3),
    ('gameobject', 1022342, 22786, 4, 0, 2, 3),
    ('gameobject', 1022342, 22787, 4, 0, 2, 3),
    ('gameobject', 1022342, 22789, 5, 0, 2, 3),
    ('gameobject', 1022342, 22791, 4, 0, 2, 3),
    ('gameobject', 1022342, 22792, 2, 0, 2, 3),
    ('gameobject', 1022342, 22829, 30, 0, 2, 3),
    ('gameobject', 1022342, 22832, 10, 0, 2, 3),
    ('gameobject', 1022342, 23424, 4, 0, 2, 3),
    ('gameobject', 1022342, 23425, 4, 0, 2, 3),
    ('gameobject', 1022342, 23426, 2, 0, 2, 3),
    ('gameobject', 1022342, 23427, 4, 0, 2, 3),
    ('gameobject', 1022342, 23445, 4, 0, 1, 2),
    ('gameobject', 1022342, 23446, 4, 0, 1, 2),
    ('gameobject', 1022342, 23447, 4, 0, 1, 2),
    ('gameobject', 1022342, 23449, 2, 0, 1, 1),
    ('gameobject', 1022342, 23793, 2, 0, 1, 2),
    ('gameobject', 1022342, 25649, 12, 0, 2, 5),
    ('gameobject', 1022342, 27854, 16, 0, 1, 4),
    ('gameobject', 1022342, 27855, 23, 0, 1, 4),
    ('gameobject', 1022342, 27856, 21.5, 0, 1, 4),
    ('gameobject', 1022342, 27857, 19.5, 0, 1, 4),
    ('gameobject', 1022342, 27859, 15, 0, 1, 4),
    ('gameobject', 1022342, 30458, 14, 0, 1, 4),
    ('gameobject', 1022342, 42005, 2, 0, -42005, 1),
    ('gameobject', 1022342, 50604, 0.5, 0, -50604, 1),
    ('gameobject', 1022342, 60446, 0.5, 0, -60446, 1),
    ('gameobject', 1022342, 61000, 4, 0, -61000, 1);

-- The vendor goods of Lady Palanseer, for the copies of her and for Captain O'Neal who sold nothing.
INSERT IGNORE INTO vendor_item (creature_def_id, item_id, max_count, restock_seconds, slot, extended_cost, condition_id)
SELECT d.id, v.item_id, v.max_count, v.restock_seconds, v.slot, v.extended_cost, v.condition_id
FROM vendor_item v JOIN creature_def d ON d.id IN (34043, 34080, 34081)
WHERE v.creature_def_id = 34040;

-- Creatures wrongly skinnable (kodo spirits, beasts of a few hand breadths and critters: not so in captures of
-- the retail servers), and two that can be gathered from: Thornvine Creeper by herbalists, Iron Rune
-- Sentinel by miners.
UPDATE creature_def SET skinning_loot_id = 0 WHERE id IN (721, 883, 890, 1933, 1984, 1985, 2032, 2098, 2442, 2620, 3124, 4166, 5951, 6582, 8204, 10780, 11521, 12296, 12298, 17467);
UPDATE creature_def SET skinning_loot_id = 1080007 WHERE id = 23874;
UPDATE creature_def SET skinning_loot_id = 1080103 WHERE id = 24316;

-- The heroic, raid and bracket forms of a creature have the pockets of the plain one.
UPDATE creature_def h JOIN creature_def n ON n.heroic_entry = h.id SET h.pickpocket_loot_id = n.pickpocket_loot_id WHERE h.pickpocket_loot_id = 0 AND n.pickpocket_loot_id > 0;
UPDATE creature_def h JOIN creature_def n ON n.heroic_10_entry = h.id SET h.pickpocket_loot_id = n.pickpocket_loot_id WHERE h.pickpocket_loot_id = 0 AND n.pickpocket_loot_id > 0;
UPDATE creature_def h JOIN creature_def n ON n.heroic_25_entry = h.id SET h.pickpocket_loot_id = n.pickpocket_loot_id WHERE h.pickpocket_loot_id = 0 AND n.pickpocket_loot_id > 0;
