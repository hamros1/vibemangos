-- 3.3.5a: the gossip options offered to everyone though they belong to a quest, an item, a skill or a class. The import
-- left the menus the 2.4.3 data already numbered as they were, without TrinityCore's `conditions` (source 15): so any
-- passer-by was sent to Dalaran by menu 9780, or given a hero's lost token. Made with the Conditions class of
-- tools/world/import-trinity.py, an option of ours paired with TrinityCore's by its words; conditions from 9,400,000.
-- Two conditions leave out a term ours cannot say (the creature's own aura, an object away): menus 4362 and 9677.
-- Upstream only (TrinityCore 3.3.5); the quests' texts agree.
REPLACE INTO world_condition (id, `type`, value_1, value_2, value_3, value_4, `flags`, comment) VALUES
    (9400000, 8, 858, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400001, -3, 9400000, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400002, 14, 0, 128, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400003, 14, 0, 8, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400004, 9, 498, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400005, 9, 498, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400006, -2, 9400004, 9400005, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400007, 14, 0, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400008, 14, 0, 1024, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400009, 14, 0, 256, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400010, 14, 0, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400011, 9, 4513, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400012, 9, 4513, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400013, -2, 9400011, 9400012, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400014, 8, 5209, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400015, -3, 9400014, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400016, 8, 5401, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400017, 8, 5503, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400018, 8, 5405, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400019, -2, 9400016, 9400017, 9400018, 0, 0, 'TrinityCore 3.3.5'),
    (9400020, 14, 0, 16, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400021, 14, 0, 4, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400022, 14, 1, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400023, 5, 72, 7, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400024, -2, 9400022, 9400023, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400025, 14, 8, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400026, 5, 69, 7, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400027, -2, 9400025, 9400026, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400028, 14, 32, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400029, 5, 81, 7, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400030, -2, 9400028, 9400029, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400031, 14, 0, 64, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400032, 9, 6341, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400033, 9, 6341, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400034, -2, 9400032, 9400033, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400035, -3, 9400034, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400036, 9, 5902, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400037, 8, 5902, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400038, 8, 6390, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400039, -3, 9400038, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400040, 9, 6390, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400041, -3, 9400040, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400042, -1, 9400037, 9400039, 9400041, 0, 0, 'TrinityCore 3.3.5'),
    (9400043, -2, 9400036, 9400042, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400044, 8, 7046, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400045, 15, 20, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400046, 8, 9544, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400047, 9, 9738, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400048, 9, 9738, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400049, -2, 9400047, 9400048, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400050, 2, 24573, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400051, -3, 9400050, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400052, 8, 9803, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400053, -3, 9400052, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400054, 9, 9803, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400055, 9, 9803, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400056, -2, 9400054, 9400055, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400057, -1, 9400051, 9400053, 9400056, 0, 0, 'TrinityCore 3.3.5'),
    (9400058, 9, 10040, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400059, 9, 10040, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400060, -2, 9400058, 9400059, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400061, 9, 10041, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400062, 9, 10041, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400063, -2, 9400061, 9400062, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400064, -2, 9400060, 9400063, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400065, 8, 10289, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400066, 8, 10140, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400067, 5, 933, 4, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400068, 9, 10231, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400069, 9, 10231, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400070, -2, 9400068, 9400069, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400071, 9, 10368, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400072, 9, 10368, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400073, -2, 9400071, 9400072, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400074, 9, 10935, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400075, 9, 10935, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400076, -2, 9400074, 9400075, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400077, 5, 934, 4, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400078, 9, 11082, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400079, 9, 11082, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400080, -2, 9400078, 9400079, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400081, 23, 33336, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400082, -3, 9400081, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400083, 8, 11248, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400084, -1, 9400082, 9400083, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400085, 9, 11390, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400086, 9, 11390, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400087, -2, 9400085, 9400086, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400088, 9, 11448, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400089, 8, 11448, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400090, 9, 11483, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400091, 9, 11483, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400092, -2, 9400090, 9400091, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400093, 2, 34102, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400094, 9, 11460, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400095, 9, 11460, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400096, -2, 9400094, 9400095, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400097, -1, 9400093, 9400096, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400098, 9, 11464, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400099, 9, 11464, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400100, -2, 9400098, 9400099, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400101, 9, 11466, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400102, 9, 11466, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400103, -2, 9400101, 9400102, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400104, 9, 11485, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400105, 9, 11485, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400106, -2, 9400104, 9400105, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400107, 9, 11489, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400108, 9, 11489, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400109, -2, 9400107, 9400108, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400110, 9, 11491, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400111, 9, 11491, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400112, -2, 9400110, 9400111, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400113, 9, 11495, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400114, 9, 11495, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400115, -2, 9400113, 9400114, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400116, 9, 11494, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400117, 9, 11494, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400118, -2, 9400116, 9400117, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400119, -2, 9400115, 9400118, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400120, 8, 11509, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400121, 9, 11509, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400122, 9, 11509, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400123, -2, 9400121, 9400122, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400124, -1, 9400120, 9400123, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400125, -2, 9400121, 9400124, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400126, 9, 11542, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400127, 9, 11543, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400128, -2, 9400126, 9400127, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400129, 2, 34842, 10, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400130, -3, 9400129, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400131, 9, 11658, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400132, 9, 11658, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400133, -2, 9400131, 9400132, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400134, -1, 9400130, 9400133, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400135, 9, 11708, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400136, 9, 11708, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400137, -2, 9400135, 9400136, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400138, 8, 11708, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400139, -2, 9400135, 9400138, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400140, 9, 11795, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400141, 9, 11795, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400142, -2, 9400140, 9400141, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400143, 1, 46078, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400144, 9, 11794, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400145, 9, 11794, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400146, -2, 9400144, 9400145, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400147, -1, 9400143, 9400146, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400148, 9, 11947, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400149, 9, 11947, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400150, -2, 9400148, 9400149, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400151, 9, 11957, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400152, 9, 11957, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400153, -2, 9400151, 9400152, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400154, 9, 11967, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400155, 9, 11967, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400156, -2, 9400154, 9400155, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400157, 9, 11948, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400158, 9, 11948, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400159, -2, 9400157, 9400158, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400160, 9, 11952, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400161, 9, 11952, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400162, -2, 9400160, 9400161, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400163, 9, 11954, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400164, 9, 11954, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400165, -2, 9400163, 9400164, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400166, 9, 11961, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400167, 9, 11961, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400168, -2, 9400166, 9400167, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400169, 9, 11984, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400170, 9, 11984, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400171, -2, 9400169, 9400170, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400172, 9, 11479, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400173, 9, 11479, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400174, -2, 9400172, 9400173, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400175, 2, 35908, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400176, -3, 9400175, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400177, 9, 12038, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400178, 9, 12038, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400179, -2, 9400177, 9400178, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400180, -1, 9400176, 9400179, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400181, 9, 12029, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400182, 9, 12029, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400183, -2, 9400181, 9400182, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400184, -1, 9400176, 9400183, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400185, -2, 9400180, 9400184, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400186, 2, 36734, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400187, -3, 9400186, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400188, 9, 12050, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400189, 9, 12050, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400190, -2, 9400188, 9400189, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400191, -1, 9400187, 9400190, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400192, 9, 12052, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400193, 9, 12052, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400194, -2, 9400192, 9400193, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400195, -1, 9400187, 9400194, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400196, -2, 9400191, 9400195, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400197, 8, 11733, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400198, 9, 12204, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400199, 9, 12204, 1, 0, 0, 0, 'TrinityCore 3.3.5');
REPLACE INTO world_condition (id, `type`, value_1, value_2, value_3, value_4, `flags`, comment) VALUES
    (9400200, -2, 9400198, 9400199, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400201, 8, 11912, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400202, 9, 12236, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400203, 9, 12236, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400204, -2, 9400202, 9400203, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400205, 9, 12249, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400206, 9, 12249, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400207, -2, 9400205, 9400206, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400208, -2, 9400204, 9400207, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400209, 9, 12231, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400210, 9, 12231, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400211, -2, 9400209, 9400210, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400212, 9, 12247, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400213, 9, 12247, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400214, -2, 9400212, 9400213, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400215, -2, 9400211, 9400214, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400216, 9, 12794, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400217, 9, 12259, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400218, 9, 12259, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400219, -2, 9400217, 9400218, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400220, 9, 12255, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400221, 9, 12255, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400222, -2, 9400220, 9400221, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400223, -2, 9400219, 9400222, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400224, 1, 48750, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400225, -3, 9400224, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400226, 9, 12263, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400227, 9, 12263, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400228, -2, 9400226, 9400227, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400229, -1, 9400225, 9400228, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400230, 9, 12291, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400231, 9, 12291, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400232, -2, 9400230, 9400231, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400233, 9, 11332, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400234, 9, 11332, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400235, -2, 9400233, 9400234, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400236, 9, 12298, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400237, 9, 12372, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400238, 9, 12372, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400239, -2, 9400237, 9400238, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400240, 2, 37815, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400241, -3, 9400240, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400242, 2, 37859, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400243, -3, 9400242, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400244, 2, 37860, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400245, -3, 9400244, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400246, -1, 9400241, 9400243, 9400245, 0, 0, 'TrinityCore 3.3.5'),
    (9400247, 2, 37888, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400248, -3, 9400247, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400249, 9, 12467, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400250, 9, 12467, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400251, -2, 9400249, 9400250, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400252, 1, 50001, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400253, 23, 35797, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400254, -3, 9400253, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400255, 8, 11990, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400256, 8, 12238, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400257, -3, 9400256, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400258, -1, 9400254, 9400255, 9400257, 0, 0, 'TrinityCore 3.3.5'),
    (9400259, 9, 11291, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400260, 9, 11567, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400261, 9, 11567, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400262, -2, 9400260, 9400261, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400263, 9, 12504, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400264, 9, 12504, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400265, -2, 9400263, 9400264, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400266, 9, 12536, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400267, 9, 12536, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400268, -2, 9400266, 9400267, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400269, 8, 12570, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400270, -3, 9400269, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400271, 9, 12570, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400272, -3, 9400271, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400273, 9, 12540, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400274, 9, 12540, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400275, -2, 9400273, 9400274, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400276, -1, 9400270, 9400272, 9400275, 0, 0, 'TrinityCore 3.3.5'),
    (9400277, 8, 12540, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400278, -1, 9400270, 9400272, 9400277, 0, 0, 'TrinityCore 3.3.5'),
    (9400279, -2, 9400276, 9400278, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400280, 9, 12573, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400281, 9, 12573, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400282, -2, 9400280, 9400281, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400283, 9, 11692, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400284, 9, 12665, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400285, 9, 12665, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400286, -2, 9400284, 9400285, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400287, 14, 0, 32, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400288, 9, 12644, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400289, 9, 12644, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400290, -2, 9400288, 9400289, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400291, 2, 38678, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400292, 9, 12637, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400293, 9, 12637, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400294, -2, 9400292, 9400293, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400295, -1, 9400291, 9400294, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400296, 9, 12638, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400297, 9, 12638, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400298, -2, 9400296, 9400297, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400299, -2, 9400295, 9400298, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400300, 2, 38656, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400301, -3, 9400300, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400302, 9, 12634, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400303, 9, 12634, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400304, -2, 9400302, 9400303, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400305, -1, 9400301, 9400304, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400306, 2, 38653, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400307, -3, 9400306, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400308, -1, 9400304, 9400307, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400309, 2, 38655, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400310, -3, 9400309, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400311, -1, 9400304, 9400310, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400312, 9, 12580, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400313, 9, 12580, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400314, -2, 9400312, 9400313, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400315, 9, 12663, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400316, 9, 12663, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400317, -2, 9400315, 9400316, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400318, 9, 12664, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400319, 9, 12664, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400320, -2, 9400318, 9400319, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400321, -2, 9400317, 9400320, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400322, 9, 12687, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400323, 9, 12687, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400324, -2, 9400322, 9400323, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400325, 2, 38619, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400326, -3, 9400325, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400327, 5, 1104, 5, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400328, 8, 12692, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400329, -1, 9400326, 9400327, 9400328, 0, 0, 'TrinityCore 3.3.5'),
    (9400330, 2, 38621, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400331, -3, 9400330, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400332, -1, 9400327, 9400328, 9400331, 0, 0, 'TrinityCore 3.3.5'),
    (9400333, 2, 38512, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400334, -3, 9400333, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400335, -1, 9400327, 9400328, 9400334, 0, 0, 'TrinityCore 3.3.5'),
    (9400336, 2, 38622, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400337, -3, 9400336, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400338, 5, 1105, 5, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400339, 8, 12695, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400340, -1, 9400337, 9400338, 9400339, 0, 0, 'TrinityCore 3.3.5'),
    (9400341, 2, 38623, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400342, -3, 9400341, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400343, 8, 12577, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400344, -3, 9400343, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400345, 9, 12574, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400346, 9, 12574, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400347, -2, 9400345, 9400346, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400348, -1, 9400342, 9400344, 9400347, 0, 0, 'TrinityCore 3.3.5'),
    (9400349, -1, 9400342, 9400344, 9400345, 0, 0, 'TrinityCore 3.3.5'),
    (9400350, 8, 12574, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400351, -1, 9400342, 9400344, 9400350, 0, 0, 'TrinityCore 3.3.5'),
    (9400352, -2, 9400348, 9400349, 9400351, 0, 0, 'TrinityCore 3.3.5'),
    (9400353, -1, 9400338, 9400339, 9400342, 0, 0, 'TrinityCore 3.3.5'),
    (9400354, 2, 38624, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400355, -3, 9400354, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400356, -1, 9400338, 9400339, 9400355, 0, 0, 'TrinityCore 3.3.5'),
    (9400357, 1, 52909, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400358, -3, 9400357, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400359, 9, 11582, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400360, 9, 11582, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400361, -2, 9400359, 9400360, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400362, -1, 9400358, 9400361, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400363, 9, 12791, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400364, 9, 12796, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400365, -2, 9400216, 9400363, 9400364, 0, 0, 'TrinityCore 3.3.5'),
    (9400366, 8, 12212, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400367, 9, 12807, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400368, 9, 12807, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400369, -2, 9400367, 9400368, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400370, 9, 12971, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400371, 9, 12971, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400372, -2, 9400370, 9400371, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400373, 9, 13423, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400374, 9, 13423, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400375, -2, 9400373, 9400374, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400376, -2, 9400372, 9400375, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400377, 9, 12969, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400378, 9, 12969, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400379, -2, 9400377, 9400378, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400380, 5, 1119, 4, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400381, 9, 13010, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400382, 9, 13010, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400383, -2, 9400381, 9400382, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400384, -1, 9400380, 9400383, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400385, 9, 12970, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400386, 9, 12970, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400387, -2, 9400385, 9400386, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400388, 9, 12862, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400389, 9, 13064, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400390, 9, 13064, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400391, -2, 9400389, 9400390, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400392, 9, 13047, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400393, 9, 13047, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400394, -2, 9400392, 9400393, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400395, 1, 57889, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400396, -3, 9400395, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400397, 9, 13121, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400398, 9, 13121, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400399, -2, 9400397, 9400398, 0, 0, 0, 'TrinityCore 3.3.5');
REPLACE INTO world_condition (id, `type`, value_1, value_2, value_3, value_4, `flags`, comment) VALUES
    (9400400, -1, 9400396, 9400399, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400401, 9, 13133, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400402, 9, 13133, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400403, -2, 9400401, 9400402, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400404, 9, 12521, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400405, 7, 197, 420, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400406, 17, 56016, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400407, -3, 9400406, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400408, -1, 9400405, 9400407, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400409, 17, 56017, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400410, -3, 9400409, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400411, -1, 9400405, 9400410, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400412, 8, 12499, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400413, 8, 12500, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400414, -2, 9400412, 9400413, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400415, 9, 13413, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400416, 9, 13414, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400417, 4, 495, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400418, -1, 9400262, 9400417, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400419, -2, 9400260, 9400418, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400420, 1, 61611, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400421, 9, 12121, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400422, 9, 12121, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400423, -2, 9400421, 9400422, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400424, -2, 9400420, 9400423, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400425, 9, 13549, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400426, 9, 13549, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400427, -2, 9400425, 9400426, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400428, 1, 62853, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400429, 1, 63034, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400430, 1, 64805, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400431, -3, 9400430, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400432, 9, 13790, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400433, 9, 13790, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400434, -2, 9400432, 9400433, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400435, -1, 9400428, 9400429, 9400431, 9400434, 0, 'TrinityCore 3.3.5'),
    (9400436, 9, 13793, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400437, 9, 13793, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400438, -2, 9400436, 9400437, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400439, -1, 9400428, 9400429, 9400431, 9400438, 0, 'TrinityCore 3.3.5'),
    (9400440, 9, 13811, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400441, 9, 13811, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400442, -2, 9400440, 9400441, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400443, -1, 9400428, 9400429, 9400431, 9400442, 0, 'TrinityCore 3.3.5'),
    (9400444, 9, 13814, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400445, 9, 13814, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400446, -2, 9400444, 9400445, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400447, -1, 9400428, 9400429, 9400431, 9400446, 0, 'TrinityCore 3.3.5'),
    (9400448, -2, 9400435, 9400439, 9400443, 9400447, 0, 'TrinityCore 3.3.5'),
    (9400449, 1, 64810, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400450, -3, 9400449, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400451, -1, 9400428, 9400429, 9400434, 9400450, 0, 'TrinityCore 3.3.5'),
    (9400452, -1, 9400428, 9400429, 9400438, 9400450, 0, 'TrinityCore 3.3.5'),
    (9400453, -1, 9400428, 9400429, 9400442, 9400450, 0, 'TrinityCore 3.3.5'),
    (9400454, -1, 9400428, 9400429, 9400446, 9400450, 0, 'TrinityCore 3.3.5'),
    (9400455, -2, 9400451, 9400452, 9400453, 9400454, 0, 'TrinityCore 3.3.5'),
    (9400456, 1, 64814, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400457, -3, 9400456, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400458, -1, 9400428, 9400429, 9400434, 9400457, 0, 'TrinityCore 3.3.5'),
    (9400459, -1, 9400428, 9400429, 9400438, 9400457, 0, 'TrinityCore 3.3.5'),
    (9400460, -1, 9400428, 9400429, 9400442, 9400457, 0, 'TrinityCore 3.3.5'),
    (9400461, -1, 9400428, 9400429, 9400446, 9400457, 0, 'TrinityCore 3.3.5'),
    (9400462, -2, 9400458, 9400459, 9400460, 9400461, 0, 'TrinityCore 3.3.5'),
    (9400463, 1, 64815, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400464, -3, 9400463, 0, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400465, -1, 9400428, 9400429, 9400434, 9400464, 0, 'TrinityCore 3.3.5'),
    (9400466, -1, 9400428, 9400429, 9400438, 9400464, 0, 'TrinityCore 3.3.5'),
    (9400467, -1, 9400428, 9400429, 9400442, 9400464, 0, 'TrinityCore 3.3.5'),
    (9400468, -1, 9400428, 9400429, 9400446, 9400464, 0, 'TrinityCore 3.3.5'),
    (9400469, -2, 9400465, 9400466, 9400467, 9400468, 0, 'TrinityCore 3.3.5'),
    (9400470, 7, 202, 350, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400471, 9, 24576, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400472, 9, 24576, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400473, -2, 9400471, 9400472, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400474, 9, 24657, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400475, 9, 24657, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400476, -2, 9400474, 9400475, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400477, -2, 9400473, 9400476, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400478, 9, 25212, 2, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400479, 9, 25212, 1, 0, 0, 0, 'TrinityCore 3.3.5'),
    (9400480, -2, 9400478, 9400479, 0, 0, 0, 'TrinityCore 3.3.5');
UPDATE gossip_menu_option SET condition_id = 9400001 WHERE id = 0 AND condition_id = 0 AND menu_id IN (21);
UPDATE gossip_menu_option SET condition_id = 9400002 WHERE id = 0 AND condition_id = 0 AND menu_id IN (63, 64, 4484, 4485, 4486, 4534, 4535, 4536, 4537, 4538, 4539, 4552, 4654, 4660, 4661, 4685, 7264, 9777, 9990);
UPDATE gossip_menu_option SET condition_id = 9400002 WHERE id = 2 AND condition_id = 0 AND menu_id IN (63, 64, 4484, 4485, 4486, 4534, 4535, 4537, 4538, 4539, 4552, 4654, 4660, 4661, 4685, 6648, 7264, 9990);
UPDATE gossip_menu_option SET condition_id = 9400003 WHERE id = 0 AND condition_id = 0 AND menu_id IN (85, 141, 381, 410, 411, 436, 3984, 4502, 4512, 4513, 4540, 4541, 4542, 4561, 4562, 4576, 4658, 4659, 4676, 4690, 5061, 21221);
UPDATE gossip_menu_option SET condition_id = 9400003 WHERE id = 2 AND condition_id = 0 AND menu_id IN (6650);
UPDATE gossip_menu_option SET condition_id = 9400003 WHERE id = 5 AND condition_id = 0 AND menu_id IN (85, 141, 381, 410, 411, 436, 3984, 4502, 4512, 4513, 4540, 4541, 4542, 4561, 4562, 4576, 4658, 4659, 4676, 4690, 5061, 21221);
UPDATE gossip_menu_option SET condition_id = 9400006 WHERE id = 0 AND condition_id = 0 AND menu_id IN (262);
UPDATE gossip_menu_option SET condition_id = 9400007 WHERE id = 0 AND condition_id = 0 AND menu_id IN (523, 655, 656, 4091, 4509, 4510, 4511, 4525, 4526, 4527, 4546, 4547, 4548, 4568, 4569, 4570, 4578, 4645, 4649, 4650, 4653, 4683, 4684, 4697, 7263);
UPDATE gossip_menu_option SET condition_id = 9400007 WHERE id = 2 AND condition_id = 0 AND menu_id IN (523, 655, 656, 4091, 4509, 4510, 4511, 4525, 4526, 4527, 4546, 4547, 4548, 4568, 4569, 4570, 4578, 4645, 4649, 4650, 4653, 4683, 4684, 4697, 7263);
UPDATE gossip_menu_option SET condition_id = 9400008 WHERE id = 0 AND condition_id = 0 AND menu_id IN (3921, 3923, 3924, 3925, 3926, 4507, 4508, 4571, 4606, 4607, 4644, 4646, 4687, 4688, 7567);
UPDATE gossip_menu_option SET condition_id = 9400008 WHERE id = 2 AND condition_id = 0 AND menu_id IN (3921, 3924, 3925, 3926, 4507, 4508, 4571, 4605, 4606, 4607, 4646, 4687, 4688, 7567);
UPDATE gossip_menu_option SET condition_id = 9400008 WHERE id = 3 AND condition_id = 0 AND menu_id IN (1403);
UPDATE gossip_menu_option SET condition_id = 9400009 WHERE id = 0 AND condition_id = 0 AND menu_id IN (1503, 1522, 2381, 2383, 2384, 4503, 4504, 4505, 4567, 4603, 4604, 4609, 4610, 4641, 4642, 4643, 4655, 4656, 4667, 4681, 4682, 5818);
UPDATE gossip_menu_option SET condition_id = 9400009 WHERE id = 2 AND condition_id = 0 AND menu_id IN (1503, 1522, 2381, 2383, 2384, 4503, 4504, 4505, 4567, 4603, 4604, 4609, 4610, 4641, 4642, 4643, 4655, 4656, 4667, 4681, 4682, 6628, 7437, 7566);
UPDATE gossip_menu_option SET condition_id = 9400010 WHERE id = 0 AND condition_id = 0 AND menu_id IN (2304, 4463, 4469, 4470, 4471, 4662, 4663, 4664, 4677, 4678, 6647, 7260, 7517, 8111);
UPDATE gossip_menu_option SET condition_id = 9400010 WHERE id = 1 AND condition_id = 0 AND menu_id IN (4463);
UPDATE gossip_menu_option SET condition_id = 9400010 WHERE id = 2 AND condition_id = 0 AND menu_id IN (2304, 4469, 4470, 4471, 4662, 4677, 4678, 7260, 8111);
UPDATE gossip_menu_option SET condition_id = 9400013 WHERE id = 0 AND condition_id = 0 AND menu_id IN (2405);
UPDATE gossip_menu_option SET condition_id = 9400015 WHERE id = 0 AND condition_id = 0 AND menu_id IN (3310);
UPDATE gossip_menu_option SET condition_id = 9400019 WHERE id = 1 AND condition_id = 0 AND menu_id IN (3461);
UPDATE gossip_menu_option SET condition_id = 9400019 WHERE id = 2 AND condition_id = 0 AND menu_id IN (3461);
UPDATE gossip_menu_option SET condition_id = 9400020 WHERE id = 0 AND condition_id = 0 AND menu_id IN (3643, 3644, 3645, 4468, 4665, 4666, 4680, 4691, 7265, 7349);
UPDATE gossip_menu_option SET condition_id = 9400020 WHERE id = 1 AND condition_id = 0 AND menu_id IN (4531, 4532, 4533, 4543, 4544, 4545);
UPDATE gossip_menu_option SET condition_id = 9400020 WHERE id = 2 AND condition_id = 0 AND menu_id IN (3643, 3644, 3645, 4468, 4665, 4666, 4680, 4691, 6649, 7265, 7349);
UPDATE gossip_menu_option SET condition_id = 9400020 WHERE id = 3 AND condition_id = 0 AND menu_id IN (4521, 4522, 4523, 4531, 4532, 4533, 4543, 4544, 4545);
UPDATE gossip_menu_option SET condition_id = 9400021 WHERE id = 0 AND condition_id = 0 AND menu_id IN (4007, 4009, 4010, 4011, 4012, 4017, 4023, 4092, 4101, 4472, 4473, 4474, 4506, 4524, 4549, 4550, 4551, 4621, 4647, 4648, 4657, 4674, 4675, 4693, 4694, 4695, 7262);
UPDATE gossip_menu_option SET condition_id = 9400021 WHERE id = 2 AND condition_id = 0 AND menu_id IN (4007, 4009, 4010, 4011, 4012, 4017, 4023, 4092, 4101, 4472, 4473, 4474, 4506, 4524, 4549, 4550, 4551, 4621, 4647, 4648, 4657, 4674, 4675, 4693, 4694, 4695, 7262);
UPDATE gossip_menu_option SET condition_id = 9400021 WHERE id = 4 AND condition_id = 0 AND menu_id IN (7368);
UPDATE gossip_menu_option SET condition_id = 9400024 WHERE id = 0 AND condition_id = 0 AND menu_id IN (4018);
UPDATE gossip_menu_option SET condition_id = 9400027 WHERE id = 0 AND condition_id = 0 AND menu_id IN (4019);
UPDATE gossip_menu_option SET condition_id = 9400030 WHERE id = 0 AND condition_id = 0 AND menu_id IN (4021);
UPDATE gossip_menu_option SET condition_id = 9400031 WHERE id = 0 AND condition_id = 0 AND menu_id IN (4103, 4104, 4515, 4516, 4528, 4529, 4530, 4652, 5123, 7357, 7377, 7467, 7522, 8110);
UPDATE gossip_menu_option SET condition_id = 9400031 WHERE id = 2 AND condition_id = 0 AND menu_id IN (4103, 4104, 4515, 4516, 4528, 4529, 4530, 4652, 5123, 7357, 7467, 7522, 8110);
UPDATE gossip_menu_option SET condition_id = 9400031 WHERE id = 3 AND condition_id = 0 AND menu_id IN (7377);
UPDATE gossip_menu_option SET condition_id = 9400035 WHERE id = 0 AND condition_id = 0 AND menu_id IN (4302);
UPDATE gossip_menu_option SET condition_id = 9400043 WHERE id = 0 AND condition_id = 0 AND menu_id IN (4362);
UPDATE gossip_menu_option SET condition_id = 9400044 WHERE id = 0 AND condition_id = 0 AND menu_id IN (5349);
UPDATE gossip_menu_option SET condition_id = 9400045 WHERE id = 0 AND condition_id = 0 AND menu_id IN (6471);
UPDATE gossip_menu_option SET condition_id = 9400046 WHERE id = 0 AND condition_id = 0 AND menu_id IN (7429, 7430, 7431);
UPDATE gossip_menu_option SET condition_id = 9400049 WHERE id = 0 AND condition_id = 0 AND menu_id IN (7520, 7540);
UPDATE gossip_menu_option SET condition_id = 9400057 WHERE id = 0 AND condition_id = 0 AND menu_id IN (7582);
UPDATE gossip_menu_option SET condition_id = 9400064 WHERE id = 0 AND condition_id = 0 AND menu_id IN (7757, 7759, 7760);
UPDATE gossip_menu_option SET condition_id = 9400065 WHERE id = 0 AND condition_id = 0 AND menu_id IN (7938);
UPDATE gossip_menu_option SET condition_id = 9400066 WHERE id = 0 AND condition_id = 0 AND menu_id IN (7939);
UPDATE gossip_menu_option SET condition_id = 9400067 WHERE id = 0 AND condition_id = 0 AND menu_id IN (8021);
UPDATE gossip_menu_option SET condition_id = 9400070 WHERE id = 0 AND condition_id = 0 AND menu_id IN (8033);
UPDATE gossip_menu_option SET condition_id = 9400073 WHERE id = 0 AND condition_id = 0 AND menu_id IN (8161, 8162);
UPDATE gossip_menu_option SET condition_id = 9400076 WHERE id = 0 AND condition_id = 0 AND menu_id IN (8539);
UPDATE gossip_menu_option SET condition_id = 9400077 WHERE id = 0 AND condition_id = 0 AND menu_id IN (8560);
UPDATE gossip_menu_option SET condition_id = 9400080 WHERE id = 0 AND condition_id = 0 AND menu_id IN (8697);
UPDATE gossip_menu_option SET condition_id = 9400084 WHERE id = 0 AND condition_id = 0 AND menu_id IN (8886);
UPDATE gossip_menu_option SET condition_id = 9400087 WHERE id = 0 AND condition_id = 0 AND menu_id IN (8954);
UPDATE gossip_menu_option SET condition_id = 9400088 WHERE id = 0 AND condition_id = 0 AND menu_id IN (8991);
UPDATE gossip_menu_option SET condition_id = 9400089 WHERE id = 1 AND condition_id = 0 AND menu_id IN (8991);
UPDATE gossip_menu_option SET condition_id = 9400092 WHERE id = 2 AND condition_id = 0 AND menu_id IN (8991);
UPDATE gossip_menu_option SET condition_id = 9400097 WHERE id = 0 AND condition_id = 0 AND menu_id IN (9007);
UPDATE gossip_menu_option SET condition_id = 9400100 WHERE id = 0 AND condition_id = 0 AND menu_id IN (9010, 9011);
UPDATE gossip_menu_option SET condition_id = 9400103 WHERE id = 0 AND condition_id = 0 AND menu_id IN (9015);
UPDATE gossip_menu_option SET condition_id = 9400103 WHERE id = 1 AND condition_id = 0 AND menu_id IN (9025);
UPDATE gossip_menu_option SET condition_id = 9400106 WHERE id = 0 AND condition_id = 0 AND menu_id IN (9024);
UPDATE gossip_menu_option SET condition_id = 9400109 WHERE id = 1 AND condition_id = 0 AND menu_id IN (9024);
UPDATE gossip_menu_option SET condition_id = 9400112 WHERE id = 2 AND condition_id = 0 AND menu_id IN (9024);
UPDATE gossip_menu_option SET condition_id = 9400119 WHERE id = 3 AND condition_id = 0 AND menu_id IN (9024);
UPDATE gossip_menu_option SET condition_id = 9400125 WHERE id = 0 AND condition_id = 0 AND menu_id IN (9045);
UPDATE gossip_menu_option SET condition_id = 9400128 WHERE id = 0 AND condition_id = 0 AND menu_id IN (9143);
UPDATE gossip_menu_option SET condition_id = 9400134 WHERE id = 0 AND condition_id = 0 AND menu_id IN (9155, 9156);
UPDATE gossip_menu_option SET condition_id = 9400137 WHERE id = 0 AND condition_id = 0 AND menu_id IN (9171);
UPDATE gossip_menu_option SET condition_id = 9400139 WHERE id = 1 AND condition_id = 0 AND menu_id IN (9171);
UPDATE gossip_menu_option SET condition_id = 9400142 WHERE id = 0 AND condition_id = 0 AND menu_id IN (9190);
UPDATE gossip_menu_option SET condition_id = 9400147 WHERE id = 0 AND condition_id = 0 AND menu_id IN (9217, 9218, 9219);
UPDATE gossip_menu_option SET condition_id = 9400150 WHERE id = 0 AND condition_id = 0 AND menu_id IN (9254, 9255, 9258);
UPDATE gossip_menu_option SET condition_id = 9400153 WHERE id = 0 AND condition_id = 0 AND menu_id IN (9262);
UPDATE gossip_menu_option SET condition_id = 9400156 WHERE id = 1 AND condition_id = 0 AND menu_id IN (9262);
UPDATE gossip_menu_option SET condition_id = 9400159 WHERE id = 0 AND condition_id = 0 AND menu_id IN (9264, 9265);
UPDATE gossip_menu_option SET condition_id = 9400162 WHERE id = 0 AND condition_id = 0 AND menu_id IN (9266, 9267, 9268);
UPDATE gossip_menu_option SET condition_id = 9400165 WHERE id = 0 AND condition_id = 0 AND menu_id IN (9273, 9274, 9275, 9276);
UPDATE gossip_menu_option SET condition_id = 9400168 WHERE id = 0 AND condition_id = 0 AND menu_id IN (9280);
UPDATE gossip_menu_option SET condition_id = 9400171 WHERE id = 0 AND condition_id = 0 AND menu_id IN (9301);
UPDATE gossip_menu_option SET condition_id = 9400174 WHERE id = 0 AND condition_id = 0 AND menu_id IN (9335);
UPDATE gossip_menu_option SET condition_id = 9400185 WHERE id = 0 AND condition_id = 0 AND menu_id IN (9416);
UPDATE gossip_menu_option SET condition_id = 9400196 WHERE id = 0 AND condition_id = 0 AND menu_id IN (9422);
UPDATE gossip_menu_option SET condition_id = 9400197 WHERE id = 0 AND condition_id = 0 AND menu_id IN (9472);
UPDATE gossip_menu_option SET condition_id = 9400200 WHERE id = 0 AND condition_id = 0 AND menu_id IN (9485);
UPDATE gossip_menu_option SET condition_id = 9400201 WHERE id = 0 AND condition_id = 0 AND menu_id IN (9495);
UPDATE gossip_menu_option SET condition_id = 9400208 WHERE id = 0 AND condition_id = 0 AND menu_id IN (9496);
UPDATE gossip_menu_option SET condition_id = 9400215 WHERE id = 0 AND condition_id = 0 AND menu_id IN (9500, 9502, 9503, 9504, 9505);
UPDATE gossip_menu_option SET condition_id = 9400216 WHERE id = 0 AND condition_id = 0 AND menu_id IN (9511);
UPDATE gossip_menu_option SET condition_id = 9400223 WHERE id = 0 AND condition_id = 0 AND menu_id IN (9512);
UPDATE gossip_menu_option SET condition_id = 9400229 WHERE id = 0 AND condition_id = 0 AND menu_id IN (9537);
UPDATE gossip_menu_option SET condition_id = 9400232 WHERE id = 0 AND condition_id = 0 AND menu_id IN (9541, 9542, 9543, 9544, 9545);
UPDATE gossip_menu_option SET condition_id = 9400235 WHERE id = 1 AND condition_id = 0 AND menu_id IN (9546);
UPDATE gossip_menu_option SET condition_id = 9400236 WHERE id = 2 AND condition_id = 0 AND menu_id IN (9546);
UPDATE gossip_menu_option SET condition_id = 9400239 WHERE id = 0 AND condition_id = 0 AND menu_id IN (9568);
UPDATE gossip_menu_option SET condition_id = 9400240 WHERE id = 2 AND condition_id = 0 AND menu_id IN (9574, 9575);
UPDATE gossip_menu_option SET condition_id = 9400242 WHERE id = 1 AND condition_id = 0 AND menu_id IN (9575);
UPDATE gossip_menu_option SET condition_id = 9400242 WHERE id = 2 AND condition_id = 0 AND menu_id IN (9573);
UPDATE gossip_menu_option SET condition_id = 9400244 WHERE id = 3 AND condition_id = 0 AND menu_id IN (9573);
UPDATE gossip_menu_option SET condition_id = 9400246 WHERE id = 0 AND condition_id = 0 AND menu_id IN (9575);
UPDATE gossip_menu_option SET condition_id = 9400246 WHERE id = 1 AND condition_id = 0 AND menu_id IN (9573, 9574);
UPDATE gossip_menu_option SET condition_id = 9400248 WHERE id = 0 AND condition_id = 0 AND menu_id IN (9586);
UPDATE gossip_menu_option SET condition_id = 9400251 WHERE id = 0 AND condition_id = 0 AND menu_id IN (9603);
UPDATE gossip_menu_option SET condition_id = 9400252 WHERE id = 0 AND condition_id = 0 AND menu_id IN (9615);
UPDATE gossip_menu_option SET condition_id = 9400258 WHERE id = 1 AND condition_id = 0 AND menu_id IN (9615);
UPDATE gossip_menu_option SET condition_id = 9400259 WHERE id = 0 AND condition_id = 0 AND menu_id IN (9618);
UPDATE gossip_menu_option SET condition_id = 9400262 WHERE id = 0 AND condition_id = 0 AND menu_id IN (9621);
UPDATE gossip_menu_option SET condition_id = 9400265 WHERE id = 0 AND condition_id = 0 AND menu_id IN (9640);
UPDATE gossip_menu_option SET condition_id = 9400268 WHERE id = 0 AND condition_id = 0 AND menu_id IN (9674);
UPDATE gossip_menu_option SET condition_id = 9400279 WHERE id = 0 AND condition_id = 0 AND menu_id IN (9677);
UPDATE gossip_menu_option SET condition_id = 9400282 WHERE id = 0 AND condition_id = 0 AND menu_id IN (9678);
UPDATE gossip_menu_option SET condition_id = 9400283 WHERE id = 1 AND condition_id = 0 AND menu_id IN (9683);
UPDATE gossip_menu_option SET condition_id = 9400286 WHERE id = 0 AND condition_id = 0 AND menu_id IN (9687);
UPDATE gossip_menu_option SET condition_id = 9400287 WHERE id = 0 AND condition_id = 0 AND menu_id IN (9691, 9692, 9693, 10027);
UPDATE gossip_menu_option SET condition_id = 9400287 WHERE id = 1 AND condition_id = 0 AND menu_id IN (9691, 9692, 9693);
UPDATE gossip_menu_option SET condition_id = 9400287 WHERE id = 2 AND condition_id = 0 AND menu_id IN (9691, 9692, 9693);
UPDATE gossip_menu_option SET condition_id = 9400290 WHERE id = 0 AND condition_id = 0 AND menu_id IN (9713);
UPDATE gossip_menu_option SET condition_id = 9400299 WHERE id = 0 AND condition_id = 0 AND menu_id IN (9714);
UPDATE gossip_menu_option SET condition_id = 9400305 WHERE id = 0 AND condition_id = 0 AND menu_id IN (9724);
UPDATE gossip_menu_option SET condition_id = 9400308 WHERE id = 1 AND condition_id = 0 AND menu_id IN (9724);
UPDATE gossip_menu_option SET condition_id = 9400311 WHERE id = 2 AND condition_id = 0 AND menu_id IN (9724);
UPDATE gossip_menu_option SET condition_id = 9400314 WHERE id = 0 AND condition_id = 0 AND menu_id IN (9728);
UPDATE gossip_menu_option SET condition_id = 9400321 WHERE id = 0 AND condition_id = 0 AND menu_id IN (9732);
UPDATE gossip_menu_option SET condition_id = 9400324 WHERE id = 0 AND condition_id = 0 AND menu_id IN (9739);
UPDATE gossip_menu_option SET condition_id = 9400329 WHERE id = 1 AND condition_id = 0 AND menu_id IN (9741);
UPDATE gossip_menu_option SET condition_id = 9400332 WHERE id = 3 AND condition_id = 0 AND menu_id IN (9741);
UPDATE gossip_menu_option SET condition_id = 9400335 WHERE id = 5 AND condition_id = 0 AND menu_id IN (9741);
UPDATE gossip_menu_option SET condition_id = 9400340 WHERE id = 1 AND condition_id = 0 AND menu_id IN (9742);
UPDATE gossip_menu_option SET condition_id = 9400352 WHERE id = 2 AND condition_id = 0 AND menu_id IN (9742);
UPDATE gossip_menu_option SET condition_id = 9400353 WHERE id = 3 AND condition_id = 0 AND menu_id IN (9742);
UPDATE gossip_menu_option SET condition_id = 9400356 WHERE id = 5 AND condition_id = 0 AND menu_id IN (9742);
UPDATE gossip_menu_option SET condition_id = 9400362 WHERE id = 0 AND condition_id = 0 AND menu_id IN (9761);
UPDATE gossip_menu_option SET condition_id = 9400365 WHERE id = 0 AND condition_id = 0 AND menu_id IN (9780);
UPDATE gossip_menu_option SET condition_id = 9400366 WHERE id = 0 AND condition_id = 0 AND menu_id IN (9798);
UPDATE gossip_menu_option SET condition_id = 9400369 WHERE id = 0 AND condition_id = 0 AND menu_id IN (9806);
UPDATE gossip_menu_option SET condition_id = 9400376 WHERE id = 0 AND condition_id = 0 AND menu_id IN (9865);
UPDATE gossip_menu_option SET condition_id = 9400379 WHERE id = 0 AND condition_id = 0 AND menu_id IN (9874);
UPDATE gossip_menu_option SET condition_id = 9400384 WHERE id = 1 AND condition_id = 0 AND menu_id IN (9900);
UPDATE gossip_menu_option SET condition_id = 9400387 WHERE id = 0 AND condition_id = 0 AND menu_id IN (9907);
UPDATE gossip_menu_option SET condition_id = 9400388 WHERE id = 0 AND condition_id = 0 AND menu_id IN (9917);
UPDATE gossip_menu_option SET condition_id = 9400391 WHERE id = 0 AND condition_id = 0 AND menu_id IN (9924);
UPDATE gossip_menu_option SET condition_id = 9400394 WHERE id = 0 AND condition_id = 0 AND menu_id IN (9928);
UPDATE gossip_menu_option SET condition_id = 9400400 WHERE id = 0 AND condition_id = 0 AND menu_id IN (10005);
UPDATE gossip_menu_option SET condition_id = 9400403 WHERE id = 0 AND condition_id = 0 AND menu_id IN (10008);
UPDATE gossip_menu_option SET condition_id = 9400404 WHERE id = 0 AND condition_id = 0 AND menu_id IN (10024);
UPDATE gossip_menu_option SET condition_id = 9400408 WHERE id = 2 AND condition_id = 0 AND menu_id IN (10118);
UPDATE gossip_menu_option SET condition_id = 9400411 WHERE id = 4 AND condition_id = 0 AND menu_id IN (10118);
UPDATE gossip_menu_option SET condition_id = 9400414 WHERE id = 0 AND condition_id = 0 AND menu_id IN (10179);
UPDATE gossip_menu_option SET condition_id = 9400415 WHERE id = 0 AND condition_id = 0 AND menu_id IN (10204);
UPDATE gossip_menu_option SET condition_id = 9400416 WHERE id = 1 AND condition_id = 0 AND menu_id IN (10204);
UPDATE gossip_menu_option SET condition_id = 9400419 WHERE id = 0 AND condition_id = 0 AND menu_id IN (10218);
UPDATE gossip_menu_option SET condition_id = 9400424 WHERE id = 0 AND condition_id = 0 AND menu_id IN (10220);
UPDATE gossip_menu_option SET condition_id = 9400427 WHERE id = 0 AND condition_id = 0 AND menu_id IN (10273, 10274);
UPDATE gossip_menu_option SET condition_id = 9400448 WHERE id = 0 AND condition_id = 0 AND menu_id IN (10453);
UPDATE gossip_menu_option SET condition_id = 9400455 WHERE id = 0 AND condition_id = 0 AND menu_id IN (10456);
UPDATE gossip_menu_option SET condition_id = 9400462 WHERE id = 0 AND condition_id = 0 AND menu_id IN (10460);
UPDATE gossip_menu_option SET condition_id = 9400469 WHERE id = 0 AND condition_id = 0 AND menu_id IN (10461);
UPDATE gossip_menu_option SET condition_id = 9400470 WHERE id = 0 AND condition_id = 0 AND menu_id IN (10656, 10667);
UPDATE gossip_menu_option SET condition_id = 9400477 WHERE id = 0 AND condition_id = 0 AND menu_id IN (10929);
UPDATE gossip_menu_option SET condition_id = 9400480 WHERE id = 0 AND condition_id = 0 AND menu_id IN (11211);
