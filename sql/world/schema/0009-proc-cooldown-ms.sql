-- A proc's cooldown in milliseconds, as TBC-DB holds it (Lightning Shield's 3000; some below a second): seconds, as
-- Classic-DB holds it, could not say 500 ms, and a 2.4.3 database read TBC-DB's milliseconds as seconds. A database
-- made from Classic-DB keeps its values right here (times 1000); one made from TBC-DB before this was already wrong:
-- import it again.
ALTER TABLE `spell_proc` CHANGE `cooldown_seconds` `cooldown_ms` int(10) unsigned NOT NULL DEFAULT 0;
UPDATE `spell_proc` SET `cooldown_ms` = `cooldown_ms` * 1000;

INSERT INTO `dmangos_schema_version` (`version`) VALUES (9);
