-- The broadcast text a script text speaks (CMaNGOS's `script_texts.broadcast_text_id`): how the line is spoken and its
-- voice are the script text's (the client's broadcast texts have neither for these), so a script that says the
-- broadcast text yells, emotes and is heard as the script text would be.
ALTER TABLE `script_text`
  ADD COLUMN `broadcast_text_id` mediumint(8) unsigned NOT NULL DEFAULT 0;

INSERT INTO `dmangos_schema_version` (`version`) VALUES (29);
