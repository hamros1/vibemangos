/**
 * Spawns made and deleted by game masters (`.npc spawn`, `.gobject spawn`, their deletes and moves): put on the
 * map, registered in the world data, saved to the world database, and erased again (`WorldContext.spawnEditor`).
 */
module dmangos.world.gm.spawnediting;

import dmangos.world.creatures.creature : Creature, CreatureSpawn;
import dmangos.world.objects.gameobject : GameObject, GameObjectSpawn, GameObjectType;
import dmangos.world.objects.movement : Position;
import dmangos.grid : cellKeyAt;
import dmangos.world.core.map : Map;
import dmangos.world.core.context : WorldContext;
import dmangos.world.core.idsource : IdSource;

/// See the module documentation.
final class SpawnEditor
{
    private IdSource ids; /// the world context's role (docs/ARCHITECTURE.md, "Dependencies")
    import dmangos.world.core.worldenvironment : WorldEnvironment;
    private WorldEnvironment env; /// what it runs on (docs/ARCHITECTURE.md, "Dependencies")

    import dmangos.world.core.spawnbook : SpawnBook;
    private SpawnBook spawnBook; /// the spawns, their makers and respawns
    private WorldContext context;
    import dmangos.world.objects.ships : Ships;
    private Ships fleet; /// the ships and zeppelins
    import dmangos.world.cluster.hooks : ClusterHooks;
    import dmangos.world.objects.respawns : ObjectRespawns;
    import dmangos.world.creatures.deaths : DeadCreatures;
    private ClusterHooks cluster; /// how this node reaches the others
    private ObjectRespawns objectRespawns; /// the game objects' respawns
    private DeadCreatures deadCreatures; /// the dead creatures


    this(WorldContext world, Ships fleet, ClusterHooks cluster, ObjectRespawns objectRespawns,
        DeadCreatures deadCreatures)
    {
        this.ids = world;
        this.env = world;
        this.context = world;
        this.fleet = fleet;
        this.cluster = cluster;
        this.objectRespawns = objectRespawns;
        this.deadCreatures = deadCreatures;
        this.spawnBook = world;
    }

    package(dmangos.world) bool[uint] unsavedGameObjectSpawns;

    /**
     * A new `creature` row of `entry` at `at` on `map` (saved, in the world data and its cell, so that
     * it comes back when the cell loads again), and its creature there now; null if it cannot be made.
     */
    Creature spawnCreatureAt(Map map, uint entry, Position at)
    {
        import dmangos.log : warning;
        import dmangos.mysql : DatabaseException;

        if (!env.canWrite() || entry !in env.worldData.creatureTemplates)
            return null;
        CreatureSpawn spawn = {entry: entry, map: map.id, x: at.x, y: at.y, z: at.z,
            orientation: at.orientation, respawnSeconds: 120, respawnSecondsMax: 120};
        try
            spawn.guid = env.worldDatabase.createCreatureSpawn(spawn);
        catch (DatabaseException error)
        {
            warning!"could not save the new creature spawn %s: %s"(entry, error.msg);
            return null;
        }
        if (!spawn.guid)
            return null;
        // Load the other spawns first so addObject installs and returns this creature.
        map.loadCell(cellKeyAt(spawn.x, spawn.y));
        const index = registerCreatureSpawn(spawn);
        auto creature = spawnBook.creatureFactory.make(&env.worldData.creatureSpawns[index]);
        if (creature is null)
            return null;
        creature.instanceId = map.instanceId;
        map.addObject(creature);
        return creature;
    }

    package(dmangos.world) size_t registerCreatureSpawn(const ref CreatureSpawn spawn)
    {
        const index = env.worldData.creatureSpawns.length;
        env.worldData.creatureSpawns ~= spawn;
        env.worldData.creatureCells.require(spawn.map, null).require(cellKeyAt(spawn.x, spawn.y), null) ~= index;
        spawnBook.spawnIndex[spawn.guid] = index;
        return index;
    }

