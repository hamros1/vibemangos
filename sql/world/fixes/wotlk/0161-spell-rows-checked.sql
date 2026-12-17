-- Where 0110-spell-procs.sql and 0135-spell-rows.sql set the same row apart (wotlkworld). Safe to run twice.

-- Combustion: "each of your Fire damage spell hits": the mask of its own first effect (Spell.dbc 11129), all of it: 0135
-- left out 0x800000000, Molten Armor's strike. TrinityCore 3.3.5's row has the same mask.
UPDATE spell_proc SET spell_family_mask_0 = 0x3104808C00017, spell_family_mask_1 = 0x3104808C00017,
    spell_family_mask_2 = 0x3104808C00017 WHERE spell_id = 11129;
