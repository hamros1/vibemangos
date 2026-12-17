-- Quests that could never be completed: they carry the mark "completed by an event" (special flag 2), which TrinityCore's
-- creature rules fire and nothing here does. Their own objectives (a kill, a lever, an item) complete them, as in 2.4.3.
UPDATE quest SET special_flags = special_flags & ~2 WHERE id IN (
    4022,                                                   -- A Taste of Flame
    4786, 4964, 4975,                                       -- the warlock's robe and orbs: wait for Menara Voidrender
    5056,                                                   -- Shy-Rotam
    8945,                                                   -- Dead Man's Plea
    9625, 10344,                                            -- Elekks Are Serious Business, Wing Commander Gryphongar
    9678,                                                   -- The First Trial
    9962, 9967, 9970, 9972, 9973, 9977,                     -- the Ring of Blood
    9978,                                                   -- By Any Means Necessary
    10248,                                                  -- You, Robot
    10299, 10321, 10322, 10323, 10329, 10330, 10338, 10365, -- the manaforges
    10855, 10923);                                          -- Fel Reavers, No Thanks!, Evil Draws Near

-- The Ring of Blood's quests are done by the fighter's death; their kills were lost with TrinityCore's rows.
UPDATE quest SET required_npc_or_gameobject_1 = 18398, required_npc_or_gameobject_count_1 = 1 WHERE id = 9962; -- Brokentoe
UPDATE quest SET required_npc_or_gameobject_1 = 18399, required_npc_or_gameobject_count_1 = 2 WHERE id = 9967; -- Murkblood Twin
UPDATE quest SET required_npc_or_gameobject_1 = 18400, required_npc_or_gameobject_count_1 = 1 WHERE id = 9970; -- Rokdar
UPDATE quest SET required_npc_or_gameobject_1 = 18401, required_npc_or_gameobject_count_1 = 1 WHERE id = 9972; -- Skra'gath
UPDATE quest SET required_npc_or_gameobject_1 = 18402, required_npc_or_gameobject_count_1 = 1 WHERE id = 9973; -- Warmaul Champion
UPDATE quest SET required_npc_or_gameobject_1 = 18069, required_npc_or_gameobject_count_1 = 1 WHERE id = 9977; -- Mogor
