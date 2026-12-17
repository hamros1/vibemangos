-- The Firewing Bloodwarder is a foe in the field: no conversation, quests or teaching.
UPDATE creature_def SET npc_flags = 0 WHERE id = 1410;
-- Smiths who teach their profession's specialities say so (0x40: profession trainer).
UPDATE creature_def SET npc_flags = npc_flags | 64 WHERE id IN (5164, 7866, 7867, 11146, 11177, 11178, 19052);
-- Halion is a boss, whose level is always three above his foe's, in both realms and every mode.
UPDATE creature_def SET `rank` = 3 WHERE id IN (39863, 39864, 39944, 39945, 40142, 40143, 40144, 40145);

-- Elementals, dragons and slimes immune to their own school (a mask: 4 fire, 8 nature, 16 frost, 32 shadow, 64 arcane).
-- TrinityCore's data have nothing for them, our 2.4.3 data and CMaNGOS's 3.3.5a data agree, and 1.12's where it has them.
UPDATE creature_def SET school_immune_mask = 4 WHERE id IN (
    4339, 7044, 7045, 7046, 8976, 9461, 10184, 14388, 17454, 18692, 19214, 19261, 20514, 20911, 21061, 21588, 22298,
    22311, 23061, 23261, 23281, 23282);
UPDATE creature_def SET school_immune_mask = 8 WHERE id IN (
    329, 2359, 2919, 4120, 4528, 4661, 5354, 5709, 5719, 5720, 5721, 5722, 5833, 5891, 8278, 10641, 14462, 14464,
    18182, 18400, 18881, 18882, 20498, 20908, 21050, 21060, 21253, 21617, 21708, 22115, 22307, 22313);
UPDATE creature_def SET school_immune_mask = 16 WHERE id IN (
    18145, 19653, 20079, 20090, 20792, 21059, 21223, 21260, 21730);
UPDATE creature_def SET school_immune_mask = 32 WHERE id IN (
    3855, 6488, 20343, 20687);
UPDATE creature_def SET school_immune_mask = 64 WHERE id IN (
    21267, 22022, 22244);
UPDATE creature_def SET school_immune_mask = 127 WHERE id IN (
    20481, 21538);

-- Icecrown's oozes, spirits and wards cannot be taunted, by the aura (11) or the effect (114).
INSERT IGNORE INTO creature_immunity (creature_def_id, set_id, type, value) VALUES
    (14510,0,0,114), (14510,0,1,11), (36824,0,0,114), (36824,0,1,11), (36897,0,0,114), (36897,0,1,11),
    (37007,0,0,114), (37007,0,1,11), (37562,0,0,114), (37562,0,1,11), (37697,0,0,114), (37697,0,1,11),
    (37799,0,0,114), (37799,0,1,11), (38031,0,0,114), (38031,0,1,11), (38138,0,0,114), (38138,0,1,11),
    (38602,0,0,114), (38602,0,1,11), (38604,0,0,114), (38604,0,1,11), (38758,0,0,114), (38758,0,1,11),
    (38759,0,0,114), (38759,0,1,11), (38760,0,0,114), (38760,0,1,11), (38761,0,0,114), (38761,0,1,11),
    (39190,0,0,114), (39190,0,1,11), (39284,0,0,114), (39284,0,1,11), (39285,0,0,114), (39285,0,1,11),
    (39286,0,0,114), (39286,0,1,11), (39287,0,0,114), (39287,0,1,11), (39288,0,0,114), (39288,0,1,11),
    (39289,0,0,114), (39289,0,1,11), (39296,0,0,114), (39296,0,1,11);
