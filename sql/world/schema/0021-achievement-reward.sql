-- 3.3.5a's achievement rewards (TrinityCore's `achievement_reward`): the title an achievement gives (CharTitles.dbc,
-- the Alliance's and the Horde's), and the item mailed by `sender` (a creature) with its subject and text, or a
-- MailTemplate.dbc letter. The client's data names the reward (Achievement.dbc's `reward` text) but not what it is.
CREATE TABLE `achievement_reward` (
  `achievement_id` int(10) unsigned NOT NULL,
  `title_alliance` int(10) unsigned NOT NULL DEFAULT 0,
  `title_horde` int(10) unsigned NOT NULL DEFAULT 0,
  `item_id` int(10) unsigned NOT NULL DEFAULT 0,
  `sender` int(10) unsigned NOT NULL DEFAULT 0,
  `subject` varchar(255) NOT NULL DEFAULT '',
  `body` text,
  `mail_template_id` int(10) unsigned NOT NULL DEFAULT 0,
  PRIMARY KEY (`achievement_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

INSERT INTO `dmangos_schema_version` (`version`) VALUES (21);
