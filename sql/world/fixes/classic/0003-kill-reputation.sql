-- 58 creatures whose death is worth reputation had none: undead of Scholomance and Stratholme (529 Argent Dawn), beasts of
-- Zul'Gurub (270 Zandalar Tribe), and the townsfolk of neutral factions, whose killer is hated for it (Gadgetzan,
-- Ratchet, Everlook, Cenarion Circle). The amounts were counted on Classic (VMaNGOS 28acb5b and 2c96b01; upstream only).
INSERT IGNORE INTO creature_kill_reputation (creature_def_id, faction_1, max_standing_1, is_team_award_1, value_1) VALUES
    (676, 21, 5, 0, 5), -- Venture Co. Surveyor
    (3502, 470, 7, 0, -125), -- Ratchet Bruiser
    (4184, 609, 7, 0, -25), -- Geenia Sunshadow
    (4508, 470, 7, 0, -25), -- Willix the Importer
    (4783, 529, 7, 0, -125), -- Dawnwatcher Selgorm
    (4784, 529, 7, 0, -25), -- Argent Guard Manados
    (4786, 529, 7, 0, -125), -- Dawnwatcher Shaedlass
    (4787, 529, 7, 0, -125), -- Argent Guard Thaelrid
    (7805, 369, 3, 1, 5), -- Wastewander Scofflaw
    (9460, 369, 7, 1, -125), -- Gadgetzan Bruiser
    (9706, 169, 7, 1, -25), -- Yorba Screwspigot
    (10305, 577, 7, 0, -25), -- Umi Rumplesnicker
    (10383, 529, 5, 0, 5), -- Broken Cadaver
    (10387, 529, 5, 0, 5), -- Vengeful Phantom
    (10388, 529, 5, 0, 5), -- Spiteful Phantom
    (10389, 529, 5, 0, 5), -- Wrath Phantom
    (10393, 529, 7, 0, 25), -- Skul
    (10394, 529, 7, 0, 5), -- Black Guard Sentry
    (10411, 529, 5, 0, 5), -- Eye of Naxxramas
    (10475, 529, 5, 0, 5), -- Scholomance Student
    (10506, 529, 7, 0, 25), -- Kirtonos the Herald
    (10516, 529, 7, 0, 25), -- The Unforgiven
    (10678, 529, 5, 0, 5), -- Plagued Hatchling
    (10697, 529, 5, 0, 5), -- Bile Slime
    (10699, 529, 5, 0, 5), -- Carrion Scarab
    (10808, 529, 7, 0, 25), -- Timmy the Cruel
    (10836, 529, 4, 0, 5), -- Farmer Dalson
    (10876, 529, 5, 0, 5), -- Undead Scarab
    (11058, 529, 7, 0, 25), -- Fras Siabi
    (11075, 529, 5, 0, 15), -- Cauldron Lord Bilemaw
    (11076, 529, 5, 0, 15), -- Cauldron Lord Razarch
    (11077, 529, 5, 0, 15), -- Cauldron Lord Malvinious
    (11078, 529, 5, 0, 15), -- Cauldron Lord Soulwrath
    (11119, 577, 7, 0, -125), -- Azzleby
    (11190, 577, 7, 0, -125), -- Everlook Bruiser
    (11357, 270, 5, 0, 3), -- Son of Hakkar
    (11360, 270, 5, 0, 4), -- Zulian Cub
    (11368, 270, 5, 0, 4), -- Bloodseeker Bat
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
    (14372, 576, 5, 0, 5), -- Winterfall Ambusher
    (14516, 529, 5, 0, 25), -- Death Knight Darkreaver
    (14742, 577, 7, 0, -25), -- Zap Farflinger
    (14988, 270, 7, 0, 15), -- Ohgan
    (15114, 270, 7, 0, 100), -- Gahz'ranka
    (15685, 369, 5, 0, 5), -- Southsea Kidnapper
    (16036, 529, 5, 0, 5), -- Frenzied Bat
    (16037, 529, 5, 0, 5), -- Plagued Bat
    (16127, 529, 5, 0, 5), -- Spectral Trainee
    (16297, 529, 5, 0, 5); -- Mutated Grub

-- The Venture Company of Stranglethorn is worth 5 to Booty Bay, not 25, and the Wastewanders 5 to Gadgetzan, not 10
-- (the same source). Their Lumberjack had 5 already.
UPDATE creature_kill_reputation SET value_1 = 5
WHERE creature_def_id IN (674, 675, 677, 1094, 1095, 1096, 1097, 4260) AND faction_1 = 21 AND value_1 = 25;
UPDATE creature_kill_reputation SET value_1 = 5
WHERE creature_def_id IN (5615, 5616, 5617, 5618, 5623) AND faction_1 = 369 AND value_1 = 10;
