-- 3.3.5a's own proc rules where a row of 2.4.3's stood in their way (wotlkworld). Each says what the spell's 3.3.5a
-- tooltip says; the masks are the SpellClassMask words of the spells the tooltip names (Spell.dbc), the times it does
-- not name are TrinityCore 3.3.5's ("upstream only"). Safe to run twice.

-- Improved Shadow Bolt: "your Shadow Bolt has a $h% chance", any hit (2.4.3: a critical one).
UPDATE spell_proc SET proc_ex = 0 WHERE spell_id = 17793;
-- Shadow Embrace: "Your Shadow Bolt and Haunt spells" (2.4.3: the curses and Corruption).
UPDATE spell_proc SET spell_family_mask_0 = 0x4000000000001, spell_family_mask_1 = 0x4000000000001,
    spell_family_mask_2 = 0x4000000000001 WHERE spell_id = 32385;
-- Enrage: "a $h% chance ... after being the victim of a damaging attack" (2.4.3: a critical strike).
UPDATE spell_proc SET proc_ex = 0 WHERE spell_id = 12317;
-- Aftermath: "your Conflagrate has a $h% chance to daze the target" (2.4.3: every Destruction spell).
UPDATE spell_proc SET spell_family_mask_0 = 0x80000000000000, spell_family_mask_1 = 0x80000000000000,
    spell_family_mask_2 = 0x80000000000000 WHERE spell_id = 18119;
-- Pyroclasm: "When you critically strike with Searing Pain or Conflagrate" (2.4.3: a stun by Rain of Fire, Hellfire
-- and Soul Fire).
UPDATE spell_proc SET spell_family_mask_0 = 0x80000000000100, spell_family_mask_1 = 0x80000000000100,
    spell_family_mask_2 = 0x80000000000100, proc_flags = 0, proc_ex = 2 WHERE spell_id = 18096;
-- Shield Specialization: "when a block, dodge, or parry occurs" (2.4.3: a block).
UPDATE spell_proc SET proc_ex = 0x70 WHERE spell_id = 12298;
-- Sword Specialization: "This effect cannot occur more than once every 6 seconds."
UPDATE spell_proc SET cooldown_ms = 6000 WHERE spell_id = 12281;
-- Gag Order: "your Shield Bash and Heroic Throw abilities".
UPDATE spell_proc SET spell_family_mask_0 = 0x100000800, spell_family_mask_1 = 0x100000800,
    spell_family_mask_2 = 0x100000800 WHERE spell_id = 12311;
-- Soul Leech: "Shadow Bolt, Shadowburn, Chaos Bolt, Soul Fire, Incinerate, Searing Pain and Conflagrate".
UPDATE spell_proc SET spell_family_mask_0 = 0x8200C000000181, spell_family_mask_1 = 0x8200C000000181,
    spell_family_mask_2 = 0x8200C000000181 WHERE spell_id = 30293;
-- Inspiration: Penance (0x1000000000000) and Prayer of Mending (0x2000000000) beside the heals 2.4.3 had.
UPDATE spell_proc SET spell_family_mask_0 = 0x1002410001E00, spell_family_mask_1 = 0x1002410001E00,
    spell_family_mask_2 = 0x1002410001E00 WHERE spell_id = 14892;
-- Ruthlessness: Envenom and Deadly Throw are finishing moves.
UPDATE spell_proc SET spell_family_mask_0 = 0x9003E0000, spell_family_mask_1 = 0x9003E0000,
    spell_family_mask_2 = 0x9003E0000 WHERE spell_id = 14156;
-- Combustion: "each of your Fire damage spell hits", its own first effect's mask (Living Bomb, Dragon's Breath,
-- Frostfire Bolt).
UPDATE spell_proc SET spell_family_mask_0 = 0x3104808C00017, spell_family_mask_1 = 0x3104808C00017,
    spell_family_mask_2 = 0x3104808C00017 WHERE spell_id = 11129;
-- Impact: "Gives your damaging spells a $h% chance" (2.4.3: the fire spells).
UPDATE spell_proc SET school_mask = 0, spell_family_name = 0 WHERE spell_id = 11103;
-- Setup: "This cannot happen more than once per second."
UPDATE spell_proc SET cooldown_ms = 1000 WHERE spell_id = 13983;
-- Nether Protection: "After being hit with a spell", of any school (2.4.3: fire or shadow).
UPDATE spell_proc SET school_mask = 126 WHERE spell_id = 30299;
-- Blade Twisting: "your damaging melee attacks" (2.4.3: four abilities).
UPDATE spell_proc SET spell_family_name = 0, spell_family_mask_0 = 0, spell_family_mask_1 = 0, spell_family_mask_2 = 0
    WHERE spell_id = 31124;
