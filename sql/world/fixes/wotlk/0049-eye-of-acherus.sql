INSERT IGNORE INTO creature_def_spells (creature_def_id,set_id,spell_1,spell_2,spell_3,spell_5)
VALUES (28511,0,51859,51904,52006,52694);

INSERT IGNORE INTO spell_script (spell_id,script_name) VALUES
    (51858,'spell_wrath_acherus_eye_survey'),(52694,'spell_wrath_acherus_eye_recall'),
    (51904,'spell_wrath_acherus_eye_ghouls');

INSERT IGNORE INTO spell_script_target (spell_id,type,target_id,inverse_effect_mask) VALUES
    (51859,1,28525,6),(51859,1,28542,6),(51859,1,28543,6),(51859,1,28544,6);
