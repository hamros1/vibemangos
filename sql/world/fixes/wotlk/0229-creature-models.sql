-- A creature with an invisible model beside others now shows the invisible one (`ClientData.unseenModel`): those were
-- infernals, imps and rabbits standing where a spell or a script needs a mark. These are meant to be seen, or show
-- neither of their models: Skybreaker's and the demolishers' seats, harpoon guns, relics, portals, the Shattered
-- Sun's soldiers, the dead of the caravan and the mage hunters. TrinityCore's placements and CMaNGOS's model odds have these.
UPDATE creature_def SET display_id_1 = 22862, display_id_2 = 0, display_id_3 = 0, display_id_4 = 0 WHERE id = 18562; -- Purple Ground Rune
UPDATE creature_def SET display_id_1 = 14515, display_id_2 = 0, display_id_3 = 0, display_id_4 = 0 WHERE id = 21060; -- Enraged Air Spirit
UPDATE creature_def SET display_id_1 = 24780, display_id_2 = 0, display_id_3 = 0, display_id_4 = 0 WHERE id = 24439; -- Sack of Relics
UPDATE creature_def SET display_id_1 = 22524, display_id_2 = 0, display_id_3 = 0, display_id_4 = 0 WHERE id = 24694; -- Vrykul Harpoon Gun (Wyrmskull)
UPDATE creature_def SET display_id_1 = 22522, display_id_2 = 0, display_id_3 = 0, display_id_4 = 0 WHERE id = 24701; -- Large Vrykul Harpoon Gun
UPDATE creature_def SET display_id_1 = 17856, display_id_2 = 0, display_id_3 = 0, display_id_4 = 0 WHERE id = 24820; -- Iron Dwarf Relic
UPDATE creature_def SET display_id_1 = 17856, display_id_2 = 0, display_id_3 = 0, display_id_4 = 0 WHERE id = 24824; -- Iron Dwarf Relic
UPDATE creature_def SET display_id_1 = 22670, display_id_2 = 0, display_id_3 = 0, display_id_4 = 0 WHERE id = 24853; -- Wheelbarrow
UPDATE creature_def SET display_id_1 = 22728, display_id_2 = 0, display_id_3 = 0, display_id_4 = 0 WHERE id = 24915; -- Snowball Stampede
UPDATE creature_def SET display_id_1 = 22742, display_id_2 = 0, display_id_3 = 0, display_id_4 = 0 WHERE id = 24925; -- Boss Portal: Purple (3.00)
UPDATE creature_def SET display_id_1 = 22911, display_id_2 = 0, display_id_3 = 0, display_id_4 = 0 WHERE id = 24938; -- Shattered Sun Marksman
UPDATE creature_def SET display_id_1 = 22753, display_id_2 = 22911, display_id_3 = 0, display_id_4 = 0 WHERE id = 25115; -- Shattered Sun Warrior
UPDATE creature_def SET display_id_1 = 23246, display_id_2 = 23247, display_id_3 = 23248, display_id_4 = 23249 WHERE id = 25342; -- Dead Caravan Guard
UPDATE creature_def SET display_id_1 = 23124, display_id_2 = 23125, display_id_3 = 23126, display_id_4 = 0 WHERE id = 25343; -- Dead Caravan Worker
UPDATE creature_def SET display_id_1 = 23832, display_id_2 = 23833, display_id_3 = 6762, display_id_4 = 14886 WHERE id = 26477; -- Dead Mage Hunter
UPDATE creature_def SET display_id_1 = 24914, display_id_2 = 0, display_id_3 = 0, display_id_4 = 0 WHERE id = 27905; -- Wintergrasp Bomber Cockpit
UPDATE creature_def SET display_id_1 = 9510, display_id_2 = 0, display_id_3 = 0, display_id_4 = 0 WHERE id = 30741; -- Shadron Portal
UPDATE creature_def SET display_id_1 = 24914, display_id_2 = 0, display_id_3 = 0, display_id_4 = 0 WHERE id = 33114; -- Flame Leviathan Seat
UPDATE creature_def SET display_id_1 = 28469, display_id_2 = 0, display_id_3 = 0, display_id_4 = 0 WHERE id = 33143; -- Overload Control Device
UPDATE creature_def SET display_id_1 = 24914, display_id_2 = 0, display_id_3 = 0, display_id_4 = 0 WHERE id = 33146; -- Demolisher Engineering Console (Old)
UPDATE creature_def SET display_id_1 = 24914, display_id_2 = 0, display_id_3 = 0, display_id_4 = 0 WHERE id = 33167; -- Salvaged Demolisher Mechanic Seat
UPDATE creature_def SET display_id_1 = 30998, display_id_2 = 0, display_id_3 = 0, display_id_4 = 0 WHERE id = 39057; -- [DND] Fire Strat Auto
UPDATE creature_def SET display_id_1 = 31878, display_id_2 = 0, display_id_3 = 0, display_id_4 = 0 WHERE id = 39903; -- Irradiator 3000
INSERT IGNORE INTO creature_model (display_id, bounding_radius, combat_reach, gender) VALUES
    (22522,1,1,2), (22524,1.25,1.25,2), (22670,0,0,2), (22728,0,0,2), (23124,0.372,1.5,0), (23125,0.383,1.5,0),
    (23126,0.236,1.5,1), (23246,0.372,1.5,0), (23247,0.383,1.5,0), (23248,0.236,1.5,1), (23249,0.9747,4.05,0),
    (23832,0.3366,1.65,0), (23833,0.4213,1.65,1), (24780,2.5,5,2), (24914,0,0,2), (28469,1.44,4.5,2), (30998,0,0,2),
    (31878,0,0,2);
