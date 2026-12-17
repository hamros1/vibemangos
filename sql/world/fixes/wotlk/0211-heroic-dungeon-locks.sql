-- Northrend's heroic dungeons lock to their copy at every boss killed (creature_def.extra_flags 1, as Outland's do),
-- not at the last one or never: the Oculus, Ahn'kahet and Utgarde Pinnacle could be done again all day. The flag is
-- read from the creature as the difficulty has it, so the heroic entry needs it. Bosses a script summons are locked by
-- their dungeon's script. Safe to run twice.
UPDATE creature_def AS heroic JOIN creature_def AS boss ON heroic.id = boss.heroic_entry OR heroic.id = boss.id
SET heroic.extra_flags = heroic.extra_flags | 1
WHERE boss.id IN (
    23953, 24200, 24201, 23954,               -- Utgarde Keep
    26668, 26687, 26693, 26861,               -- Utgarde Pinnacle
    26731, 26763, 26794, 26723, 26796, 26798, -- The Nexus
    27654, 27447, 27655, 27656,               -- The Oculus
    28684, 28921, 29120,                      -- Azjol-Nerub
    29309, 29308, 29310, 30258, 29311,        -- Ahn'kahet
    26630, 26631, 27483, 26632,               -- Drak'Tharon Keep
    29266, 29312, 29313, 29314, 29315, 29316, 31134, -- The Violet Hold
    29304, 29305, 29306, 29307, 29932,        -- Gundrak
    27977, 27975, 27978,                      -- Halls of Stone
    28586, 28587, 28546, 28923,               -- Halls of Lightning
    26529, 26530, 26532, 26533,               -- The Culling of Stratholme
    36497, 36502,                             -- The Forge of Souls
    36494, 36476, 36658,                      -- Pit of Saron
    38112, 38113);                            -- Halls of Reflection