    /// Adjust a creature's saved spawn and its cell index together (a game master's edit, here or on another node).
    package(dmangos.world) void replaceCreatureSpawn(size_t at, const ref CreatureSpawn changed)
    {
        import std.algorithm.mutation : remove;

        const old = env.worldData.creatureSpawns[at];
        const oldCell = cellKeyAt(old.x, old.y), newCell = cellKeyAt(changed.x, changed.y);
        if (old.map != changed.map || oldCell != newCell)
        {
            if (auto cells = old.map in env.worldData.creatureCells)
                if (auto list = oldCell in *cells)
                    foreach (i, index; *list)
                        if (index == at)
                        {
                            *list = (*list).remove(i);
                            break;
                        }
            env.worldData.creatureCells.require(changed.map, null).require(newCell, null) ~= at;
        }
        env.worldData.creatureSpawns[at] = changed;
    }

    /**
     * The creature's spawn changed (moved, its respawn time, its wandering, its movement): its row saved (the other
     * nodes read it again), the world data rewritten, and the creature made anew from it here. Null if it could not
     * save, or the cell is another node's.
     */
    Creature respawnCreatureAs(Map map, Creature creature, CreatureSpawn changed)
    {
        import dmangos.log : warning;
        import dmangos.mysql : DatabaseException;

        if (!env.canWrite())
            return null;
        const home = cellKeyAt(changed.x, changed.y);
        if (!map.instanceId && !cluster.ownsCell(changed.map, home))
            return null;
        spawnBook.indexSpawns();
        const at = creature.spawn.guid in spawnBook.spawnIndex;
        if (at is null)
            return null;
        try
        {
            if (!env.worldDatabase.updateCreatureSpawn(changed))
                return null;
        }
        catch (DatabaseException error)
        {
            warning!"could not save changes to creature spawn %s: %s"(changed.guid, error.msg);
            return null;
        }
        if (home != cellKeyAt(creature.spawn.x, creature.spawn.y))
            map.loadCell(home);
        replaceCreatureSpawn(*at, changed);
        map.removeObject(creature.guid);
        auto made = spawnBook.creatureFactory.make(&env.worldData.creatureSpawns[*at]);
        if (made is null)
            return null;
        made.instanceId = map.instanceId;
        map.addObject(made);
        return made;
    }

    /// The creature's spawn deleted: gone from the map, the world data's cell and the database.
    bool deleteCreatureSpawn(Map map, Creature creature)
    {
        import std.algorithm.mutation : remove;
        import dmangos.grid : cellKeyAt;

        const s = creature.spawn;
        if (!env.canWrite())
            return false;
        spawnBook.indexSpawns();
        if (s.guid in spawnBook.spawnIndex && !eraseSavedSpawn(s.guid, gameObject: false))
            return false;
        if (auto cells = s.map in env.worldData.creatureCells)
            if (auto list = cellKeyAt(s.x, s.y) in *cells)
                foreach (i, index; *list)
                    if (env.worldData.creatureSpawns[index].guid == s.guid)
                    {
                        *list = (*list).remove(i);
                        break;
                    }
        deadCreatures.respawnAt.remove(s.guid);
        spawnBook.spawnIndex.remove(s.guid);
        map.removeObject(creature.guid);
        return true;
    }

    /// A new `gameobject` row of `entry` at `at` (facing as it), and its object there now; null if unknown.
    GameObject spawnGameObjectAt(Map map, uint entry, Position at, bool save)
    {
        import std.math : cos, sin;
        import dmangos.log : warning;
        import dmangos.mysql : DatabaseException;

        if (!env.canWrite() || entry !in env.worldData.gameObjectTemplates)
            return null;
        GameObjectSpawn spawn = {entry: entry, map: map.id, x: at.x, y: at.y, z: at.z,
            orientation: at.orientation, rotation: [0, 0, sin(at.orientation / 2), cos(at.orientation / 2)]};
        if (save)
        {
            try
                spawn.guid = env.worldDatabase.createGameObjectSpawn(spawn);
            catch (DatabaseException error)
            {
                warning!"could not save the new game object spawn %s: %s"(entry, error.msg);
                return null;
            }
            if (!spawn.guid)
                return null;
        }
        else
        {
            spawn.guid = ids.nextTemporaryCounter();
            unsavedGameObjectSpawns[spawn.guid] = true;
        }
        map.loadCell(cellKeyAt(spawn.x, spawn.y));
        const index = registerGameObjectSpawn(spawn);
        auto go = spawnBook.objectFactory.make(env.worldData.gameObjectSpawns[index]);
        go.instanceId = map.instanceId;
        if (go.type == GameObjectType.transport)
            fleet.refreshElevatorHomes(map);
        map.addObject(go);
        return go;
    }

