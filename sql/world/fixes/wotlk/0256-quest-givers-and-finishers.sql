-- Who gives and who takes quests that the old world data had already: the importer added givers and finishers for new
-- quests only, so those whose people changed by 3.3.5a (King Varian for Bolvar, Bragor for Varimathras, the trainers
-- who send their young to one another, the holidays) had nobody to hand in to, or nobody to begin with.

-- Givers that CMaNGOS and TrinityCore both have.
INSERT IGNORE INTO quest_starter_creature (creature_def_id, quest_id) VALUES
    (29611, 396), -- King Varian Wrynn: An Audience with the King
    (2081, 489), -- Sentinel Kyra Starsong: Seek Redemption!
    (2151, 489), -- Moon Priestess Amara: Seek Redemption!
    (2155, 489), -- Sentinel Shayla Nightbreeze: Seek Redemption!
    (2500, 614), -- Captain Hecklebury Smotts: The Captain's Chest
    (4968, 1267), -- Lady Jaina Proudmoore: The Missing Diplomat
    (5480, 1638), -- Ilsa Corbin: A Warrior's Training
    (6826, 2204), -- Talvash del Kissel: Restoring the Necklace
    (16651, 2861), -- Zaedana: Tabetha's Task
    (24473, 2963), -- Lead Archaeologist Malzie: Portents of Uldum
    (3066, 2986), -- Narm Skychaser: Call of Water
    (36208, 3122), -- Xerash Fireblade: Return to Witch Doctor Uzer'i
    (29611, 6182), -- King Varian Wrynn: The First and the Last
    (29611, 6187), -- King Varian Wrynn: Order Must Be Restored
    (13434, 7042), -- Macey Jinglepocket: Stolen Winter Veil Treats
    (10879, 7492), -- Harbinger Balthazad: Camp Mojache
    (10881, 7492), -- Bluff Runner Windstrider: Camp Mojache
    (20724, 7492), -- Herald Amorlin: Camp Mojache
    (20722, 7494), -- Herald Bran'daan: Feathermoon Stronghold
    (5753, 7562), -- Martha Strain: Mor'zul Bloodbringer
    (29611, 7782), -- King Varian Wrynn: The Lord of Blackrock
    (20604, 7792), -- Dugiru: A Donation of Wool
    (20604, 7798), -- Dugiru: A Donation of Silk
    (918, 8233), -- Osborne the Night Man: A Simple Request
    (5167, 8233), -- Fenthwick: A Simple Request
    (3047, 8250), -- Archmage Shymm: Magecraft
    (6018, 8254), -- Ur'kyo: Cenarion Aid
    (16500, 9290), -- Valaatu: Mage Training
    (16681, 9601), -- Champion Bachi: To The Bulwark
    (18020, 10066), -- Defender Adrielle: Oh, the Tangled Webs They Weave
    (18024, 10066), -- Defender Sorli: Oh, the Tangled Webs They Weave
    (18020, 10067), -- Defender Adrielle: Fouled Water Spirits
    (18024, 10067), -- Defender Sorli: Fouled Water Spirits
    (14725, 10352), -- Raedon Duskstriker: A Donation of Wool
    (14725, 10354), -- Raedon Duskstriker: A Donation of Silk
    (16771, 10371), -- Ahonan: Yorus Barleybrew
    (20722, 10373), -- Herald Bran'daan: A Call to Arms: The Plaguelands!
    (20724, 10374), -- Herald Amorlin: A Call to Arms: The Plaguelands!
    (16576, 10388), -- Overlord Hun Maimfist: Return to Thrallmar
    (20677, 10403), -- Morod the Windstirrer: Naladu
    (20679, 10403), -- Aylaan the Waterwaker: Naladu
    (16739, 10520), -- Caregiver Breel: Assisting Arch Druid Staghelm
    (23271, 11038), -- Vindicator Kaan: Assist Exarch Orelis
    (23272, 11039), -- Arcanist Savan: Report to Spymaster Thalodien
    (28126, 12513); -- Don Carlos: Nice Hat...

