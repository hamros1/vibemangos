-- 24 more old-world sources of quest items, as in 1.12 and 2.4.3 (see classic/0006): the client's quest item lists name
-- them. Every quest had another source already. The chances are VMaNGOS 95f7566's.
INSERT IGNORE INTO loot
    (source, loot_id, item_id, chance_percent, group_id, min_count_or_reference, max_count, condition_id, comment)
VALUES
    ('creature', 1000334, 7906, -20, 0, 1, 1, 0, 'Gath''Ilzogg - Horns of Nez''ra'),
    ('creature', 1000486, 7906, -20, 0, 1, 1, 0, 'Tharil''zun - Horns of Nez''ra'),
    ('creature', 1001129, 6952, -80, 0, 1, 1, 0, 'Black Bear - Thick Bear Fur'),
    ('creature', 1001988, 10639, -80, 0, 1, 1, 0, 'Grell - Hyacinth Mushroom'),
    ('creature', 1002545, 3897, -10, 0, 1, 1, 0, '"Pretty Boy" Duncan - Dizzy''s Eye'),
    ('creature', 1002547, 3897, -10, 0, 1, 1, 0, 'Ironpatch - Dizzy''s Eye'),
    ('creature', 1002744, 4616, -5, 0, 1, 1, 0, 'Shadowforge Commander - Ryedol''s Lucky Pick'),
    ('creature', 1003535, 5168, -80, 0, 1, 1, 0, 'Blackmoss the Fetid - Timberling Seed'),
    ('creature', 1004368, 22094, -15, 0, 1, 1, 0, 'Strashaz Myrmidon - Bloodkelp'),
    ('creature', 1004425, 5801, -80, 0, 1, 1, 0, 'Blind Hunter - Kraul Guano'),
    ('creature', 1004619, 7128, -80, 0, 1, 1, 0, 'Geltharis - Uncloven Satyr Hoof'),
    ('creature', 1005352, 6258, -80, 0, 1, 1, 0, 'Old Grizzlegut - Ironfur Liver'),
    ('creature', 1005832, 4895, -80, 0, 1, 1, 0, 'Thunderstomp - Thunder Lizard Horn'),
    ('creature', 1007068, 22229, -100, 0, 1, 1, 0, 'Condemned Acolyte - Soul Ashes of the Banished'),
    ('creature', 1007069, 22229, -100, 0, 1, 1, 0, 'Condemned Monk - Soul Ashes of the Banished'),
    ('creature', 1007070, 22229, -100, 0, 1, 1, 0, 'Condemned Cleric - Soul Ashes of the Banished'),
    ('creature', 1009043, 22138, -5, 0, 1, 1, 0, 'Scarshield Grunt - Blackrock Bracer'),
    ('creature', 1010647, 7128, -80, 0, 1, 1, 0, 'Prince Raze - Uncloven Satyr Hoof'),
    ('creature', 1011469, 22224, -20, 0, 1, 1, 0, 'Eldreth Seether - Jeering Spectre''s Essence'),
    ('creature', 1014229, 15881, -55, 0, 1, 1, 0, 'Accursed Slitherblade - Rackmore''s Golden Key'),
    ('creature', 1014281, 3692, -80, 0, 1, 1, 0, 'Jimmy the Bleeder - Hillsbrad Human Skull'),
    ('creature', 1014340, 11674, -80, 0, 1, 1, 0, 'Alshirr Banebreath - Jadefire Felbind'),
    ('creature', 1014448, 6065, -5, 0, 1, 1, 0, 'Molt Thorn - Khadgar''s Essays on Dimensional Convergence'),
    ('creature', 1016072, 22094, -15, 0, 1, 1, 0, 'Tidelord Rrurgaz - Bloodkelp');
