-- 2.4.3's proc rules against its own tooltips, and those of the set bonuses the scripts of `setbonuses` and `itemprocs` do
-- (playtbcworld). Safe to run twice.

-- Ruthlessness: "your melee finishing moves": Envenom (0x800000000) is one.
UPDATE spell_proc SET spell_family_mask_0 = 0x8003E0000, spell_family_mask_1 = 0x8003E0000,
    spell_family_mask_2 = 0x8003E0000 WHERE spell_id = 14156;
-- The Voidheart Raiment's fire bonus: "Your fire damage spells", all of them.
UPDATE spell_proc SET spell_family_name = 0, spell_family_mask_0 = 0, spell_family_mask_1 = 0, spell_family_mask_2 = 0
    WHERE spell_id = 39437;
-- The Corruptor Raiment: Shadow Bolt, and Incinerate (0x4000000000).
UPDATE spell_proc SET spell_family_mask_0 = 0x4000000001, spell_family_mask_1 = 0x4000000001,
    spell_family_mask_2 = 0x4000000001 WHERE spell_id = 37384;
-- The Dreamwalker Raiment: "Your Rejuvenation ticks" (0x40000), not heals taken (0x8000).
UPDATE spell_proc SET proc_flags = 0x40000 WHERE spell_id = 28716;
-- The Mark of Conquest: "chance on ranged hit to restore mana" beside its melee heal.
UPDATE spell_proc SET proc_flags = 0x154 WHERE spell_id = 33510;
-- "Whenever you use Stormstrike", "Each time you cast a Judgement": auras whose data names no event. Judgement itself
-- (0x800000) deals no damage in 2.4.3 (0x10000: no damage asked for).
DELETE FROM spell_proc WHERE spell_id IN (38432, 37188);
INSERT INTO spell_proc (spell_id, spell_family_name, spell_family_mask_0, spell_family_mask_1, spell_family_mask_2,
    proc_flags, proc_ex)
VALUES (38432, 11, 0x1000000000, 0x1000000000, 0x1000000000, 0x10, 0),
    (37188, 10, 0x800000, 0x800000, 0x800000, 0x15510, 0x10000);
-- Flame Cap: "Chance to strike a ranged or melee target": without a rate it never did (six a minute, upstream only).
DELETE FROM spell_proc WHERE spell_id = 28714;
INSERT INTO spell_proc (spell_id, ppm_rate) VALUES (28714, 6);
