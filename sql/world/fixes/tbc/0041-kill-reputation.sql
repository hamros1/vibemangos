-- 38 old-world creatures whose death is worth reputation had none (as in 1.12, see classic/0003). The amounts were counted
-- on Classic (VMaNGOS 28acb5b and 2c96b01; upstream only); the Argent Dawn's are doubled and go on through honored, as every
-- other creature of Scholomance and Stratholme has it here.
INSERT IGNORE INTO creature_kill_reputation (creature_def_id, faction_1, max_standing_1, is_team_award_1, value_1) VALUES
    (3502, 470, 7, 0, -125), -- Ratchet Bruiser
    (4184, 609, 7, 0, -25), -- Geenia Sunshadow
    (4508, 470, 7, 0, -25), -- Willix the Importer
    (4783, 529, 7, 0, -125), -- Dawnwatcher Selgorm
    (4784, 529, 7, 0, -25), -- Argent Guard Manados
    (4786, 529, 7, 0, -125), -- Dawnwatcher Shaedlass
    (4787, 529, 7, 0, -125), -- Argent Guard Thaelrid
    (9460, 369, 7, 1, -125), -- Gadgetzan Bruiser
    (9706, 169, 7, 1, -25), -- Yorba Screwspigot
    (10305, 577, 7, 0, -25), -- Umi Rumplesnicker
    (10472, 529, 6, 0, 10), -- Scholomance Occultist
    (10475, 529, 6, 0, 10), -- Scholomance Student
    (10678, 529, 6, 0, 10), -- Plagued Hatchling
    (10697, 529, 6, 0, 10), -- Bile Slime
    (10699, 529, 6, 0, 10), -- Carrion Scarab
    (10876, 529, 6, 0, 10), -- Undead Scarab
    (11119, 577, 7, 0, -125), -- Azzleby
    (11190, 577, 7, 0, -125), -- Everlook Bruiser
    (11357, 270, 6, 0, 3), -- Son of Hakkar
    (11360, 270, 6, 0, 4), -- Zulian Cub
    (11368, 270, 6, 0, 4), -- Bloodseeker Bat
    (11796, 609, 7, 0, -25), -- Bessany Plainswind
    (11797, 609, 7, 0, -25), -- Moren Riverbend
    (11798, 609, 7, 0, -25), -- Bunthen Plainswind
    (11800, 609, 7, 0, -25), -- Silva Fil'naveth
    (11939, 609, 7, 0, -25), -- Umber
    (12021, 609, 7, 0, -25), -- Daeolyn Summerleaf
    (12024, 609, 7, 0, -25), -- Meliri
    (12029, 609, 7, 0, -25), -- Narianna
    (12042, 609, 7, 0, -25), -- Loganaar
    (13698, 609, 7, 0, -250), -- Keeper Marandis
    (14742, 577, 7, 0, -25), -- Zap Farflinger
    (15114, 270, 7, 0, 100), -- Gahz'ranka
    (15685, 369, 5, 0, 5), -- Southsea Kidnapper
    (16036, 529, 6, 0, 10), -- Frenzied Bat
    (16037, 529, 6, 0, 10), -- Plagued Bat
    (16127, 529, 6, 0, 10), -- Spectral Trainee
    (16297, 529, 6, 0, 10); -- Mutated Grub
