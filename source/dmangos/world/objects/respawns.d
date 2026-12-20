/**
 * Game objects used up and coming back (`WorldContext.objectRespawns`): a dungeon's reward chest and an outdoor
 * chest checkpointed as opened or still unopened and restored so after a crash or handoff; a used-up object's
 * respawn time (`gameobject_respawn`); the objects and pool rolls that come due each update.
 */
module dmangos.world.objects.respawns;

import dmangos.bytes : ByteReader, ByteWriter;
import dmangos.world.objects.gameobject : GameObject, GameObjectSpawn, GameObjectTemplate, GameObjectType, GoLootState;
import dmangos.world.objects.pools : GameObjectPools;
import dmangos.grid : cellKeyAt;
import dmangos.world.objects : HighGuid, highGuidOf, makeGuid, temporaryCounterStart, UpdateValues;
import dmangos.world.core.map : Map;
import dmangos.world.data.database : DungeonFightCheckpoint, InstanceChestRecord, InstanceCorpseRecord, PickpocketRecord,
    QuestActorCheckpoint, WorldDatabase;
import dmangos.world.data.worlddata : EventCreature, EventMail, PoolMember, Ship, SpawnGroupCondition, SpellListEntry, WorldData;
import dmangos.world.core.context : WorldContext;
import dmangos.world.character.loot : LootItem;
import dmangos.world.core.map : GameObjectOnMap;

/// See the module documentation.
final class ObjectRespawns
{
    import dmangos.world.core.worldenvironment : WorldEnvironment;
    private WorldEnvironment env; /// what it runs on (docs/ARCHITECTURE.md, "Dependencies")

    import dmangos.world.core.map : MapDirectory;
    private MapDirectory mapDir; /// the maps
    import dmangos.world.core.spawnbook : SpawnBook;
    private SpawnBook spawnBook; /// the spawns, their makers and respawns
    private WorldContext context;
    import dmangos.world.objects.ships : Ships;
    private Ships fleet; /// the ships and zeppelins
    import dmangos.world.cluster.hooks : ClusterHooks;
    import dmangos.world.creatures.dbscripts : DbScripts;
    private ClusterHooks cluster; /// how this node reaches the others
    private DbScripts dbScripts; /// the database scripts under way


    private bool delegate(const ref InstanceChestRecord) stageReward;

    this(WorldContext world, Ships fleet, ClusterHooks cluster, DbScripts dbScripts,
        bool delegate(const ref InstanceChestRecord) stageReward)
    {
        this.env = world;
        this.context = world;
        this.fleet = fleet;
        this.cluster = cluster;
        this.dbScripts = dbScripts;
        this.mapDir = world;
        this.spawnBook = world;
        this.stageReward = stageReward;
    }

    /// Game objects used up: spawn guid -> when they come back (Unix time), as `gameobject_respawn` has it.
    package(dmangos.world) long[uint] gameObjectRespawnAt;
    package(dmangos.world) GameObjectPools gameObjectPools;
    package(dmangos.world) InstanceChestRecord[uint] outdoorChests;

    /// Persistent rewards are one-shot dungeon chest spawns with no gathering refills.
    package bool isInstanceReward(const GameObject go)
    {
        import dmangos.world.objects.gameobject : GameObjectType;

        return go.instanceId in context.dungeons.instances && go.spawn.guid < temporaryCounterStart
            && go.type == GameObjectType.chest && go.consumable && go.spawn.respawnSeconds < 0
            && !go.template_.chest.minRestock && !go.template_.chest.maxRestock;
    }

    package bool canCheckpointChest(const GameObject go)
    {
        if (go.instanceId)
            return isInstanceReward(go);
        if (!env.settings.cluster.enabled || go.spawn.guid >= temporaryCounterStart || go.type != GameObjectType.chest
            || !go.consumable || go.spawn.guid in context.spawnEditor.unsavedGameObjectSpawns)
            return false;
        if (go.spawn.respawnSeconds < 0)
            return context.recovery.durableScriptedSpawn(go.spawn, *go.template_)
                && GameObjectOnMap(mapDir.existingMap(go.spawn.map), go.guid) in dbScripts.scriptedGameObjects;
        return gameObjectPools.manages(go.spawn.guid)
            || env.worldData.pools is null || !env.worldData.pools.inPool(PoolMember.Kind.gameObject, go.spawn.guid);
    }

