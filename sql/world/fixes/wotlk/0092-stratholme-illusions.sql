-- The Culling of Stratholme (area 4100) gives its visitors a human's likeness too, as Old Hillsbrad (2367) does: the
-- Horde's races, night elves and draenei, by gender ("Human Illusion", Spell.dbc 35480-35483).
INSERT IGNORE INTO area_spell (spell, area, quest_start_states, quest_end_states, race_mask, gender, automatic)
SELECT spell, 4100, quest_start_states, quest_end_states, race_mask, gender, automatic
FROM area_spell WHERE area = 2367 AND spell IN (35480, 35481, 35482, 35483);
