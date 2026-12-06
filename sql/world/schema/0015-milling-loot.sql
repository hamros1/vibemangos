-- 3.3.5a's milling (Inscription: an herb milled into pigments) and a spell's own loot (a created random item:
-- TrinityCore's `spell_loot_template`), beside prospecting.
ALTER TABLE `loot`
  MODIFY `source` enum('creature','gameobject','item','fishing','skinning','pickpocketing','disenchant','prospecting',
    'mail','reference','milling','spell') NOT NULL;

INSERT INTO `dmangos_schema_version` (`version`) VALUES (15);
