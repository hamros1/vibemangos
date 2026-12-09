-- A spell group may hold another (TrinityCore 3.3.5's `spell_group`): a negative `spell_id` is the group of that
-- number, its spells members too. Two spells in one such inner group follow its rule, not the outer one's.
ALTER TABLE `spell_group_spell` MODIFY `spell_id` int(11) NOT NULL;

INSERT INTO `dmangos_schema_version` (`version`) VALUES (22);
