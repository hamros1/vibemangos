-- Sunwell Plateau: the gauntlet's commander and its imp portal stand still by default. Their one-point rounds summon a
-- Deathbringer each fifty seconds and an imp each ten (CMaNGOS-tbc spawns them only by its instance script, once
-- Felmyst died); the instance script calls those summons itself while the gauntlet is under way.
UPDATE creature_spawn SET movement_type = 0 WHERE id IN (5800316, 5800342);
