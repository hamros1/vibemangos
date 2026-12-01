/**
 * Which spawns of a cell come up as it loads, and making them: a creature lent to another node, dead (its saved
 * corpse, or waiting to respawn), away for its game event or spawn group, or not rolled in its pool does not; a
 * game object reserved for an event, waiting to respawn, or not rolled does not either.
 */
module dmangos.world.core.spawner;

import dmangos.world.cluster.creatureloans : CreatureLoans;
import dmangos.world.cluster.regionrecovery : RegionRecoverer;
import dmangos.world.core.map : MapDirectory, MapObject;
import dmangos.world.core.worldenvironment : WorldEnvironment;
import dmangos.world.creatures.deaths : DeadCreatures;
import dmangos.world.creatures.factory : CreatureFactory;
import dmangos.world.creatures.linking : Linking;
import dmangos.world.creatures.pools : CreaturePools;
import dmangos.world.data.worlddata : PoolMember, WorldData;
import dmangos.world.events.gameevents : EventCalendar;
import dmangos.world.instances.dungeons : Dungeons;
import dmangos.world.objects.factory : GameObjectFactory;
import dmangos.world.objects.gameobject : GameObject, GameObjectSpawn;
import dmangos.world.objects.respawns : ObjectRespawns;

/// See the module documentation.
final class Spawner
{
    private WorldData data;
    private WorldEnvironment env;
    private MapDirectory maps;
    private CreatureFactory creatures;
    private GameObjectFactory objects;
    private CreatureLoans loans;
    private DeadCreatures deadCreatures;
    private RegionRecoverer recovery;
    private ObjectRespawns objectRespawns;
    private CreaturePools creaturePools;
    private EventCalendar calendar;
    private Dungeons dungeons;
    private Linking links;

    ///
    this(WorldData data, WorldEnvironment env, MapDirectory maps, CreatureFactory creatures, GameObjectFactory objects,
        CreatureLoans loans, DeadCreatures deadCreatures, RegionRecoverer recovery, ObjectRespawns objectRespawns,
        CreaturePools creaturePools, EventCalendar calendar, Dungeons dungeons, Linking links)
    {
        this.data = data;
        this.env = env;
        this.maps = maps;
        this.creatures = creatures;
        this.objects = objects;
        this.loans = loans;
        this.deadCreatures = deadCreatures;
        this.recovery = recovery;
        this.objectRespawns = objectRespawns;
        this.creaturePools = creaturePools;
        this.calendar = calendar;
        this.dungeons = dungeons;
        this.links = links;
    }

    /**
     * The creatures and game objects of one cell, as it loads: each spawn's object, with a
     * level and model chosen, its addon, equipment and model data looked up.
     */
    MapObject[] cell(uint mapId, ulong cell)
    {
        import dmangos.world.objects.gameobject : GameObject;

        MapObject[] spawned;
        if (auto cells = mapId in data.creatureCells)
            foreach (index; (*cells).get(cell, null))
            {
                const spawn = &data.creatureSpawns[index];
                if (loans.creatureOnLoan(spawn.guid))
                    continue;
                if (const corpse = spawn.guid in deadCreatures.outdoorCorpses)
                    if (corpse.expiresAt > env.unixTime)
                    {
                        auto where = maps.existingMap(mapId);
                        if (where is null || where.creatureAt(loans.loanGuid(spawn)) !is null)
                            continue;
                        try
                        {
                            const migrant = recovery.outdoorCorpseMigrant(*spawn, *corpse);
                            if (auto restored = deadCreatures.restoreSavedCorpse(where, migrant))
                            {
                                spawned ~= restored;
                                continue;
                            }
                        }
                        catch (Exception error)
                        {
                            import dmangos.log : warning;
                            warning!"map %s: could not read outdoor corpse %s: %s"(mapId, spawn.guid, error.msg);
                        }
                    }
                if (deadCreatures.awaitingRespawn(spawn.guid))
                    continue; // dead: it comes back when its time is up
                if (!calendar.creatureInEvents(spawn.guid) || !dungeons.groupSpawnAllowed(maps.existingMap(mapId), 0, spawn.guid))
                    continue; // its game event or spawn group says it is away
                if (!upInPool(PoolMember.Kind.creature, spawn.guid))
                    continue; // another of its pool is up
                if (auto creature = creatures.make(spawn))
                {
                    spawned ~= creature;
                    links.queueLinked(mapId, 0, creature);
                }
            }
        if (auto cells = mapId in data.gameObjectCells)
            foreach (index; (*cells).get(cell, null))
                if (auto object = gameObject(data.gameObjectSpawns[index]))
                    spawned ~= object;
        return spawned;
    }

    GameObject gameObject(const ref GameObjectSpawn spawn)
    {
        // Negative respawn times reserve the spawn for an event, a script or world PvP.
        if ((spawn.respawnSeconds < 0 && !calendar.eventActivatesObject(spawn.guid)) || objectRespawns.gameObjectAwaitingRespawn(spawn.guid)
            || !calendar.gameObjectInEvents(spawn.guid) || !upInPool(PoolMember.Kind.gameObject, spawn.guid)
            || !dungeons.groupSpawnAllowed(maps.existingMap(spawn.map), 1, spawn.guid))
            return null;
        auto object = objects.make(spawn);
        if (const saved = spawn.guid in objectRespawns.outdoorChests)
            objectRespawns.restoreOutdoorChest(object, *saved);
        return object;
    }

    /// Whether a spawn is up in its pool (`pool_*`): in none, or rolled.
    bool upInPool(PoolMember.Kind kind, uint guid)
    {
        if (kind == PoolMember.Kind.creature && creaturePools.manages(guid))
            return creaturePools.selected(guid);
        if (kind == PoolMember.Kind.gameObject && objectRespawns.gameObjectPools.manages(guid))
            return objectRespawns.gameObjectPools.selected(guid);
        return data.pools is null || data.pools.spawns(kind, guid);
    }
}