    package(dmangos.world) size_t registerGameObjectSpawn(const ref GameObjectSpawn spawn)
    {
        const index = env.worldData.gameObjectSpawns.length;
        env.worldData.gameObjectSpawns ~= spawn;
        env.worldData.gameObjectCells.require(spawn.map, null).require(cellKeyAt(spawn.x, spawn.y), null) ~= index;
        spawnBook.gameObjectSpawnIndex[spawn.guid] = index;
        return index;
    }

    /**
     * The game object's spawn changed (moved, turned): its row and the world data rewritten, and the
     * object made anew from it, so that the clients see it there. Returns null if it could not save.
     */
    GameObject respawnGameObjectAs(Map map, GameObject go, GameObjectSpawn changed)
    {
        import dmangos.log : warning;
        import dmangos.mysql : DatabaseException;

        if (!env.canWrite())
            return null;
        const home = cellKeyAt(changed.x, changed.y);
        if (!map.instanceId && !cluster.ownsCell(changed.map, home))
            return null;
        spawnBook.indexSpawns();
        const at = go.spawn.guid in spawnBook.gameObjectSpawnIndex;
        if (at is null)
            return null;
        if (changed.guid !in unsavedGameObjectSpawns)
            try
            {
                if (!env.worldDatabase.updateGameObjectPlacement(changed))
                    return null;
            }
            catch (DatabaseException error)
            {
                warning!"could not save changes to game object %s: %s"(changed.guid, error.msg);
                return null;
            }
        if (home != cellKeyAt(go.spawn.x, go.spawn.y))
            map.loadCell(home);
        replaceGameObjectSpawn(*at, changed);
        map.removeObject(go.guid);
        auto made = spawnBook.objectFactory.make(env.worldData.gameObjectSpawns[*at]);
        made.instanceId = map.instanceId;
        if (made.type == GameObjectType.transport)
            fleet.refreshElevatorHomes(map);
        map.addObject(made);
        return made;
    }

    /// Adjust a saved spawn and its cell index together, on a GM edit or at region arrival.
    package(dmangos.world) void replaceGameObjectSpawn(size_t at, const ref GameObjectSpawn changed)
    {
        import std.algorithm.mutation : remove;

        const old = env.worldData.gameObjectSpawns[at];
        const oldCell = cellKeyAt(old.x, old.y), newCell = cellKeyAt(changed.x, changed.y);
        if (old.map != changed.map || oldCell != newCell)
        {
            if (auto cells = old.map in env.worldData.gameObjectCells)
                if (auto list = oldCell in *cells)
                    foreach (i, index; *list)
                        if (index == at)
                        {
                            *list = (*list).remove(i);
                            break;
                        }
            env.worldData.gameObjectCells.require(changed.map, null).require(newCell, null) ~= at;
        }
        env.worldData.gameObjectSpawns[at] = changed;
    }

    /// The game object's spawn deleted: gone from the map, the world data's cell and the database.
    bool deleteGameObjectSpawn(Map map, GameObject go)
    {
        import std.algorithm.mutation : remove;
        import dmangos.grid : cellKeyAt;

        const s = go.spawn;
        if (!env.canWrite())
            return false;
        spawnBook.indexSpawns();
        if (s.guid in spawnBook.gameObjectSpawnIndex && s.guid !in unsavedGameObjectSpawns && !eraseSavedSpawn(s.guid, gameObject: true))
            return false;
        if (auto cells = s.map in env.worldData.gameObjectCells)
            if (auto list = cellKeyAt(s.x, s.y) in *cells)
                foreach (i, index; *list)
                    if (env.worldData.gameObjectSpawns[index].guid == s.guid)
                    {
                        *list = (*list).remove(i);
                        break;
                    }
        objectRespawns.gameObjectRespawnAt.remove(s.guid);
        spawnBook.gameObjectSpawnIndex.remove(s.guid);
        unsavedGameObjectSpawns.remove(s.guid);
        map.removeObject(go.guid);
        if (go.type == GameObjectType.transport)
            fleet.refreshElevatorHomes(map);
        return true;
    }

    package bool eraseSavedSpawn(uint guid, bool gameObject)
    {
        import dmangos.log : warning;
        import dmangos.mysql : DatabaseException;

        try
            return env.worldDatabase.eraseSavedSpawn(guid, gameObject);
        catch (DatabaseException error)
        {
            warning!"could not delete world spawn %s: %s"(guid, error.msg);
            return false;
        }
    }
}
