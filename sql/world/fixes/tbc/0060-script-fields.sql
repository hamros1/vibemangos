-- Two of the scripts at a quest's end named a unit's field by another version's place in the client's list: on 2.4.3 the
-- quest giver of 943 kept offering during its scene, and Cerellean Whiteclaw (963) never stood up or knelt again.
UPDATE db_script SET data_long_1 = 168 WHERE kind = 'quest_end' AND id = 943 AND command IN (4, 5) AND data_long_1 = 147; -- UNIT_NPC_FLAGS
UPDATE db_script SET data_long_1 = 159 WHERE kind = 'quest_end' AND id = 963 AND command = 2 AND data_long_1 = 73; -- UNIT_FIELD_BYTES_1
-- A walk's first number is the script run on arrival: To Serve Kum'isha's called Nightlash up in Tirisfal.
UPDATE db_script SET data_long_1 = 0 WHERE kind = 'quest_end' AND id = 2521 AND command = 3 AND data_long_1 = 1;
