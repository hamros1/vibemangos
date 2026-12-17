-- A Tribute to Skill and to Mad Skill have a criterion for each of the better tribute chests; only the first of each
-- had its conditions, so any defeat of Anub'arak earned them. Type 12: the map's difficulty (2, 3: heroic with 10, 25
-- players); type 18: the dungeon's script answers (how many attempts remain). Safe to run twice.
DELETE FROM `achievement_criterion_condition` WHERE `criterion_id` IN (12339, 12340, 12342, 12345, 12346, 12348);
INSERT INTO `achievement_criterion_condition` (`criterion_id`, `type`, `value_1`, `value_2`, `script_name`) VALUES
(12339, 12, 3, 0, ''), (12339, 18, 0, 0, ''), (12340, 12, 3, 0, ''), (12340, 18, 0, 0, ''),
(12342, 12, 3, 0, ''), (12342, 18, 0, 0, ''),
(12345, 12, 2, 0, ''), (12345, 18, 0, 0, ''), (12346, 12, 2, 0, ''), (12346, 18, 0, 0, ''),
(12348, 12, 2, 0, ''), (12348, 18, 0, 0, '');
