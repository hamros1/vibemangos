-- Quests offered before the ones they follow: their own text speaks of those as done, and CMaNGOS asks for them.

UPDATE quest SET prev_quest_id = -1654 WHERE id = 1655; -- Bailor's Ore Shipment: while on The Test of Righteousness
UPDATE quest SET prev_quest_id = 8481 WHERE id IN (8484, 8485); -- The Brokering of Peace
UPDATE quest SET prev_quest_id = 10253 WHERE id = 10164; -- Everything Will Be Alright: Levixus is destroyed
UPDATE quest SET prev_quest_id = 12160 WHERE id = 12161; -- Ruuna the Blind (Alliance)
UPDATE quest SET prev_quest_id = 12422 WHERE id = 12425; -- Ruuna the Blind (Horde)
UPDATE quest SET prev_quest_id = 12205 WHERE id = 12245; -- No Mercy for the Captured
UPDATE quest SET prev_quest_id = 12259 WHERE id = 12451; -- Onward to Camp Oneqwah
UPDATE quest SET prev_quest_id = 12924 WHERE id = 12975; -- In Memoriam
UPDATE quest SET prev_quest_id = 13034 WHERE id = 13037; -- Memories of Stormhoof
-- The Thane of Voldrune (Alliance): the talismans taken and his ranks thinned, both.
UPDATE quest SET next_quest_id = 12255 WHERE id IN (12222, 12223);
-- A Donation of Runecloth: after a city's wool, silk and mageweave, all three.
UPDATE quest SET next_quest_id = 7795, exclusive_group = -7791 WHERE id IN (7791, 7793, 7794);
UPDATE quest SET next_quest_id = 7800, exclusive_group = -7792 WHERE id IN (7792, 7798, 7799);
UPDATE quest SET next_quest_id = 7805, exclusive_group = -7802 WHERE id IN (7802, 7803, 7804);
UPDATE quest SET next_quest_id = 7811, exclusive_group = -7807 WHERE id IN (7807, 7808, 7809);
UPDATE quest SET next_quest_id = 7818, exclusive_group = -7813 WHERE id IN (7813, 7814, 7817);
UPDATE quest SET next_quest_id = 7823, exclusive_group = -7820 WHERE id IN (7820, 7821, 7822);
UPDATE quest SET next_quest_id = 7824, exclusive_group = -7826 WHERE id IN (7826, 7827, 7831);
UPDATE quest SET next_quest_id = 7836, exclusive_group = -7833 WHERE id IN (7833, 7834, 7835);
-- Trial of the Naaru: Magtheridon: "only one obstacle remains" of the four, so the other three are done.
REPLACE INTO world_condition (id, type, value_1, value_2, value_3, value_4, flags, comment) VALUES
    (9425580, 8, 10884, 0, 0, 0, 0, 'Done Trial of the Naaru: Mercy'),
    (9425581, 8, 10885, 0, 0, 0, 0, 'Done Trial of the Naaru: Strength'),
    (9425582, 8, 10886, 0, 0, 0, 0, 'Done Trial of the Naaru: Tenacity'),
    (9425583, -1, 9425580, 9425581, 9425582, 0, 0, 'Done the first three Trials of the Naaru');
UPDATE quest SET required_condition = 9425583 WHERE id = 10888;
