-- The character tables the world server writes that CMaNGOS ships as MyISAM, converted to InnoDB: a write to a
-- MyISAM table is not rolled back when a cluster node's lease lapses before the commit, so a fenced node could
-- still change it (docs/ARCHITECTURE.md, "Leases"). A clustered world server does not start while one of these is
-- still MyISAM. Run it on each realm's character database; it may be run again.
ALTER TABLE character_spell_cooldown ENGINE=InnoDB;
ALTER TABLE character_forgotten_skills ENGINE=InnoDB;
ALTER TABLE game_event_status ENGINE=InnoDB;
