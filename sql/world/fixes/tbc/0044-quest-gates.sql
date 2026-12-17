-- Quests offered too early, too late or by too few. AzerothCore's hash stands with each (upstream only, unless said).

-- Bodley's chain for Lord Valthalak: each "Components of Importance" leads to the left piece of the amulet, not past it to
-- the last components, which open after Alcaz Island (8970). 8166ee25.
UPDATE quest SET next_quest_id = 8966 WHERE id = 8962 AND next_quest_id = 8987;
UPDATE quest SET next_quest_id = 8967 WHERE id = 8963 AND next_quest_id = 8988;
UPDATE quest SET next_quest_id = 8968 WHERE id = 8964 AND next_quest_id = 8985;
UPDATE quest SET next_quest_id = 8969 WHERE id = 8965 AND next_quest_id = 8986;

-- The three alchemy masteries need no introduction: of the three introductions (10905 to 10907) one alone can be taken, and
-- the other two masteries were closed for good (3852b46a; 3.3.5a's table has it so).
UPDATE quest SET prev_quest_id = 0 WHERE id IN (10897, 10899, 10902) AND prev_quest_id IN (10905, 10906, 10907);

-- A quest that only leads somewhere is not needed there: Farstrider Retreat for Amani Encroachment (61efa7d0), Failed
-- Incursion for Lost in Action (4fa80509), Ogre Heaven for The Crystals (9553b05d), Watcher Leesa'oh for Observing the
-- Sporelings (481046ad).
UPDATE quest SET prev_quest_id = 0 WHERE (id = 8476 AND prev_quest_id = 9359) OR (id = 9738 AND prev_quest_id = 9876)
    OR (id = 11025 AND prev_quest_id = 11009) OR (id = 9701 AND prev_quest_id = 9697);

-- Manaforge Coruu is attacked after B'naar is shut down (9ff5d576).
UPDATE quest SET prev_quest_id = 10299 WHERE id = 10246 AND prev_quest_id = 10313;

-- The way back to Thrallmar opens after the two gateways, beside the mission to the Abyssal Shelf (b4165d32; 3.3.5a's
-- table has it so).
UPDATE quest SET prev_quest_id = 10129 WHERE id = 10388 AND prev_quest_id = 10162;

-- Sagorne Creststrider gives a shaman who has used the Divination Scryer another one (5fde86e6).
INSERT IGNORE INTO quest_starter_creature (creature_def_id, quest_id) VALUES (13417, 7669);
INSERT IGNORE INTO quest_finisher_creature (creature_def_id, quest_id) VALUES (13417, 7669);
UPDATE quest SET prev_quest_id = 8258, special_flags = special_flags | 1 WHERE id = 7669;
UPDATE quest SET offer_reward_text = CONCAT('Are you headed back into the Scholomance, $N? You''ve already paid such a great price for ',
    'the use of the Divination Scryer - perhaps you''d like to take another one with you. With it, you''d be able to face the ',
    'perils of the Great Ossuary once more.$B$BBy all means, have it. You''ve certainly earned it.')
WHERE id = 7669 AND IFNULL(offer_reward_text, '') = '';

-- Badlands Reagent Run II comes after the Uldaman run, which itself comes after the first Badlands run (cd0c723b).
UPDATE quest SET prev_quest_id = 17 WHERE id = 2501 AND prev_quest_id = 2500;

-- Fine Gold Thread replaces a thread that was lost, as often as it is lost (e824525a).
UPDATE quest SET special_flags = special_flags | 1 WHERE id = 4785;

-- Mull Thunderhorn's chain is the Tauren's, as in 1.12 and as its other quests are here (52f5e58a).
UPDATE quest SET required_races = 32 WHERE id IN (748, 756, 759) AND required_races = 0;

-- The mail of Coldridge Valley comes after the outfitter's quest, the souvenirs after the battle of Hillsbrad: so in 1.12's
-- table (the first is CMaNGOS issue 3753).
UPDATE quest SET prev_quest_id = 179 WHERE id = 233 AND prev_quest_id = 0;
UPDATE quest SET prev_quest_id = 527 WHERE id = 546 AND prev_quest_id = 0;

-- The other warrior trainers send to Ruga too (854a53ca), and Belgrom Rockmaul and Vol'jin to Regthar Deathgate (125900a2).
INSERT IGNORE INTO quest_starter_creature (creature_def_id, quest_id) VALUES
    (3041, 1823),
    (4595, 1823),
    (4485, 1361),
    (10540, 1361);

-- Marshal McBride speaks of Goldshire when he sends there (54), not also at the end of the skirmish before it (21): VMaNGOS
-- 4de428f, after a video.
DELETE FROM db_script WHERE kind = 'quest_end' AND id = 21;
UPDATE quest SET complete_script = 0 WHERE id = 21;
