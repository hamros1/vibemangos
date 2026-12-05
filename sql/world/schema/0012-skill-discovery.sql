-- 2.4.3's discoveries and specialists' extra yields (TBC-DB's `skill_discovery_template`, `skill_extra_item_template`):
-- a recipe learned by chance from crafting a discovery spell (or, with no `required_spell`, any discovery craft of
-- the recipe's skill line); up to `max_count` more of a craft's item, by chance, for one with the specialization.
-- A recipe may be found from several crafts (Classic-DB's rows, which are later expansions' and unused in 1.12).
CREATE TABLE `skill_discovery` (
  `spell_id` int(10) unsigned NOT NULL,
  `required_spell` int(10) unsigned NOT NULL DEFAULT 0,
  `chance` float NOT NULL DEFAULT 0,
  PRIMARY KEY (`spell_id`, `required_spell`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE `skill_extra_item` (
  `spell_id` int(10) unsigned NOT NULL,
  `required_specialization` int(10) unsigned NOT NULL DEFAULT 0,
  `chance` float NOT NULL DEFAULT 0,
  `max_count` int(10) unsigned NOT NULL DEFAULT 0,
  PRIMARY KEY (`spell_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

INSERT INTO `dmangos_schema_version` (`version`) VALUES (12);
