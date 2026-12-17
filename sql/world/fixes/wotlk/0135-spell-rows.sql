-- 3.3.5a: what sets auras off, spells that come with others, and a few single rows. The rows of spell_proc were
-- 2.4.3's for talents that 3.0 changed; each is set right by the talent's tooltip and the family flags of 3.3.5a's
-- Spell.dbc. Safe to run twice.

-- Aftermath dazes with Conflagrate only.
UPDATE spell_proc SET spell_family_mask_0 = 0x80000000000000, spell_family_mask_1 = 0x80000000000000, spell_family_mask_2 = 0x80000000000000 WHERE spell_id = 18119;
-- Shadow Embrace comes from Shadow Bolt and Haunt.
UPDATE spell_proc SET spell_family_mask_0 = 0x4000000000001, spell_family_mask_1 = 0x4000000000001, spell_family_mask_2 = 0x4000000000001 WHERE spell_id = 32385;
-- Pyroclasm: critical strikes of Searing Pain and Conflagrate. (The server's class rules must let 3.3.5a's aura through too.)
UPDATE spell_proc SET spell_family_mask_0 = 0x80000000000100, spell_family_mask_1 = 0x80000000000100, spell_family_mask_2 = 0x80000000000100, proc_flags = 0, proc_ex = 2 WHERE spell_id = 18096;
-- Improved Shadow Bolt: any Shadow Bolt that hits, not only a critical one.
UPDATE spell_proc SET proc_ex = 0 WHERE spell_id = 17793;
-- Enrage (Fury): any damaging attack, not only a critical one.
UPDATE spell_proc SET proc_ex = 0 WHERE spell_id = 12317;
-- Shield Specialization: a block, a dodge or a parry.
UPDATE spell_proc SET proc_ex = 0x70 WHERE spell_id = 12298;
-- Sword Specialization: not more than once in 6 seconds.
UPDATE spell_proc SET cooldown_ms = 6000 WHERE spell_id = 12281;
-- Nature's Guardian: once in 30 seconds.
UPDATE spell_proc SET cooldown_ms = 30000 WHERE spell_id = 30881;
-- Gag Order: Shield Bash and Heroic Throw.
UPDATE spell_proc SET spell_family_mask_0 = 0x100000800, spell_family_mask_1 = 0x100000800, spell_family_mask_2 = 0x100000800 WHERE spell_id = 12311;
-- Soul Leech: Shadow Bolt, Shadowburn, Chaos Bolt, Soul Fire, Incinerate, Searing Pain and Conflagrate.
UPDATE spell_proc SET spell_family_mask_0 = 0x8200c000000181, spell_family_mask_1 = 0x8200c000000181, spell_family_mask_2 = 0x8200c000000181 WHERE spell_id = 30293;
-- Inspiration: Penance and Prayer of Mending too.
UPDATE spell_proc SET spell_family_mask_0 = 0x1002410001e00, spell_family_mask_1 = 0x1002410001e00, spell_family_mask_2 = 0x1002410001e00 WHERE spell_id = 14892;
-- Ruthlessness: Envenom and Deadly Throw too.
UPDATE spell_proc SET spell_family_mask_0 = 0x9003e0000, spell_family_mask_1 = 0x9003e0000, spell_family_mask_2 = 0x9003e0000 WHERE spell_id = 14156;
-- Combustion: Frostfire Bolt and Living Bomb too.
UPDATE spell_proc SET spell_family_mask_0 = 0x3104008c00017, spell_family_mask_1 = 0x3104008c00017, spell_family_mask_2 = 0x3104008c00017 WHERE spell_id = 11129;
-- Remorseless Attacks: the aura's own mask has Mutilate's strikes, the row had not.
DELETE FROM spell_proc WHERE spell_id = 14143;
-- Flame Cap strikes now and then ("chance to strike"), not at every hit; the rate is AzerothCore's (upstream only).
INSERT INTO spell_proc (spell_id, ppm_rate) VALUES (28714, 6) ON DUPLICATE KEY UPDATE ppm_rate = 6;
-- "Your harmful spells have a chance": Pendulum of Telluric Currents, Sundial of the Exiled and Flare of the Heavens also
-- answer a damage over time landing.
UPDATE spell_proc SET proc_ex = 0x10000 WHERE spell_id IN (60063, 60482, 64714);

-- Dispersion gives 6% mana a second (60069, its tooltip) and frees of snares and roots (63230), for as long as it lasts.
DELETE FROM spell_link WHERE spell_id = 47585;
INSERT INTO spell_link (spell_id, happens, linked_spell_id, removes, comment) VALUES
    (47585, 3, 60069, 0, 'Dispersion - mana each second'),
    (47585, 3, 63230, 0, 'Dispersion - no snares and roots');

-- Festival Dumplings restore beside ordinary food and drink (upstream only).
DELETE FROM spell_group_spell WHERE spell_group_id IN (1, 2) AND spell_id = 26263;

-- Five to a purchase, as on 2.4.3: Grunt's Waterskin and Dried Fruit Rations cost five times too much.
UPDATE item_def SET buy_count = 5 WHERE id IN (24006, 24009);

-- The Kor'kron Invoker puts up the Horde's standard, not the Alliance's, and both standards carry their auras (3.3.5a
-- Spell.dbc 69808 to 69811).
UPDATE creature_ai_event SET action_1_param_1 = 69811 WHERE id = 2000004350 AND creature_def_id = 37033;
INSERT INTO creature_def_addon (creature_def_id, auras) VALUES (37041, '69808'), (37044, '69809')
ON DUPLICATE KEY UPDATE auras = VALUES(auras);

-- Arugal's Folly: the Dusty Spellbooks call a Moonrage Darkrunner. One also stood there all the time, and the called one came a
-- floor below; it now comes where the other stood.
DELETE FROM creature_spawn WHERE id = 19077 AND def_id = 1770;
UPDATE db_script SET x = 883.011, y = 1237.49, z = 52.7901 WHERE kind = 'event' AND id = 259 AND command = 10 AND data_long_1 = 1770;
