-- Spell.dbc (build 12340) and TDB 335's playercreateinfo_action use Shadowmeld (58984) and Berserking (26297).
-- The TBC-DB starter rows still refer to spells removed in Wrath.
START TRANSACTION;

INSERT IGNORE INTO player_create_spell (race, class, spell, note)
SELECT race, class, IF(race = 4, 58984, 26297), IF(race = 4, 'Shadowmeld', 'Berserking')
FROM player_create
WHERE race IN (4, 8);

DELETE FROM player_create_spell
WHERE (race = 4 AND spell = 20580) OR (race = 8 AND spell IN (20554, 26296));

UPDATE player_create_action SET action = 58984 WHERE race = 4 AND type = 0 AND action = 20580;
UPDATE player_create_action SET action = 26297 WHERE race = 8 AND type = 0 AND action IN (20554, 26296);

-- Fill the missing Troll buttons using TDB 335's slots. Priest and Mage use slot 3 because slot 2 is occupied here.
INSERT IGNORE INTO player_create_action (race, class, button, action, type)
SELECT p.race, p.class, slots.button, 26297, 0
FROM player_create AS p
JOIN (
    SELECT 1 AS class, 75 AS button UNION ALL  -- Warrior
    SELECT 3, 3 UNION ALL                     -- Hunter
    SELECT 4, 4 UNION ALL                     -- Rogue
    SELECT 5, 3 UNION ALL                     -- Priest
    SELECT 6, 10 UNION ALL                    -- Death Knight
    SELECT 7, 3 UNION ALL                     -- Shaman
    SELECT 8, 3                               -- Mage
) AS slots ON slots.class = p.class
WHERE p.race = 8 AND NOT EXISTS (
    SELECT 1 FROM player_create_action AS a
    WHERE a.race = p.race AND a.class = p.class AND a.type = 0 AND a.action = 26297
);

COMMIT;
