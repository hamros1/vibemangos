-- Moorba's and her like's portals in the Sunwell Plateau open by its bosses dead (conditions 11152 to 11154). Type 31
-- (an encounter completed) looks for the boss's death, and Entropius, summoned, leaves none: the instance's script
-- answers (type 18), as Hyjal's does.
UPDATE world_condition SET type = 18 WHERE id IN (11152, 11153, 11154);
