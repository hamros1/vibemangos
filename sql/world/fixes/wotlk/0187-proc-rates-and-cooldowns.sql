-- Weapon enchants of 3.3.5a about three times a minute (CMaNGOS 3.4, TrinityCore 3), not by the default chance: Icebreaker,
-- Lifeward, Giantslaying's snare, and Deathfrost's own spell (46579; the row was on its spell-hit half alone).
-- Cooldowns that CMaNGOS and TrinityCore both have: the shaman's Elemental Strength (10 s), Energized (30 s) and Lava
-- Lash relic (9 s, by Lava Lash), the druid's set 64752 (15 s, by Rake, Rip and Lacerate).
-- The death knight's set 70656 by what its own data says (its runes looked at in the code).
DELETE FROM `spell_proc_item_enchant` WHERE `enchantment_id` IN (44525, 44578, 44622, 46579);
INSERT INTO `spell_proc_item_enchant` (`enchantment_id`, `ppm_rate`) VALUES (44525, 3), (44578, 3), (44622, 3), (46579, 3);
UPDATE `spell_proc` SET `cooldown_ms` = 10000 WHERE `spell_id` = 43748;
UPDATE `spell_proc` SET `cooldown_ms` = 30000 WHERE `spell_id` = 43750;
UPDATE `spell_proc` SET `proc_flags` = 0 WHERE `spell_id` = 70656;
DELETE FROM `spell_proc` WHERE `spell_id` IN (64752, 67392);
INSERT INTO `spell_proc` (`spell_id`, `spell_family_name`, `spell_family_mask_0`, `spell_family_mask_1`, `spell_family_mask_2`, `cooldown_ms`) VALUES
    (64752, 7, 1099520020480, 1099520020480, 1099520020480, 15000),
    (67392, 0, 0, 0, 0, 9000);