    package(dmangos.world) void saveOpenedChest(Map map, GameObject go)
    {
        if (!canCheckpointChest(go))
            return;
        if (!go.instanceId)
            context.deadCreatures.saveOutdoorLootPositions(map, go.loot);
        env.worldDatabase.saveInstanceChest(checkpointReward(map, go));
    }

    package void saveRefilledChest(Map map, GameObject go)
    {
        if (!go.instanceId && go.spawn.guid in outdoorChests)
            env.worldDatabase.saveInstanceChest(checkpointReward(map, go));
    }

    package InstanceChestRecord checkpointReward(Map map, GameObject go,
        const LootItem claimed = null, ulong looter = 0)
    {
        import dmangos.bytes : ByteWriter;
        import dmangos.world.instances.scripthost : toHex;

        if (!go.instanceId)
        {
            import std.algorithm.comparison : min;

            const visibleUntil = dbScripts.scriptedGameObjects.get(GameObjectOnMap(map, go.guid), long.max);
            ByteWriter w;
            go.saveState(w, fleet.transportNow(), 0, claimed, looter);
            const previous = outdoorChests.get(go.spawn.guid, InstanceChestRecord.init);
            const openedUntil = go.despawnTimer > 0 ? env.unixTime + (go.despawnTimer + 999L) / 1000 : 0;
            auto record = InstanceChestRecord(0, go.spawn.guid,
                min(visibleUntil, openedUntil && previous.expiresAt ? previous.expiresAt : openedUntil), toHex(w.data));
            outdoorChests[go.spawn.guid] = record;
            return record;
        }
        auto state = go.instanceId in context.dungeons.instances;
        if (state is null)
            return InstanceChestRecord.init;
        const now = env.unixTime;
        const visibleUntil = dbScripts.scriptedGameObjects.get(GameObjectOnMap(map, go.guid), long.max);
        const openedUntil = now + (go.despawnTimer + 999) / 1000;
        const previous = state.chests.get(go.spawn.guid, InstanceChestRecord.init);
        ByteWriter w;
        w.put(ubyte(1));
        go.loot.saveHandoff(w, claimed, looter);
        auto record = InstanceChestRecord(go.instanceId, go.spawn.guid,
            previous.loot.length ? previous.expiresAt : visibleUntil < openedUntil ? visibleUntil : openedUntil,
            toHex(w.data));
        state.chests[go.spawn.guid] = record;
        return record;
    }

    package(dmangos.world) void rememberUnopenedReward(GameObject go, long deadline)
    {
        if (!isInstanceReward(go))
            return;
        auto record = InstanceChestRecord(go.instanceId, go.spawn.guid, deadline, null);
        context.dungeons.instances[go.instanceId].chests[go.spawn.guid] = record;
        if (!stageReward(record))
            env.worldDatabase.saveInstanceChest(record);
    }

    package(dmangos.world) bool restoreReward(GameObject go, const ref InstanceChestRecord reward)
    {
        import dmangos.bytes : ByteReader, PacketException;
        import dmangos.log : warning;
        import dmangos.world.objects.gameobject : GoLootState;
        import dmangos.world.instances.scripthost : fromHex;
        import dmangos.world.character.loot : Loot;
        import std.algorithm.searching : all;

        const remaining = reward.expiresAt - env.unixTime;
        if (remaining <= 0 || !isInstanceReward(go))
            return false;
        if (!reward.loot.length)
        {
            dbScripts.scriptedGameObjects[GameObjectOnMap(context.dungeons.instanceMaps[go.instanceId], go.guid)] = reward.expiresAt;
            return true;
        }
        auto r = ByteReader(fromHex(reward.loot));
        try
        {
            if (r.read!ubyte != 1)
                throw new PacketException("unknown instance reward version");
            auto loot = Loot.loadHandoff(go.guid, r);
            if (!loot.gold && loot.items.all!(item => item.allowed.length == 0))
                return false;
            go.loot = loot;
            go.lootState = GoLootState.activated;
            go.despawnTimer = cast(int)(remaining > int.max / 1000 ? int.max : remaining * 1000);
            context.migrants.bindMigrantLoot(go, context.dungeons.instanceMaps[go.instanceId]);
            return true;
        }
        catch (PacketException e)
        {
            warning!"could not restore reward chest %s of instance %s: %s"(reward.spawn, reward.instance, e.msg);
            return false;
        }
    }