-- Chaos Fire: "your next Fire spell", whichever it is.
UPDATE spell_proc SET school_mask = 4, spell_family_name = 0, spell_family_mask_0 = 0, spell_family_mask_1 = 0,
    spell_family_mask_2 = 0 WHERE spell_id = 24389;
-- Moonkin Form: mana by a critical spell (53506), where 2.4.3's gave it by its melee swings.
UPDATE spell_proc SET proc_ex = 2, ppm_rate = 0 WHERE spell_id = 24905;
-- Val'anyr's Blessing of Ancient Kings: heals over time are "your magical heals" and "healing spells" too.
UPDATE spell_proc SET proc_flags = 0x44400 WHERE spell_id IN (64411, 64415);
-- Lightning Shield, Earth Shield and the Earth Shield of old: one charge every 3.5 seconds (upstream only).
UPDATE spell_proc SET cooldown_ms = 3500 WHERE spell_id IN (324, 974, 23552, 32734);
-- Nature's Guardian: once in 30 seconds (upstream only; 2.4.3's tooltip: 5).
UPDATE spell_proc SET cooldown_ms = 30000 WHERE spell_id = 30881;
-- Seal Fate: "abilities that add combo points" are Sinister Strike, Backstab, Gouge, Ambush, Hemorrhage, Ghostly
-- Strike, Shiv, Mutilate's two strikes (one point for both: half a second) and Riposte.
UPDATE spell_proc SET spell_family_mask_0 = 0x1066600020E, spell_family_mask_1 = 0x1066600020E,
    spell_family_mask_2 = 0x1066600020E, cooldown_ms = 500 WHERE spell_id = 14186;
-- The Judgement set bonuses and relics: every 3.3.5a Judgement's strike has 0x800000.
UPDATE spell_proc SET spell_family_name = 10, spell_family_mask_0 = 0x800000, spell_family_mask_1 = 0x800000,
    spell_family_mask_2 = 0x800000 WHERE spell_id IN (34258, 37195);
UPDATE spell_proc SET proc_flags = 0x110, proc_ex = 0 WHERE spell_id = 26135;
-- The Seal of Command strikes with "All melee attacks" (2.4.3: seven a minute).
UPDATE spell_proc SET ppm_rate = 0, cooldown_ms = 0 WHERE spell_id = 20375;
-- The Voidheart Raiment's fire bonus: "Your fire damage spells", all of them.
UPDATE spell_proc SET spell_family_name = 0, spell_family_mask_0 = 0, spell_family_mask_1 = 0, spell_family_mask_2 = 0
    WHERE spell_id = 39437;
-- The Corruptor Raiment: "Each time one of your Shadow Bolts hits" and "Incinerate" (0x4000000000).
UPDATE spell_proc SET spell_family_mask_0 = 0x4000000001, spell_family_mask_1 = 0x4000000001,
    spell_family_mask_2 = 0x4000000001 WHERE spell_id = 37384;
-- Remorseless: its own mask is the six strikes its tooltip names, its one charge the next of them.
DELETE FROM spell_proc WHERE spell_id IN (14143, 14149);
-- Flame Cap: "Chance to strike a ranged or melee target": without a rate it never did (six a minute, upstream only).
DELETE FROM spell_proc WHERE spell_id = 28714;
INSERT INTO spell_proc (spell_id, ppm_rate) VALUES (28714, 6);
-- Set bonuses and class trinkets the scripts of `setbonuses`, `setbonuses_wrath` and `itemprocs` do: on which spells.
-- The Dreamwalker Raiment: "Your Rejuvenation ticks" (0x40000), not heals taken (0x8000).
UPDATE spell_proc SET proc_flags = 0x40000 WHERE spell_id = 28716;
-- "Your helpful spells", "Your harmful spells", "Your spells and attacks in each form", "hit with a ranged attack",
-- "struck by a movement-impairing effect": any spell; a school mask keeps the stray class masks of the auras out.
DELETE FROM spell_proc WHERE spell_id IN (37288, 37295, 37336, 38432, 37188, 70765);
INSERT INTO spell_proc (spell_id, school_mask) VALUES (37288, 127), (37295, 127), (37336, 127), (70765, 127);
UPDATE spell_proc SET school_mask = 127 WHERE spell_id IN (61257, 67151);
-- "Whenever you use Stormstrike", "Each time you cast a Judgement": auras whose data names no event.
INSERT INTO spell_proc (spell_id, spell_family_name, spell_family_mask_0, spell_family_mask_1, spell_family_mask_2, proc_flags)
VALUES (38432, 11, 0x1000000000, 0x1000000000, 0x1000000000, 0x10),
    (37188, 10, 0x800000, 0x800000, 0x800000, 0x110);
