-- 49 more old-world sources of quest items, as in 1.12 (see classic/0006): the client's quest item lists name them. The
-- chances are VMaNGOS 95f7566's, or (6013, 9043) those of the item's other sources here.
INSERT IGNORE INTO loot
    (source, loot_id, item_id, chance_percent, group_id, min_count_or_reference, max_count, condition_id, comment)
VALUES
    ('creature', 1129, 6952, -80, 0, 1, 1, 0, 'Black Bear - Thick Bear Fur'),
    ('creature', 1988, 10639, -80, 0, 1, 1, 0, 'Grell - Hyacinth Mushroom'),
    ('creature', 2333, 3692, -80, 0, 1, 1, 0, 'Henchman Valik - Hillsbrad Human Skull'),
    ('creature', 2436, 3692, -80, 0, 1, 1, 0, 'Farmer Kent - Hillsbrad Human Skull'),
    ('creature', 2545, 3897, -10, 0, 1, 1, 0, '"Pretty Boy" Duncan - Dizzy''s Eye'),
    ('creature', 2547, 3897, -10, 0, 1, 1, 0, 'Ironpatch - Dizzy''s Eye'),
    ('creature', 3458, 5026, -25, 0, 1, 1, 0, 'Razormane Seer - Fire Tar'),
    ('creature', 3535, 5168, -80, 0, 1, 1, 0, 'Blackmoss the Fetid - Timberling Seed'),
    ('creature', 4425, 5801, -80, 0, 1, 1, 0, 'Blind Hunter - Kraul Guano'),
    ('creature', 4619, 7128, -80, 0, 1, 1, 0, 'Geltharis - Uncloven Satyr Hoof'),
    ('creature', 5352, 6258, -80, 0, 1, 1, 0, 'Old Grizzlegut - Ironfur Liver'),
    ('creature', 5832, 4895, -80, 0, 1, 1, 0, 'Thunderstomp - Thunder Lizard Horn'),
    ('creature', 6013, 7847, -30, 0, 1, 1, 0, 'Wayward Buzzard - Buzzard Gizzard'),
    ('creature', 6606, 7333, -100, 0, 1, 1, 0, 'Overseer Glibby - Overseer''s Whistle'),
    ('creature', 7070, 22229, -100, 0, 1, 1, 0, 'Condemned Cleric - Soul Ashes of the Banished'),
    ('creature', 9043, 22138, -5, 0, 1, 1, 0, 'Scarshield Grunt - Blackrock Bracer'),
    ('creature', 10647, 7128, -80, 0, 1, 1, 0, 'Prince Raze - Uncloven Satyr Hoof'),
    ('creature', 12239, 17684, -80, 0, 1, 1, 0, 'Spirit of Gelk - Theradric Crystal Carving'),
    ('creature', 12240, 17684, -80, 0, 1, 1, 0, 'Spirit of Kolk - Theradric Crystal Carving'),
    ('creature', 12241, 17684, -80, 0, 1, 1, 0, 'Spirit of Magra - Theradric Crystal Carving'),
    ('creature', 12242, 17684, -80, 0, 1, 1, 0, 'Spirit of Maraudos - Theradric Crystal Carving'),
    ('creature', 12243, 17684, -80, 0, 1, 1, 0, 'Spirit of Veng - Theradric Crystal Carving'),
    ('creature', 14229, 15881, -55, 0, 1, 1, 0, 'Accursed Slitherblade - Rackmore''s Golden Key'),
    ('creature', 14281, 3692, -80, 0, 1, 1, 0, 'Jimmy the Bleeder - Hillsbrad Human Skull'),
    ('creature', 14448, 6065, -5, 0, 1, 1, 0, 'Molt Thorn - Khadgar''s Essays on Dimensional Convergence'),
    ('creature', 15928, 22708, -1, 0, 1, 1, 0, 'Thaddius - Fate of Ramaladni'),
    ('creature', 15931, 22708, -1, 0, 1, 1, 0, 'Grobbulus - Fate of Ramaladni'),
    ('creature', 15932, 22708, -1, 0, 1, 1, 0, 'Gluth - Fate of Ramaladni'),
    ('creature', 15936, 22708, -1, 0, 1, 1, 0, 'Heigan the Unclean - Fate of Ramaladni'),
    ('creature', 15952, 22708, -1, 0, 1, 1, 0, 'Maexxna - Fate of Ramaladni'),
    ('creature', 15953, 22708, -1, 0, 1, 1, 0, 'Grand Widow Faerlina - Fate of Ramaladni'),
    ('creature', 15954, 22708, -1, 0, 1, 1, 0, 'Noth the Plaguebringer - Fate of Ramaladni'),
    ('creature', 15956, 22708, -1, 0, 1, 1, 0, 'Anub''Rekhan - Fate of Ramaladni'),
    ('creature', 16011, 22708, -1, 0, 1, 1, 0, 'Loatheb - Fate of Ramaladni'),
    ('creature', 16018, 22708, -1, 0, 1, 1, 0, 'Bile Retcher - Fate of Ramaladni'),
    ('creature', 16025, 22708, -1, 0, 1, 1, 0, 'Stitched Spewer - Fate of Ramaladni'),
    ('creature', 16028, 22708, -1, 0, 1, 1, 0, 'Patchwerk - Fate of Ramaladni'),
    ('creature', 16034, 22708, -1, 0, 1, 1, 0, 'Plague Beast - Fate of Ramaladni'),
    ('creature', 16060, 22708, -1, 0, 1, 1, 0, 'Gothik the Harvester - Fate of Ramaladni'),
    ('creature', 16061, 22708, -1, 0, 1, 1, 0, 'Instructor Razuvious - Fate of Ramaladni'),
    ('creature', 16157, 22708, -1, 0, 1, 1, 0, 'Doom Touched Warrior - Fate of Ramaladni'),
    ('creature', 16158, 22708, -1, 0, 1, 1, 0, 'Death Touched Warrior - Fate of Ramaladni'),
    ('creature', 16215, 22708, -1, 0, 1, 1, 0, 'Unholy Staff - Fate of Ramaladni'),
    ('creature', 16216, 22708, -1, 0, 1, 1, 0, 'Unholy Swords - Fate of Ramaladni'),
    ('creature', 16448, 22708, -1, 0, 1, 1, 0, 'Plagued Deathhound - Fate of Ramaladni'),
    ('creature', 16452, 22708, -1, 0, 1, 1, 0, 'Necro Knight Guardian - Fate of Ramaladni'),
    ('creature', 16505, 22708, -1, 0, 1, 1, 0, 'Naxxramas Follower - Fate of Ramaladni'),
    ('creature', 16506, 22708, -1, 0, 1, 1, 0, 'Naxxramas Worshipper - Fate of Ramaladni'),
    ('creature', 16803, 22708, -1, 0, 1, 1, 0, 'Deathknight Understudy - Fate of Ramaladni');

-- These had no loot of any kind.
UPDATE creature_def SET loot_id = id WHERE loot_id = 0 AND id IN (
    2333, 2436, 6013, 12239, 12240, 12241, 12242, 12243, 16034, 16157, 16158, 16505, 16506, 16803
);