-- Finishers that both have.
INSERT IGNORE INTO quest_finisher_creature (creature_def_id, quest_id) VALUES
    (29611, 396), -- King Varian Wrynn: An Audience with the King
    (2500, 614), -- Captain Hecklebury Smotts: The Captain's Chest
    (6826, 2201), -- Talvash del Kissel: Find the Gems
    (5901, 2986), -- Islen Waterseer: Call of Water
    (36208, 3121), -- Xerash Fireblade: A Strange Request
    (36273, 6144), -- Bragor Bloodfist: The Call to Command
    (29611, 6186), -- King Varian Wrynn: The Blightcaller Cometh
    (29611, 6187), -- King Varian Wrynn: Order Must Be Restored
    (29611, 7781), -- King Varian Wrynn: The Lord of Blackrock
    (14392, 7784), -- Overlord Runthak: The Lord of Blackrock
    (20604, 7792), -- Dugiru: A Donation of Wool
    (20604, 7798), -- Dugiru: A Donation of Silk
    (16500, 9290), -- Valaatu: Mage Training
    (18252, 9984), -- Andarl: Host of the Hidden City
    (18383, 9985), -- Kurgatok: Host of the Hidden City
    (14725, 10352), -- Raedon Duskstriker: A Donation of Wool
    (14725, 10354), -- Raedon Duskstriker: A Donation of Silk
    (6166, 10371), -- Yorus Barleybrew: Yorus Barleybrew
    (10838, 10373), -- Commander Ashlam Valorfist: A Call to Arms: The Plaguelands!
    (10837, 10374), -- High Executor Derrington: A Call to Arms: The Plaguelands!
    (22278, 10842), -- High Priest Orglum: Vengeful Souls
    (22823, 10945), -- Hch'uu: Hch'uu and the Mushroom People
    (18072, 10953), -- Elementalist Sharvak: Visit the Throne of the Elements
    (22836, 10954), -- Jheel: Jheel is at Aeris Landing!
    (17538, 10956), -- O'ros: The Seat of the Naaru
    (17204, 10968), -- Farseer Nobundo: Call on the Farseer
    (25975, 11882), -- Master Fire Eater: Playing with Fire
    (25324, 11886), -- Earthen Ring Guide: Unusual Activity
    (25324, 11891), -- Earthen Ring Guide: An Innocent Disguise
    (25710, 11955), -- Numa Cloudsister: Ahune, the Frost Lord
    (26221, 12012), -- Earthen Ring Elder: Inform the Elder
    (28126, 12513); -- Don Carlos: Nice Hat...

