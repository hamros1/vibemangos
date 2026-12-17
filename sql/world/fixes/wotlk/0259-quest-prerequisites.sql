-- The quest a quest names as its first must now be done, whatever others lead to it (as TrinityCore, whose data this is,
-- reads it). A few named one that cannot be had, or one of several that each lead there.

-- Doctor Theolen Krastinov, the Butcher (Scholomance) asked for 5209, an unused quest; Kirtonos the Herald for 5383, an
-- older Krastinov's Bag of Horrors no one gives (5515 is the one given).
UPDATE quest SET prev_quest_id = 0 WHERE id = 5382;
UPDATE quest SET next_quest_id = 0 WHERE id = 5383;
-- A Taste of Flame: 4022 and 4023 are the two ways there.
UPDATE quest SET prev_quest_id = 0 WHERE id = 4024;
-- Save Brewfest!: after 11441 or 11442, the two ways into the festival.
UPDATE quest SET prev_quest_id = 0 WHERE id = 12318;
UPDATE quest SET next_quest_id = 12318 WHERE id IN (11441, 11442);
-- Forge Camps of the Legion asked for The Fel Reaver Slayer (10386 or 10387), which no one gives.
UPDATE quest SET prev_quest_id = 0 WHERE id = 10089;
UPDATE quest SET next_quest_id = 0 WHERE id IN (10386, 10387);
-- Prepping the Speech (Operation: Gnomeregan): the tank quests between have no giver.
UPDATE quest SET prev_quest_id = 25212 WHERE id = 25283;
-- Into the Fold (Dragonblight) comes after A Tauren Among Taunka or The Taunka and the Tauren.
UPDATE quest SET next_quest_id = 11978 WHERE id IN (11977, 11979);
-- Gnomeregan's The Edge Of Winter asked for 13686, a mark nothing gives; its two sisters and the other cities' do not.
UPDATE quest SET prev_quest_id = 0 WHERE id = 13743;
