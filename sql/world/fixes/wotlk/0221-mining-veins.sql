-- A mining vein is emptied by one go on 3.3.5a: its whole ore comes as one loot (since 3.0.2). The loot lists had that
-- already, but the veins of the old world and Outland could still be struck two to seven times, so gave about three
-- times the ore. Data 4 and 5 are the least and most strikes; TrinityCore's and CMaNGOS's 3.3.5a data have 1 and 1.
UPDATE gameobject_def SET data_4 = 1, data_5 = 1 WHERE id IN (
    324, 1610, 1667, 1731, 1732, 1733, 1734, 1735, 2040, 2047, 2054, 2055, 2653, 3763, 3764, 19903, 73939, 73940,
    73941, 103711, 103713, 105569, 123309, 123310, 123848, 150079, 150080, 150081, 150082, 165658, 175404, 176643,
    176645, 177388, 180215, 181108, 181109, 181248, 181249, 181555, 181556, 181557, 181569, 181570, 185557, 185877);