    package(dmangos.world) void restoreOutdoorChest(GameObject go, const ref InstanceChestRecord chest)
    {
        import dmangos.log : warning;
        import dmangos.world.instances.scripthost : fromHex;

        if (!canCheckpointChest(go))
            return;
        try
        {
            auto bytes = ByteReader(fromHex(chest.loot));
            go.loadState(bytes, fleet.transportNow());
            if (chest.expiresAt && chest.expiresAt <= env.unixTime)
            {
                go.loot = null;
                go.lootState = GoLootState.justDeactivated;
                return;
            }
            if (go.loot is null)
                return;
            go.despawnTimer = cast(int)((chest.expiresAt - env.unixTime) * 1000);
            context.migrants.bindMigrantLoot(go, mapDir.existingMap(go.spawn.map));
            if (go.lootState == GoLootState.activated && go.loot.lootedForEveryone())
                go.loot.lootedForAll();
            else
                go.loot.resumeRemoteRolls();
        }
        catch (Exception error)
            warning!"map %s: could not restore outdoor chest %s: %s"(go.spawn.map, chest.spawn, error.msg);
    }

    /// A game object used up: it comes back after its spawn's respawn time.
    package(dmangos.world) void gameObjectUsedUp(GameObject go)
    {
        if (go.spawn.guid >= temporaryCounterStart)
            return;
        if (go.instanceId)
        {
            if (auto state = go.instanceId in context.dungeons.instances)
            {
                state.usedUp[go.spawn.guid] = true;
                if (auto copy = context.battlegrounds.find(go.instanceId))
                    return copy.objectiveChanged();
                env.worldDatabase.saveInstanceRespawn(gameObject: true, go.spawn.guid, go.instanceId,
                    state.resetAt ? state.resetAt : env.unixTime + 86_400);
            }
            return;
        }
        if (go.spawn.respawnSeconds < 0)
            return;
        const at = outdoorObjectRespawnDeadline(go);
        const hadChest = outdoorChests.remove(go.spawn.guid);
        if (gameObjectPools.manages(go.spawn.guid))
            return gameObjectPools.exhausted(go.spawn.guid, at, hadChest);
        gameObjectRespawnAt[go.spawn.guid] = at;
        if (hadChest)
            env.worldDatabase.finishOutdoorChest(go.spawn.guid, at);
        else
            env.worldDatabase.saveGameObjectRespawn(go.spawn.guid, at);
    }

    package(dmangos.world) long outdoorObjectRespawnDeadline(const GameObject go)
    {
        const saved = go.spawn.guid in outdoorChests;
        const finished = saved !is null && saved.expiresAt && saved.expiresAt < env.unixTime ? saved.expiresAt : env.unixTime;
        return finished + (go.spawn.respawnSeconds > 0 ? go.spawn.respawnSeconds : 0);
    }

    /// Whether a game object spawn is used up and waiting to come back.
    bool gameObjectAwaitingRespawn(uint spawnGuid)
    {
        if (gameObjectPools.manages(spawnGuid))
            return gameObjectPools.waiting(spawnGuid);
        if (auto at = spawnGuid in gameObjectRespawnAt)
            return *at > env.unixTime;
        return false;
    }

