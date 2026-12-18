-- Keristrasza at Raelorasz's camp (spawn 9201452, TrinityCore's 27588) is the farewell scene's, in a spawn group only
-- an event brings (346, flag 4 MANUAL_SPAWN: Mustering the Reds handed in). Standing there from the start, her scene
-- took her flags at once and she gave nothing. The one who gives and takes her quests comes from the Augmented Arcane
-- Prison (35671, spell 46760); CMaNGOS has no standing one either. The farewell scene itself is not played.
DELETE FROM creature_spawn WHERE id = 9201452;
