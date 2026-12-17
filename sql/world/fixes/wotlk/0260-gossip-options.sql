-- Gossip options that were never brought over: those of game objects (our import followed creatures' menus only), those
-- TrinityCore shows under more conditions than the import could carry, and a few of CMaNGOS's that bring back what was lost. Conditions
-- are simplified to what they mean: on the quest, and without the item it gives.
DELETE FROM world_condition WHERE id BETWEEN 9425500 AND 9425569;
INSERT INTO world_condition (id, type, value_1, value_2, value_3, value_4, flags, comment) VALUES
    (9425500, 23, 35806, 1, 0, 0, 1, 'No Eye of the Prophets, in the bank neither'),
    (9425501, 9, 12007, 0, 0, 0, 0, 'On Sacrifices Must be Made'),
    (9425502, -1, 9425500, 9425501, 0, 0, 0, 'The eye may be taken from the idol'),
    (9425503, 9, 12828, 0, 0, 0, 0, 'On Ample Inspiration, the bomb dispenser''s quest'),
    (9425504, 9, 13168, 0, 0, 0, 0, 'On Parting Gifts'),
    (9425505, 9, 13169, 0, 0, 0, 0, 'On An Undead''s Best Friend'),
    (9425506, 9, 13170, 0, 0, 0, 0, 'On Honor is for the Weak'),
    (9425507, 9, 13171, 0, 0, 0, 0, 'On From Whence They Came'),
    (9425508, -2, 9425504, 9425505, 9425506, 9425507, 0, 'On a quest of the Eidolon Watcher''s eye'),
    (9425509, 9, 13145, 0, 0, 0, 0, 'On The Vile Hold'),
    (9425510, 9, 13146, 0, 0, 0, 0, 'On Generosity Abounds'),
    (9425511, 9, 13147, 0, 0, 0, 0, 'On Matchmaker'),
    (9425512, 9, 13160, 0, 0, 0, 0, 'On Stunning View'),
    (9425513, -2, 9425509, 9425510, 9425511, 9425512, 0, 'On a quest of the Lithe Stalker''s eye'),
    (9425514, 9, 13606, 0, 0, 0, 0, 'On Freya''s Sigil'),
    (9425515, 9, 13821, 0, 0, 0, 0, 'On Heroic: Freya''s Sigil'),
    (9425516, -2, 9425514, 9425515, 0, 0, 0, 'On Freya''s Sigil, either'),
    (9425517, 9, 13609, 0, 0, 0, 0, 'On Hodir''s Sigil'),
    (9425518, 9, 13822, 0, 0, 0, 0, 'On Heroic: Hodir''s Sigil'),
    (9425519, -2, 9425517, 9425518, 0, 0, 0, 'On Hodir''s Sigil, either'),
    (9425520, 9, 13610, 0, 0, 0, 0, 'On Thorim''s Sigil'),
    (9425521, 9, 13823, 0, 0, 0, 0, 'On Heroic: Thorim''s Sigil'),
    (9425522, -2, 9425520, 9425521, 0, 0, 0, 'On Thorim''s Sigil, either'),
    (9425523, 9, 13611, 0, 0, 0, 0, 'On Mimiron''s Sigil'),
    (9425524, 9, 13824, 0, 0, 0, 0, 'On Heroic: Mimiron''s Sigil'),
    (9425525, -2, 9425523, 9425524, 0, 0, 0, 'On Mimiron''s Sigil, either'),
    (9425526, 9, 12757, 2, 0, 0, 0, 'Scarlet Armies Approach... done, not turned in'),
    (9425527, 9, 13060, 2, 0, 0, 0, 'When All Else Fails done, not turned in'),
    -- Elder Harkek: Goregek's shackles, until Dajik's quests begin; Zepik's horn, until Hoofing It is done.
    (9425528, 2, 38619, 1, 0, 0, 1, 'No Goregek''s Shackles'),
    (9425529, 22, 12533, 0, 0, 0, 0, 'The Wasp Hunter''s Apprentice not taken'),
    (9425530, 22, 12534, 0, 0, 0, 0, 'The Sapphire Queen not taken'),
    (9425531, 9, 12529, 0, 0, 0, 0, 'On The Ape Hunter''s Slave'),
    (9425532, 8, 12529, 0, 0, 0, 0, 'The Ape Hunter''s Slave done'),
    (9425533, 9, 12530, 0, 0, 0, 0, 'On Tormenting the Softknuckles'),
    (9425534, 8, 12530, 0, 0, 0, 0, 'Tormenting the Softknuckles done'),
    (9425535, -2, 9425531, 9425532, 9425533, 9425534, 0, 'Hunting with Goregek'),
    (9425536, -1, 9425528, 9425529, 9425530, 9425535, 0, 'Goregek can be called back'),
    (9425537, 2, 38512, 1, 0, 0, 1, 'No Zepik''s Hunting Horn'),
    (9425538, 8, 12539, 0, 0, 0, 1, 'Hoofing It not done'),
    (9425539, 9, 12536, 0, 0, 0, 0, 'On A Rough Ride'),
    (9425540, 8, 12536, 0, 0, 0, 0, 'A Rough Ride done'),
    (9425541, -2, 9425539, 9425540, 0, 0, 0, 'Hunting with Zepik'),
    (9425542, -1, 9425537, 9425538, 9425541, 0, 0, 'Zepik can be called back'),
    -- High-Oracle Soo-say: Lafoo's bag, until Making Peace; Moodle's ball, until the last of the two quests with him.
    (9425543, 2, 38622, 1, 0, 0, 1, 'No Lafoo''s Bug Bag'),
    (9425544, 8, 12573, 0, 0, 0, 1, 'Making Peace not done'),
    (9425545, 9, 12571, 0, 0, 0, 0, 'On Make the Bad Snake Go Away'),
    (9425546, 8, 12571, 0, 0, 0, 0, 'Make the Bad Snake Go Away done'),
    (9425547, -2, 9425545, 9425546, 0, 0, 0, 'Out with Lafoo'),
    (9425548, -1, 9425543, 9425544, 9425547, 0, 0, 'Lafoo can be called back'),
    (9425549, 2, 38624, 1, 0, 0, 1, 'No Moodle''s Stress Ball'),
    (9425550, 8, 12579, 0, 0, 0, 1, 'Lifeblood of the Mosswalker Shrine not done'),
    (9425551, 8, 12580, 0, 0, 0, 1, 'The Mosswalker Savior not done'),
    (9425552, -2, 9425550, 9425551, 0, 0, 0, 'One of the two left'),
    (9425553, 9, 12578, 0, 0, 0, 0, 'On The Angry Gorloc'),
    (9425554, 8, 12578, 0, 0, 0, 0, 'The Angry Gorloc done'),
    (9425555, -2, 9425553, 9425554, 0, 0, 0, 'Out with Moodle'),
    (9425556, -1, 9425549, 9425552, 9425555, 0, 0, 'Moodle can be called back'),
    (9425557, 8, 10704, 0, 0, 0, 0, 'How to Break Into the Arcatraz done'),
    (9425558, 23, 31084, 1, 0, 0, 1, 'No Key to the Arcatraz, in the bank neither'),
    (9425559, -1, 9425557, 9425558, 0, 0, 0, 'Lost the key'),
    (9425560, 9, 12793, 0, 0, 0, 0, 'On Smoke on the Horizon'),
    (9425561, 9, 12647, 0, 0, 0, 0, 'On An End to the Suffering'),
    (9425562, 1, 51967, 0, 0, 0, 1, 'No Mojo of Rhunok'),
    (9425563, -1, 9425561, 9425562, 0, 0, 0, 'Lost the mojo'),
    (9425564, 9, 12097, 1, 0, 0, 0, 'On Sarathstra, Scourge of the North, not done');
REPLACE INTO gossip_menu (menu_id, npc_text_id) VALUES (10111, 13906), (10211, 14182), (10368, 14383);
REPLACE INTO gossip_menu_option (menu_id, id, option_icon, option_text, option_broadcast_text_id, option_id, npc_flag,
    action_menu_id, action_script_id, condition_id) VALUES
    (9426, 0, 0, 'Remove the Eye of the Prophets from the idol''s face.', 25876, 1, 1, -1, 0, 9425502),
    (10211, 0, 0, '<Retrieve a bomb from the dispenser.>', 33013, 1, 1, -1, 0, 9425503),
    (10028, 0, 0, '<Seize control of an Eidolon Watcher through the eye.>', 31719, 1, 1, -1, 0, 9425508),
    (10111, 0, 0, '<Seize control of a Lithe Stalker through the eye.>', 32270, 1, 1, -1, 0, 9425513),
    (10368, 0, 0, 'Watcher Analysis: Freya', 34038, 1, 1, -1, 0, 9425516),
    (10368, 1, 0, 'Watcher Analysis: Hodir', 34039, 1, 1, -1, 0, 9425519),
    (10368, 2, 0, 'Watcher Analysis: Thorim', 34041, 1, 1, -1, 0, 9425522),
    (10368, 3, 0, 'Watcher Analysis: Mimiron', 34042, 1, 1, -1, 0, 9425525),
    (9769, 0, 0, 'I missed the gate to Acherus, Orbaz. Could you please open another?', 29445, 1, 1, 0, 0, 9425526),
    (9917, 1, 0, 'I am ready to head further into Storm Peaks.', 32890, 1, 1, -1, 0, 9425527),
    (9741, 0, 0, 'I need to find Goregek, do you have his shackles?', 28952, 1, 1, -1, 0, 9425536),
    (9741, 4, 0, 'I need to find Zepik, do you have his hunting horn?', 28954, 1, 1, -1, 0, 9425542),
    (9742, 0, 0, 'I need to find Lafoo, do you have his bug bag?', 28961, 1, 1, -1, 0, 9425548),
    (9742, 4, 0, 'I need to find Moodle, do you have his stress ball?', 28963, 1, 1, -1, 0, 9425556),
    (7966, 1, 0, 'A''dal, I am ashamed to say that I have somehow misplaced the key to the Arcatraz you entrusted me with.',
        0, 1, 1, 8556, 9425500, 9425559),
    (9783, 1, 0, 'I wish to travel to Light''s Breach.', 0, 1, 1, -1, 9425501, 9425560),
    (9715, 0, 0, 'Rhunok, I need to be reimbued with your mojo.', 0, 1, 1, -1, 9425502, 9425563),
    (9434, 0, 0, 'Get that frostwyrm on the ground and I''ll finish her.', 0, 1, 1, -1, 0, 9425564);
REPLACE INTO gossip_menu (menu_id, npc_text_id) VALUES (8556, 10719);
DELETE FROM db_script WHERE kind = 'gossip' AND id BETWEEN 9425500 AND 9425502;
INSERT INTO db_script (kind, id, step, command, data_long_1, data_flags, comment) VALUES
    ('gossip', 9425500, 1, 15, 54881, 0, 'Create Key to the Arcatraz'),
    ('gossip', 9425501, 1, 15, 53404, 6, 'Flight - Zim''Torga to Light''s Breach, by the player on itself'),
    ('gossip', 9425502, 1, 15, 51968, 0, 'An End to the Suffering: Mojo of Rhunok');
-- Rokhan calls Sarathstra down: she circles too high over the dragonshrine to be fought.
UPDATE creature_def SET script_name = 'rule_driven' WHERE id IN (26858, 26859);
DELETE FROM creature_rule WHERE kind = 'creature' AND owner IN (26858, 26859);
INSERT INTO creature_rule (kind, owner, id, link, event, when_1, when_2, action, what_1, what_2, target, whom_1, whom_2,
    x, y, z, orientation) VALUES
    ('creature', 26859, 0, 1, 62, 9434, 0, 72, 0, 0, 7, 0, 0, 0, 0, 0, 0),
    ('creature', 26859, 1, 0, 61, 0, 0, 45, 1, 1, 19, 26858, 500, 0, 0, 0, 0),
    ('creature', 26858, 0, 0, 38, 1, 1, 69, 1, 0, 8, 0, 0, 4374.62, 943.172, 82.6706, 2.26391),
    ('creature', 26858, 1, 0, 34, 8, 1, 49, 0, 0, 21, 80, 0, 0, 0, 0, 0);

-- Dual talents at the class trainers whose menus lacked them (the other class menus have them).
INSERT IGNORE INTO gossip_menu_option (menu_id, id, option_icon, option_text, option_broadcast_text_id, option_id, npc_flag,
    action_menu_id, condition_id)
SELECT menu_id, 2, 0, 'Learn about Dual Talent Specialization.', 33762, 1, 1, 10371, condition_id FROM gossip_menu_option
WHERE id = 0 AND menu_id IN (3642, 4008, 4482, 4556, 4557, 6647, 6652, 7366, 9580);
