-- The strength and stamina of warriors, paladins and death knights of level 71 to 80 (death knights' from 56) differed by
-- race by up to 22 points, though up to 70 the races of a class differ by their racial modifiers alone (TrinityCore issue
-- 19471: the rows were filled in from several sources). The class's values are the lowest there once the modifiers are
-- taken off: two or more races mostly agree on them, they rise as evenly as below 70, and a level-80 human's 174,
-- 151 and 175 strength come of them. No client data has the numbers.

-- The warrior.
UPDATE player_level_stats SET
    strength = ELT(level - 70, 148, 150, 153, 156, 159, 162, 165, 168, 171, 174)
        + ELT(race, 0, 3, 2, -3, -1, 5, -5, 1, 0, -3, 1),
    stamina = ELT(level - 70, 135, 138, 140, 143, 145, 148, 151, 153, 156, 159)
        + ELT(race, 0, 2, 3, -1, 1, 2, -1, 1, 0, -2, -1)
WHERE class = 1 AND level BETWEEN 71 AND 80;

-- The paladin.
UPDATE player_level_stats SET
    strength = ELT(level - 70, 128, 131, 133, 136, 138, 140, 143, 146, 148, 151)
        + ELT(race, 0, 3, 2, -3, -1, 5, -5, 1, 0, -3, 1),
    stamina = ELT(level - 70, 122, 125, 127, 129, 131, 134, 136, 138, 141, 143)
        + ELT(race, 0, 2, 3, -1, 1, 2, -1, 1, 0, -2, -1)
WHERE class = 2 AND level BETWEEN 71 AND 80;

-- The death knight.
UPDATE player_level_stats SET
    strength = ELT(level - 55, 111, 113, 115, 118, 120, 122, 124, 127, 130, 133, 135, 139, 140, 143, 146, 149, 151, 154, 159, 160, 163, 166, 169, 172, 175)
        + ELT(race, 0, 3, 2, -3, -1, 5, -5, 1, 0, -3, 1),
    stamina = ELT(level - 55, 102, 104, 106, 108, 110, 112, 114, 117, 119, 121, 124, 126, 128, 130, 133, 136, 138, 141, 143, 146, 147, 151, 153, 157, 160)
        + ELT(race, 0, 2, 3, -1, 1, 2, -1, 1, 0, -2, -1)
WHERE class = 6 AND level BETWEEN 56 AND 80;