-- Givers of TrinityCore's only: any trainer of the class, the holidays' quests.
INSERT IGNORE INTO quest_starter_creature (creature_def_id, quest_id) VALUES
    (415, 1097), -- Verner Osgood: Elmore's Task
    (23951, 1220), -- Lieutenant Aden: Captain Vimes
    (6120, 1798), -- Lago Blackwrench: Seeking Strahad
    (5144, 1939), -- Bink: High Sorcerer Andromath
    (17513, 1939), -- Harnan: High Sorcerer Andromath
    (16652, 1943), -- Quithas: Speak with Deino
    (2128, 1959), -- Cain Firesong: Report to Anastasia
    (3049, 1959), -- Thurston Xane: Report to Anastasia
    (5880, 1959), -- Un'Thuwa: Report to Anastasia
    (7009, 2358), -- Arantir: Horns of Nez'ra
    (16646, 3001), -- Alamma: Seeking Strahad
    (16646, 4968), -- Alamma: Knowledge of the Orb of Orahil
    (3602, 5923), -- Kal: Heeding the Call
    (16721, 5925), -- Shalannius: Heeding the Call
    (3064, 5926), -- Gennia Runetotem: Heeding the Call
    (3060, 5927), -- Gart Mistrunner: Heeding the Call
    (16655, 5928), -- Harene Plainwalker: Heeding the Call
    (3171, 6065), -- Thotar: The Hunter's Path
    (3038, 6066), -- Kary Thunderhorn: The Hunter's Path
    (3061, 6067), -- Lanka Farshot: The Hunter's Path
    (3154, 6067), -- Jen'shan: The Hunter's Path
    (3407, 6067), -- Sian'dur: The Hunter's Path
    (16271, 6067), -- Telenus: The Hunter's Path
    (3038, 6068), -- Kary Thunderhorn: The Hunter's Path
    (3061, 6069), -- Lanka Farshot: The Hunter's Path
    (3154, 6069), -- Jen'shan: The Hunter's Path
    (16271, 6069), -- Telenus: The Hunter's Path
    (3407, 6070), -- Sian'dur: The Hunter's Path
    (3596, 6071), -- Ayanna Everstride: The Hunter's Path
    (4205, 6071), -- Dorion: The Hunter's Path
    (895, 6072), -- Thorgas Grimson: The Hunter's Path
    (5117, 6072), -- Regnus Thundergranite: The Hunter's Path
    (11807, 6072), -- Tristane Shadowstone: The Hunter's Path
    (5515, 6073), -- Einris Brightspear: The Hunter's Path
    (16738, 6073), -- Deremiis: The Hunter's Path
    (17110, 6073), -- Acteon: The Hunter's Path
    (3596, 6074), -- Ayanna Everstride: The Hunter's Path
    (4146, 6074), -- Jocaste: The Hunter's Path
    (4205, 6074), -- Dorion: The Hunter's Path
    (5117, 6074), -- Regnus Thundergranite: The Hunter's Path
    (16738, 6074), -- Deremiis: The Hunter's Path
    (17110, 6074), -- Acteon: The Hunter's Path
    (895, 6075), -- Thorgas Grimson: The Hunter's Path
    (11807, 6075), -- Tristane Shadowstone: The Hunter's Path
    (14387, 7487), -- Lothos Riftwaker: Attunement to the Core
    (3039, 8151), -- Holt Thunderhorn: The Hunter's Charm
    (3352, 8151), -- Ormak Grimshot: The Hunter's Charm
    (15502, 8659), -- Andorgos: Striker's Pauldrons
    (3038, 9617), -- Kary Thunderhorn: Seek the Farstriders
    (3061, 9617), -- Lanka Farshot: Seek the Farstriders
    (3154, 9617), -- Jen'shan: Seek the Farstriders
    (3171, 9617), -- Thotar: Seek the Farstriders
    (3407, 9617), -- Sian'dur: Seek the Farstriders
    (16271, 9617), -- Telenus: Seek the Farstriders
    (895, 9757), -- Thorgas Grimson: Seek Huntress Kella Nightbow
    (3596, 9757), -- Ayanna Everstride: Seek Huntress Kella Nightbow
    (4146, 9757), -- Jocaste: Seek Huntress Kella Nightbow
    (4205, 9757), -- Dorion: Seek Huntress Kella Nightbow
    (5117, 9757), -- Regnus Thundergranite: Seek Huntress Kella Nightbow
    (5515, 9757), -- Einris Brightspear: Seek Huntress Kella Nightbow
    (11807, 9757), -- Tristane Shadowstone: Seek Huntress Kella Nightbow
    (16738, 9757), -- Deremiis: Seek Huntress Kella Nightbow
    (20130, 10296), -- Andormu: The Black Morass
    (16647, 10789), -- Talionia: Return to Carendin Halgar
    (16647, 10790), -- Talionia: Return to Gan'rul Bloodeye
    (23486, 11117), -- Goldark Snipehunter: Catch the Wild Wolpertinger!
    (23486, 11118), -- Goldark Snipehunter: Pink Elekks On Parade
    (24657, 11120), -- Glodrak Huntsniper: Pink Elekks On Parade
    (23904, 11242), -- Sir Thomas: Free at Last!
    (23904, 11403), -- Sir Thomas: Free at Last!
    (24657, 11431), -- Glodrak Huntsniper: Catch the Wild Wolpertinger!
    (24710, 11442), -- Ipfelkofer Ironkeg: Welcome to Brewfest!
    (24711, 11447); -- Tapper Swindlekeg: Welcome to Brewfest!

