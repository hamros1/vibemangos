-- Database scripts that set, add or take off bits of a unit's field name it by its place in the client's list, and these
-- rows had 2.4.3's places (two had others): on 3.3.5a they wrote into unrelated fields, so a creature meant to become
-- attackable never did, and none knelt, sat or stopped offering its services. The places are 3.3.5a's update fields.
UPDATE db_script SET data_long_1 = CASE data_long_1
        WHEN 46 THEN 59   -- UNIT_FIELD_FLAGS
        WHEN 73 THEN 74   -- UNIT_FIELD_BYTES_1
        WHEN 159 THEN 74
        WHEN 147 THEN 82  -- UNIT_NPC_FLAGS
        WHEN 168 THEN 82
        WHEN 169 THEN 83  -- UNIT_NPC_EMOTESTATE
        WHEN 209 THEN 122 -- UNIT_FIELD_BYTES_2
    END
    WHERE command IN (2, 4, 5) AND data_long_1 IN (46, 73, 147, 159, 168, 169, 209);
-- To Serve Kum'isha: on reaching her crate, Kum'isha ran the script numbered 1, which calls Nightlash up in Tirisfal.
UPDATE db_script SET data_long_1 = 0 WHERE kind = 'quest_end' AND id = 2521 AND command = 3 AND data_long_1 = 1;
