-- The holidays' food (24869, playtbcworld): "If you spend at least 10 seconds eating you will become well fed", which its data
-- leaves to the server from 2.4.3 on: `spell_shared_holiday_food` does that and the chewing, found by the spell's id
-- where no row names another script. Safe to run twice.
DELETE FROM spell_script WHERE spell_id = 24869 AND script_name = 'spell_food_animation';
