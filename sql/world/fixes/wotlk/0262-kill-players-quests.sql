-- Icecrown's two daily quests that ask for players killed, No Mercy! (13233) and Make Them Pay! (13234): neither was here.
-- The rows follow the client's own data as TrinityCore and CMaNGOS record it; 200 honor is given as two kills' worth.
CREATE TABLE IF NOT EXISTS quest_player_kills (
    quest_id INT UNSIGNED NOT NULL COMMENT 'The quest',
    kills SMALLINT UNSIGNED NOT NULL COMMENT 'Players of the other side to kill in the quest''s zone',
    PRIMARY KEY (quest_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COMMENT='3.3.5a: quests that ask for players killed';
REPLACE INTO quest_player_kills (quest_id, kills) VALUES (13233, 15), (13234, 15);
REPLACE INTO quest (id, method, zone_or_sort, min_level, max_level, quest_level, type, required_races, quest_flags, special_flags,
    prev_quest_id, title, details, objectives, offer_reward_text, request_items_text, reward_or_required_copper,
    reward_xp_difficulty, reward_honorable_kills) VALUES
    (13233, 2, 210, 77, 255, 80, 41, 1101, 12424, 1, 13231, 'No Mercy!',
        'It is as I told you. They were not merely idle words spoken in a fit of anger.$b$bTime and again, the Horde have demonstrated their disdain for everything we hold dear and holy. They must pay with their lives for their transgressions against the light.$b$bAll of them.$b$bJust imagine a world free of their stain, $n. Envision the joy our children will know. Think of the reverence your descendants will have for your memory, knowing they owe their happiness to you.$b$bNow go, and make that vision a reality!',
        'High Captain Justin Bartlett aboard the Skybreaker wants you to kill 15 Horde Players in Icecrown.',
        'Well done, $n!$b$bHunt them down and make them pay!',
        'I trust that you have stained the snow with the blood of our enemies, $N.', 74000, 5, 2),
    (13234, 2, 210, 77, 255, 80, 41, 690, 4232, 1, 13228, 'Make Them Pay!',
        'The time has come!$b$bToo long have we suffered the company of the self-righteous Alliance! Too long have we stayed our hand from cleansing our world of the weak and the desperate.$b$bNow, we bring an end to our humiliation! Now, we show them the true meaning of fear! Now, we bring honor to the Horde!$b$bHere, at Icecrown, we break the Alliance!$b$bGo, $c. Hunt them down. Break them. Take their will to live!',
        'Sky-Reaver Korm Blackscar wants you to kill 15 Alliance Players in Icecrown.',
        'You have done well, $c.$b$bSoon, the Alliance shall run from you in fear and the Horde shall honor your name!',
        'Have you brought suffering to the Alliance, $c?', 74000, 5, 2);
INSERT IGNORE INTO quest_starter_creature (creature_def_id, quest_id) VALUES (30344, 13233), (30824, 13234);
INSERT IGNORE INTO quest_finisher_creature (creature_def_id, quest_id) VALUES (30344, 13233), (30824, 13234);
