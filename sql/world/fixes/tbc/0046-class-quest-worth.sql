-- The class quests that take the hero's own level had no worth at all here: no experience below the level cap and no money at
-- it (CMaNGOS issue 3626 for the shaman's and warlock's first ones). The 143 of 1.12 are worth what 1.12's table has; the 65 that
-- came with 2.0 what 3.3.5a's difficulty makes of the client's QuestXP table at the level the quest opens (60% in copper,
-- and six times the experience at 70, as 2.4.3's other quests). Not done: the holidays' quests of this kind, whose worth
-- follows the level in a way one number cannot give, and those marked as paying no money.
UPDATE quest SET reward_money_max_level = 48 WHERE reward_money_max_level = 0 AND id IN (
    8344);
UPDATE quest SET reward_money_max_level = 51 WHERE reward_money_max_level = 0 AND id IN (
    5931, 5932, 6065, 6066, 6067, 6069, 6070, 6072, 6073, 6075, 6076, 6721, 6722, 9617, 9757, 10529);
UPDATE quest SET reward_money_max_level = 54 WHERE reward_money_max_level = 0 AND id IN (
    1642, 1646, 9677, 10366);
UPDATE quest SET reward_money_max_level = 93 WHERE reward_money_max_level = 0 AND id IN (
    10605);
UPDATE quest SET reward_money_max_level = 96 WHERE reward_money_max_level = 0 AND id IN (
    1472, 1507, 2460, 2480);
UPDATE quest SET reward_money_max_level = 126 WHERE reward_money_max_level = 0 AND id IN (
    1478, 5638, 9461, 9555);
UPDATE quest SET reward_money_max_level = 138 WHERE reward_money_max_level = 0 AND id IN (
    1780);
UPDATE quest SET reward_money_max_level = 162 WHERE reward_money_max_level = 0 AND id IN (
    9449);
UPDATE quest SET reward_money_max_level = 213 WHERE reward_money_max_level = 0 AND id IN (
    9450);
UPDATE quest SET reward_money_max_level = 216 WHERE reward_money_max_level = 0 AND id IN (
    1598, 1599);
UPDATE quest SET reward_money_max_level = 234 WHERE reward_money_max_level = 0 AND id IN (
    1508, 1509, 1512, 1649, 1717, 2360, 5645, 5647, 9502, 9690, 10490);
UPDATE quest SET reward_money_max_level = 252 WHERE reward_money_max_level = 0 AND id IN (
    1522, 1523, 1685, 1715, 2983, 2984, 5929, 5930, 6081, 6086, 6089, 6103, 9673, 9675);
UPDATE quest SET reward_money_max_level = 261 WHERE reward_money_max_level = 0 AND id IN (
    3631, 4487, 4488, 4489);
UPDATE quest SET reward_money_max_level = 264 WHERE reward_money_max_level = 0 AND id IN (
    1530);
UPDATE quest SET reward_money_max_level = 267 WHERE reward_money_max_level = 0 AND id IN (
    9451);
UPDATE quest SET reward_money_max_level = 273 WHERE reward_money_max_level = 0 AND id IN (
    9598);
UPDATE quest SET reward_money_max_level = 276 WHERE reward_money_max_level = 0 AND id IN (
    220, 1643);
UPDATE quest SET reward_money_max_level = 360 WHERE reward_money_max_level = 0 AND id IN (
    1758, 1798, 1801, 2996, 3001);
UPDATE quest SET reward_money_max_level = 366 WHERE reward_money_max_level = 0 AND id IN (
    9547, 9551, 9553, 10491);
UPDATE quest SET reward_money_max_level = 375 WHERE reward_money_max_level = 0 AND id IN (
    1471, 1473, 1688, 7562);
UPDATE quest SET reward_money_max_level = 378 WHERE reward_money_max_level = 0 AND id IN (
    1498);
UPDATE quest SET reward_money_max_level = 390 WHERE reward_money_max_level = 0 AND id IN (
    1524, 7638, 7639, 7641);
UPDATE quest SET reward_money_max_level = 405 WHERE reward_money_max_level = 0 AND id IN (
    1786, 1787);
UPDATE quest SET reward_money_max_level = 450 WHERE reward_money_max_level = 0 AND id IN (
    6122, 6123, 6124, 6127, 6128, 6129);
UPDATE quest SET reward_money_max_level = 465 WHERE reward_money_max_level = 0 AND id IN (
    1510, 1528, 1529, 1716, 2986);
UPDATE quest SET reward_money_max_level = 468 WHERE reward_money_max_level = 0 AND id IN (
    9691);
UPDATE quest SET reward_money_max_level = 495 WHERE reward_money_max_level = 0 AND id IN (
    1653);
UPDATE quest SET reward_money_max_level = 504 WHERE reward_money_max_level = 0 AND id IN (
    9464, 9465, 9467, 9484, 9485, 9486, 9529, 9591, 9592, 9593, 9619);
UPDATE quest SET reward_money_max_level = 510 WHERE reward_money_max_level = 0 AND id IN (
    6061, 6062, 6063, 6064, 6082, 6083, 6084, 6085, 6087, 6088, 6101, 6102);
UPDATE quest SET reward_money_max_level = 525 WHERE reward_money_max_level = 0 AND id IN (
    28, 29, 30, 272, 1535);
UPDATE quest SET reward_money_max_level = 540 WHERE reward_money_max_level = 0 AND id IN (
    1525, 1644);
UPDATE quest SET reward_money_max_level = 546 WHERE reward_money_max_level = 0 AND id IN (
    9600, 9678);
UPDATE quest SET reward_money_max_level = 573 WHERE reward_money_max_level = 0 AND id IN (
    7670);
UPDATE quest SET reward_money_max_level = 585 WHERE reward_money_max_level = 0 AND id IN (
    6125, 6130);
UPDATE quest SET reward_money_max_level = 600 WHERE reward_money_max_level = 0 AND id IN (
    1651);
UPDATE quest SET reward_money_max_level = 630 WHERE reward_money_max_level = 0 AND id IN (
    2479, 9468);
UPDATE quest SET reward_money_max_level = 690 WHERE reward_money_max_level = 0 AND id IN (
    31, 1513, 1515, 1526, 1527, 1788, 2458, 5061, 9685);
UPDATE quest SET reward_money_max_level = 750 WHERE reward_money_max_level = 0 AND id IN (
    100);
UPDATE quest SET reward_money_max_level = 780 WHERE reward_money_max_level = 0 AND id IN (
    1536);
UPDATE quest SET reward_money_max_level = 840 WHERE reward_money_max_level = 0 AND id IN (
    63, 1534);
UPDATE quest SET reward_money_max_level = 930 WHERE reward_money_max_level = 0 AND id IN (
    1474, 1476, 1511, 1738, 9686);
UPDATE quest SET reward_money_max_level = 1110 WHERE reward_money_max_level = 0 AND id IN (
    1650);
UPDATE quest SET reward_money_max_level = 1170 WHERE reward_money_max_level = 0 AND id IN (
    2359, 2478);
UPDATE quest SET reward_money_max_level = 1470 WHERE reward_money_max_level = 0 AND id IN (
    1531, 1532, 1802, 1803, 1804, 1805, 9552);
UPDATE quest SET reward_money_max_level = 1530 WHERE reward_money_max_level = 0 AND id IN (
    1652);
UPDATE quest SET reward_money_max_level = 1650 WHERE reward_money_max_level = 0 AND id IN (
    96);
UPDATE quest SET reward_money_max_level = 1830 WHERE reward_money_max_level = 0 AND id IN (
    9554);
UPDATE quest SET reward_money_max_level = 1860 WHERE reward_money_max_level = 0 AND id IN (
    7564);
UPDATE quest SET reward_money_max_level = 1980 WHERE reward_money_max_level = 0 AND id IN (
    7646);
UPDATE quest SET reward_money_max_level = 2970 WHERE reward_money_max_level = 0 AND id IN (
    7643);
UPDATE quest SET reward_money_max_level = 3390 WHERE reward_money_max_level = 0 AND id IN (
    7602);
UPDATE quest SET reward_money_max_level = 3720 WHERE reward_money_max_level = 0 AND id IN (
    7623, 7624);
UPDATE quest SET reward_money_max_level = 3960 WHERE reward_money_max_level = 0 AND id IN (
    7463, 7581, 7582, 7625, 7626, 7627, 7628, 7629, 7630, 7640, 7648);
UPDATE quest SET reward_money_max_level = 4230 WHERE reward_money_max_level = 0 AND id IN (
    7603, 7631);
UPDATE quest SET reward_money_max_level = 5730 WHERE reward_money_max_level = 0 AND id IN (
    9364);
UPDATE quest SET reward_money_max_level = 5970 WHERE reward_money_max_level = 0 AND id IN (
    7647);
UPDATE quest SET reward_money_max_level = 7140 WHERE reward_money_max_level = 0 AND id IN (
    7644);
UPDATE quest SET reward_money_max_level = 7500 WHERE reward_money_max_level = 0 AND id IN (
    10955, 10964, 10978, 10979, 10986, 10993);
UPDATE quest SET reward_money_max_level = 75900 WHERE reward_money_max_level = 0 AND id IN (
    10961, 10965, 10980, 10988, 10990, 10991, 10992, 10994);
UPDATE quest SET reward_money_max_level = 114000 WHERE reward_money_max_level = 0 AND id IN (
    11001);
