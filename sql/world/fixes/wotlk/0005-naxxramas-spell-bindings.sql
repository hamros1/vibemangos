-- The 25-player variants use the same local spell effects as their 10-player counterparts.
INSERT IGNORE INTO spell_script (spell_id, script_name) VALUES
    (54097, 'spell_faerlina_widow_embrace'),
    (54426, 'spell_gluth_decimate');

-- The Worshipper's controlled spells follow its raid difficulty. IDs checked in Spell.dbc (build 12340).
INSERT IGNORE INTO creature_def_spells (creature_def_id, set_id, spell_1, spell_2) VALUES
    (16506, 0, 28732, 54095),
    (29274, 0, 54097, 54096);

-- Priests and the Obedience Crystals use the same controls for the Death Knight Understudies.
INSERT IGNORE INTO creature_def_spells (creature_def_id, set_id, spell_1, spell_2, spell_3) VALUES
    (16803, 0, 61696, 29060, 29061),
    (29941, 0, 61696, 29060, 29061);
