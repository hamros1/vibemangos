-- Quests offered too early, too late or by too few, as in 2.4.3 (see tbc/0044 for the sources; upstream only).
UPDATE quest SET prev_quest_id = 0 WHERE (id = 8476 AND prev_quest_id = 9359) OR (id = 9738 AND prev_quest_id = 9876)
    OR (id = 9701 AND prev_quest_id = 9697) OR (id = 7816 AND prev_quest_id = 7815);
UPDATE quest SET prev_quest_id = 10299 WHERE id = 10246 AND prev_quest_id = 10313;
UPDATE quest SET prev_quest_id = 17 WHERE id = 2501 AND prev_quest_id = 2500;
UPDATE quest SET prev_quest_id = 527 WHERE id = 546 AND prev_quest_id = 0;

-- Sagorne Creststrider gives a shaman who has used the Divination Scryer another one.
INSERT IGNORE INTO quest_starter_creature (creature_def_id, quest_id) VALUES (13417, 7669);
INSERT IGNORE INTO quest_finisher_creature (creature_def_id, quest_id) VALUES (13417, 7669);
UPDATE quest SET prev_quest_id = 8258, special_flags = special_flags | 1 WHERE id = 7669;
UPDATE quest SET offer_reward_text = CONCAT('Are you headed back into the Scholomance, $N? You''ve already paid such a great price for ',
    'the use of the Divination Scryer - perhaps you''d like to take another one with you. With it, you''d be able to face the ',
    'perils of the Great Ossuary once more.$B$BBy all means, have it. You''ve certainly earned it.')
WHERE id = 7669 AND IFNULL(offer_reward_text, '') = '';

-- Fine Gold Thread replaces a thread that was lost, as often as it is lost.
UPDATE quest SET special_flags = special_flags | 1 WHERE id = 4785;

-- Mull Thunderhorn's chain is the Tauren's.
UPDATE quest SET required_races = 32 WHERE id IN (748, 756, 759) AND required_races = 0;

INSERT IGNORE INTO quest_starter_creature (creature_def_id, quest_id) VALUES
    (3041, 1823),
    (4595, 1823),
    (4485, 1361),
    (10540, 1361);

-- Marshal McBride speaks of Goldshire when he sends there (54), not also at the end of the skirmish before it (21).
DELETE FROM db_script WHERE kind = 'quest_end' AND id = 21;
UPDATE quest SET complete_script = 0 WHERE id = 21;
