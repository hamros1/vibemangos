-- Call the Headless Horseman (11405): the rhyme's second line, "Your time is nigh...", is broadcast text 22696 (the
-- import's 2000020002 names CMaNGOS-tbc's own string, which no table here holds: the line went unsaid).
UPDATE db_script SET data_int_1 = 22696 WHERE kind = 'quest_end' AND id = 11405 AND step = 2 AND data_int_1 = 2000020002;
