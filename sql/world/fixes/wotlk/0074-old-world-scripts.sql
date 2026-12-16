-- The 1.12 scripts of old-world content this version still has, unbound in its world: the Battle of Darrowshire and
-- Pamela's reunion, Loramus, the Stone Watcher, the ghosts' shrouds, the Deeprun rats, Mizzle, Theldren's challenge,
-- Magmadar's lava bombs and Anachronos's tear. Their data events (combat spells, shrouds) stay, as in 1.12.
START TRANSACTION;
UPDATE creature_def SET script_name = 'npc_loramus_thalipedes' WHERE id = 7783;
UPDATE creature_def SET script_name = 'npc_stone_watcher_of_norgannon' WHERE id = 7918;
UPDATE creature_def SET script_name = 'spell_dummy_npc' WHERE id IN (8888, 9299, 13016);
UPDATE creature_def SET script_name = 'npc_darrowshire_pamela' WHERE id = 10926;
UPDATE creature_def SET script_name = 'npc_darrowshire_joseph' WHERE id = 10936;
UPDATE creature_def SET script_name = 'npc_darrowshire_combatant'
    WHERE id IN (10937, 10938, 10939, 10944, 10948, 10949, 10950, 10954);
UPDATE creature_def SET script_name = 'npc_mizzle_crafty' WHERE id = 14353;
UPDATE creature_def SET script_name = 'npc_darrowshire_controller' WHERE id = 15384;
UPDATE creature_def SET script_name = 'npc_theldren_trigger' WHERE id = 16079;
UPDATE gameobject_def SET script_name = 'go_darrowshire_relic_bundle' WHERE id = 177526;
UPDATE gameobject_def SET script_name = 'go_magmadar_lava_bomb' WHERE id = 177704;
UPDATE gameobject_def SET script_name = 'go_crystalline_tear' WHERE id = 180633;
COMMIT;