-- Finishers of TrinityCore's only, of quests that had none.
INSERT IGNORE INTO quest_finisher_creature (creature_def_id, quest_id) VALUES
    (3171, 6070), -- Thotar: The Hunter's Path
    (14387, 7487), -- Lothos Riftwaker: Attunement to the Core
    (23486, 11117), -- Goldark Snipehunter: Catch the Wild Wolpertinger!
    (23486, 11118), -- Goldark Snipehunter: Pink Elekks On Parade
    (24657, 11120), -- Glodrak Huntsniper: Pink Elekks On Parade
    (24519, 11242), -- Costumed Orphan Matron: Free at Last!
    (23973, 11403), -- Masked Orphan Matron: Free at Last!
    (24657, 11431), -- Glodrak Huntsniper: Catch the Wild Wolpertinger!
    (24710, 11442), -- Ipfelkofer Ironkeg: Welcome to Brewfest!
    (24711, 11447), -- Tapper Swindlekeg: Welcome to Brewfest!
    (26221, 11917), -- Earthen Ring Elder: Striking Back
    (26221, 11947), -- Earthen Ring Elder: Striking Back
    (26221, 11948), -- Earthen Ring Elder: Striking Back
    (26221, 11952), -- Earthen Ring Elder: Striking Back
    (26221, 11953), -- Earthen Ring Elder: Striking Back
    (26221, 11954); -- Earthen Ring Elder: Striking Back

-- Of CMaNGOS's only: Warlord Goretooth begins the Horde's Blackrock chain; King Varian in Bolvar's place.
INSERT IGNORE INTO quest_starter_creature (creature_def_id, quest_id) VALUES
    (9077, 4903), -- Warlord Goretooth: Warlord's Command
    (29611, 7496); -- King Varian Wrynn: Celebrating Good Times

-- Of CMaNGOS's only: their old finishers, Varimathras and Bolvar, are gone.
INSERT IGNORE INTO quest_finisher_creature (creature_def_id, quest_id) VALUES
    (36273, 6522), -- Bragor Bloodfist: An Unholy Alliance
    (29611, 7495); -- King Varian Wrynn: Victory for the Alliance

INSERT IGNORE INTO quest_finisher_gameobject (gameobject_def_id, quest_id) VALUES (187954, 11766); -- a Horde Bonfire

-- Theirs alone now: both cores have the other in their place. (Who has such a quest already may still hand it in there.)
DELETE FROM quest_starter_creature WHERE (creature_def_id, quest_id) IN ((4967, 1267), (3216, 3122), (13433, 7042), (14725, 7792), (14725, 7798), (20604, 10352), (20604, 10354), (28126, 12515));
DELETE FROM quest_finisher_gameobject WHERE gameobject_def_id = 184830 AND quest_id = 10842; -- High Priest Orglum

-- Chains 3.3.5a no longer begins, as their last people are gone: Onyxia's attunement (4182), the Deathstalkers (1886, to
-- Varimathras), Proof of Treachery (11222, to Bolvar). Neither core has a giver for them.
DELETE FROM quest_starter_creature WHERE (creature_def_id, quest_id) IN ((9562, 4182), (6467, 1886), (4968, 11222));

-- A hunter trainer with quests who did not carry the quest giver's mark.
UPDATE creature_def SET npc_flags = npc_flags | 2 WHERE id IN (
    16271); -- Telenus
