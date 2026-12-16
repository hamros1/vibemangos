-- Grizzly Hills' and Light's Trust's scripts: the rows beside the creature names 0003 already gave. The outhouse of
-- Doing Your Duty, the lumber ships' markers of Riding the Red Rocket, the images of Commander Eligor's lecture, and
-- Westfall's wounded (Life or Death), whose imported events said their thanks but never gave the credit.
START TRANSACTION;
UPDATE gameobject_def SET script_name = 'go_wrath_amberpine_outhouse' WHERE id = 188666 AND script_name = '';
UPDATE creature_def SET script_name = 'npc_wrath_venture_bay_lumberboat'
WHERE id IN (27688, 27702) AND script_name = '';
UPDATE creature_def SET script_name = 'npc_wrath_naxxramas_image'
WHERE id IN (27766, 27768, 27773, 27776, 27779) AND script_name = '';
UPDATE creature_def SET script_name = 'npc_wrath_wounded_westfall_infantry' WHERE id = 27482 AND script_name = '';
DELETE FROM creature_ai_event WHERE creature_def_id = 27482;
INSERT IGNORE INTO spell_script (spell_id, script_name) VALUES
    (48330, 'spell_wrath_create_amberseeds'),
    (49075, 'spell_wrath_venture_smoke_bomb'),
    (49250, 'spell_wrath_warhead_detonate');
COMMIT;
