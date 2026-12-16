UPDATE creature_def SET script_name='npc_wrath_acherus_frostbrood' WHERE id=28670 AND script_name='';

INSERT IGNORE INTO creature_def_spells (creature_def_id,set_id,spell_1,spell_2,spell_3)
VALUES (28670,0,53114,53112,53110);

INSERT IGNORE INTO spell_script (spell_id,script_name) VALUES
    (53173,'spell_wrath_acherus_frostbrood'),(53110,'spell_wrath_acherus_devour_humanoid');
