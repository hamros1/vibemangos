UPDATE creature_def SET script_name = 'npc_brewfest_attack' WHERE id = 23703;
UPDATE creature_def SET script_name = 'npc_brewfest_guzzler' WHERE id = 23709;
-- Attack Keg uses a source-area script target, restricted to the festival barrels.
INSERT IGNORE INTO spell_script_target (spell_id, type, target_id) VALUES
    (42393, 1, 23700), (42393, 1, 23702), (42393, 1, 23706),
    (42393, 1, 24372), (42393, 1, 24373);
