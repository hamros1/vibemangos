/**
 * Where each spawn is in the world data: a creature's or a game object's spawn guid to its place in
 * `WorldData.creatureSpawns` / `gameObjectSpawns`, indexed as spawns are added (by GMs, migration and region
 * recovery). The world context makes it (docs/ARCHITECTURE.md, "Dependencies").
 */
module dmangos.world.objects.spawnindex;

import dmangos.world.creatures.creature : CreatureSpawn;
import dmangos.world.objects.gameobject : GameObjectSpawn;
import dmangos.world.core.worldenvironment : WorldEnvironment;

/// See the module documentation.
final class SpawnIndex
{
    /// Spawn guid -> its place in the world data: creatures', game objects'.
    size_t[uint] creatures, gameObjects;
    private size_t indexedCreatures, indexedGameObjects;
    private WorldEnvironment env;

    /// Indexes `env`'s world data.
    this(WorldEnvironment env)
    {
        this.env = env;
    }

    /// Indexes the spawns added since the last time.
    void index()
    {
        auto data = env.worldData;
        foreach (i; indexedCreatures .. data.creatureSpawns.length)
            creatures[data.creatureSpawns[i].guid] = i;
        foreach (i; indexedGameObjects .. data.gameObjectSpawns.length)
            gameObjects[data.gameObjectSpawns[i].guid] = i;
        indexedCreatures = data.creatureSpawns.length;
        indexedGameObjects = data.gameObjectSpawns.length;
    }

    /// The spawn of creature spawn guid `guid`; null if unknown. (Indexes them all the first time.)
    const(CreatureSpawn)* creatureSpawnOf(uint guid)
    {
        auto data = env.worldData;
        if (creatures is null)
            foreach (i, ref spawn; data.creatureSpawns)
                creatures[spawn.guid] = i;
        if (auto at = guid in creatures)
            return &data.creatureSpawns[*at];
        return null;
    }

    /// The spawn of game object spawn guid `guid`; null if unknown.
    const(GameObjectSpawn)* gameObjectSpawnOf(uint guid)
    {
        index();
        if (const at = guid in gameObjects)
            return &env.worldData.gameObjectSpawns[*at];
        return null;
    }
}
