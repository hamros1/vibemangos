-- Argent Confessor (achievement 3802) wants five different memories of Paletress's put down: every one's death is told by
-- the same credit spell (68206), so each criterion needs to know whose it was (condition type 1, the creature's entry;
-- the criteria's names in Achievement_Criteria.dbc). Without these one memory counted for all twenty-five. Safe to run
-- twice.
REPLACE INTO achievement_criterion_condition (criterion_id, type, value_1, value_2, script_name) VALUES
    (11863, 1, 34942, 0, ''), -- Hogger
    (11904, 1, 35028, 0, ''), -- VanCleef
    (11905, 1, 35029, 0, ''), -- Mutanus
    (11906, 1, 35030, 0, ''), -- Herod
    (11907, 1, 35031, 0, ''), -- Lucifron
    (11908, 1, 35032, 0, ''), -- Thunderaan
    (11909, 1, 35033, 0, ''), -- Chromaggus
    (11910, 1, 35034, 0, ''), -- Hakkar
    (11911, 1, 35036, 0, ''), -- Vek'nilash
    (11912, 1, 35037, 0, ''), -- Kalithresh
    (11913, 1, 35038, 0, ''), -- Malchezaar
    (11914, 1, 35039, 0, ''), -- Gruul
    (11915, 1, 35040, 0, ''), -- Vashj
    (11916, 1, 35041, 0, ''), -- Archimonde
    (11917, 1, 35042, 0, ''), -- Illidan
    (11918, 1, 35043, 0, ''), -- Delrissa
    (11919, 1, 35044, 0, ''), -- M'uru
    (11920, 1, 35045, 0, ''), -- Ingvar
    (11921, 1, 35046, 0, ''), -- Cyanigosa
    (11922, 1, 35047, 0, ''), -- Eck
    (11923, 1, 35048, 0, ''), -- Onyxia
    (11924, 1, 35049, 0, ''), -- Heigan
    (11925, 1, 35050, 0, ''), -- Ignis
    (11926, 1, 35051, 0, ''), -- Vezax
    (11927, 1, 35052, 0, ''); -- Algalon
