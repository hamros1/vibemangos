-- What clicking a creature casts (TrinityCore's `npc_spellclick_spells`; 3.3.5a's client sends `CMSG_SPELLCLICK` for a
-- creature with the spell-click flag): its spell, who casts it at whom (`cast_flags` 1: the player casts, else the
-- creature; 2: at the player, else at the creature) and who may click (`user_type` 0 anyone, 1 a friend, 2 a raid
-- member, 3 a party member of its owner). Most are 3.3.5a's vehicles, which are not made yet.
CREATE TABLE `spell_click` (
  `creature_def_id` mediumint(8) unsigned NOT NULL,
  `spell_id` int(10) unsigned NOT NULL,
  `cast_flags` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `user_type` smallint(5) unsigned NOT NULL DEFAULT 0,
  PRIMARY KEY (`creature_def_id`, `spell_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

INSERT INTO `dmangos_schema_version` (`version`) VALUES (16);
