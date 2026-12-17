-- Quests offered too early, too late or by too few. AzerothCore's hash stands with each (upstream only, unless said).

-- Bodley's chain for Lord Valthalak: each "Components of Importance" leads to the left piece of the amulet, not past it to
-- the last components, which open after Alcaz Island (8970). 8166ee25.
UPDATE quest SET next_quest_id = 8966 WHERE id = 8962 AND next_quest_id = 8987;
UPDATE quest SET next_quest_id = 8967 WHERE id = 8963 AND next_quest_id = 8988;
UPDATE quest SET next_quest_id = 8968 WHERE id = 8964 AND next_quest_id = 8985;
UPDATE quest SET next_quest_id = 8969 WHERE id = 8965 AND next_quest_id = 8986;

-- Gammerita does not wait for the snapjaws (9734d1b4; our 2.4.3 table too).
UPDATE quest SET prev_quest_id = 0 WHERE id = 7816 AND prev_quest_id = 7815;

-- Badlands Reagent Run II comes after the Uldaman run, which itself comes after the first Badlands run (cd0c723b).
UPDATE quest SET prev_quest_id = 17 WHERE id = 2501 AND prev_quest_id = 2500;

-- Fine Gold Thread replaces a thread that was lost, as often as it is lost (e824525a).
UPDATE quest SET special_flags = special_flags | 1 WHERE id = 4785;

-- The other warrior trainers send to Ruga too (854a53ca), and Belgrom Rockmaul and Vol'jin to Regthar Deathgate (125900a2).
INSERT IGNORE INTO quest_starter_creature (creature_def_id, quest_id) VALUES
    (3041, 1823),
    (4595, 1823),
    (4485, 1361),
    (10540, 1361);

-- Marshal McBride speaks of Goldshire when he sends there (54), not at the end of the skirmish before it (21): VMaNGOS
-- 4de428f, after a video; our 2.4.3 table has the line at 54 as well.
DELETE FROM db_script WHERE kind = 'quest_end' AND id = 21;
UPDATE quest SET complete_script = 0 WHERE id = 21;
INSERT IGNORE INTO db_script (kind, id, step, delay, command, data_int_1, comment) VALUES
    ('quest_start', 54, 3, 2000, 0, 1242, 'Marshal McBride - the way to Goldshire');