    /// The game objects whose time has come, made anew where their cell is loaded.
    package(dmangos.world) void gameObjectsDue()
    {
        const time = env.unixTime;
        gameObjectPoolsDue(time);
        uint[] due;
        foreach (guid, at; gameObjectRespawnAt)
            if (at <= time)
                due ~= guid;
        if (due.length)
            spawnBook.indexSpawns();
        foreach (guid; due)
        {
            const index = guid in spawnBook.gameObjectSpawnIndex;
            const spawn = index is null ? null : &env.worldData.gameObjectSpawns[*index];
            gameObjectRespawnAt.remove(guid);
            if (cluster.sharesCells && (spawn is null || !cluster.ownsCell(spawn.map, cellKeyAt(spawn.x, spawn.y))))
                continue;
            env.worldDatabase.saveGameObjectRespawn(guid, 0);
            if (spawn is null)
                continue;
            if (!spawnBook.rerolledBack(PoolMember.Kind.gameObject, guid, (uint member) {
                    if (const i = member in spawnBook.gameObjectSpawnIndex)
                    {
                        gameObjectRespawnAt[member] = time + env.worldData.gameObjectSpawns[*i].respawnSeconds;
                        env.worldDatabase.saveGameObjectRespawn(member, gameObjectRespawnAt[member]);
                    }
                }))
                continue;
            auto there = mapDir.existingMap(spawn.map);
            if (there !is null && there.cellLoaded(cellKeyAt(spawn.x, spawn.y)))
                there.addObject(spawnBook.objectFactory.make(*spawn));
        }
    }

    package uint[uint] rollsInDoubt; // pool -> the placement a refused roll kept (`gameObjectPoolsDue`)

    package void gameObjectPoolsDue(long time)
    {
        import std.algorithm.searching : canFind;
        import dmangos.world.data.database : GameObjectPoolPlacement, GameObjectPoolState;

        if (!gameObjectPools.refresh())
            return;
        // A roll that kept its placement whose answer was lost reads as refused, though it committed: the saved
        // selection, read again, says so, and the object comes back now rather than when its cell next loads.
        foreach (pool, kept; rollsInDoubt)
            if (const state = pool in gameObjectPools.states())
                if (state.placements.canFind!(slot => slot.spawn == kept && !slot.due))
                    if (const spawn = spawnBook.gameObjectSpawnOf(kept))
                    {
                        const home = cellKeyAt(spawn.x, spawn.y);
                        auto where = mapDir.existingMap(spawn.map);
                        if (where !is null && where.cellLoaded(home) && cluster.ownsCell(spawn.map, home)
                            && where.gameObjectAt(makeGuid(HighGuid.gameObject, spawn.entry, spawn.guid)) is null)
                            if (auto object = spawnBook.spawner.gameObject(*spawn))
                                where.addObject(object);
                    }
        rollsInDoubt = null;
        foreach (pool, state; gameObjectPools.states())
            foreach (i, slot; state.placements)
            {
                if (!slot.due || slot.due > time)
                    continue;
                const spawn = spawnBook.gameObjectSpawnOf(slot.spawn);
                if (spawn is null)
                    continue;
                const home = cellKeyAt(spawn.x, spawn.y);
                if (!cluster.ownsCell(spawn.map, home))
                    continue;
                const next = spawnBook.gameObjectSpawnOf(gameObjectPools.roll(pool, slot.spawn, state, env.random));
                if (next is null)
                    continue;
                const due = next.guid == slot.spawn ? 0 : time + next.respawnSeconds;
                auto placements = state.placements.dup;
                placements[i] = GameObjectPoolPlacement(next.guid, due);
                const selection = GameObjectPoolState(state.revision, placements);
                if (!gameObjectPools.change(pool, selection))
                {
                    if (!due)
                        rollsInDoubt[pool] = next.guid;
                    continue;
                }
                if (!due)
                    if (auto where = mapDir.existingMap(spawn.map))
                        if (where.cellLoaded(home))
                            if (auto object = spawnBook.spawner.gameObject(*spawn))
                                where.addObject(object);
                break;
            }
    }
}
