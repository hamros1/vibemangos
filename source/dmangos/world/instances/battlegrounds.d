/**
 * The battleground copies this node runs (`Battlegrounds`): opening one for a queue's invitations, finding a
 * player's, ticking them, checkpointing them, and recovering them after a crash. One copy is a
 * `dmangos.world.instances.battleground.Battleground`.
 */
module dmangos.world.instances.battlegrounds;

import core.time : Duration, MonoTime, seconds;
import dmangos.bytes : ByteReader;
import dmangos.world.instances.bgqueue;
import dmangos.world.core.context : WorldContext;
import dmangos.clientversion : isTbc, isWotlk;
import dmangos.world.data.clientdata : ClientData;
import dmangos.world.core.map : MapDirectory, MapObject;
import dmangos.world.instances.arena : ArenaRules;
import dmangos.world.instances.eyeofthestorm : EyeRules;
import dmangos.world.instances.battleground;

/// 3.3.5a: the levels each battleground and arena takes, and its brackets, are the client's
/// (BattlemasterList.dbc, PvpDifficulty.dbc): to 80, where the world database's rows stop at 70.
package(dmangos.world) void battlegroundLevelsFromClient(ref BattlegroundTemplate[ubyte] templates,
    const ClientData client)
{
    foreach (id, ref t; templates)
    {
        if (const e = client.battlemasterList.lookup(id))
            if (e.maxLevel)
            {
                t.minLevel = cast(ubyte) e.minLevel;
                t.maxLevel = cast(ubyte) e.maxLevel;
            }
        // "All arenas" takes Nagrand's brackets: every arena's are the same.
        const uint nagrand = BattlegroundType.nagrandArena; // (not a constant index: 1.12 has no arenas)
        const map = id == BattlegroundType.allArenas ? (nagrand < battlegroundMaps.length ? battlegroundMaps[nagrand] : 0)
            : id < battlegroundMaps.length ? battlegroundMaps[id] : 0;
        foreach (ref const d; client.pvpDifficulties.rows)
            if (map && d.map == map && d.bracket < bracketCount && d.minLevel <= t.maxLevel)
            {
                t.brackets[d.bracket] = [cast(ubyte) d.minLevel, cast(ubyte)(d.maxLevel < t.maxLevel ? d.maxLevel : t.maxLevel)];
                if (d.bracket >= t.bracketsKnown)
                    t.bracketsKnown = cast(ubyte)(d.bracket + 1);
            }
    }
    // The Random Battleground's queue (`BattlemasterList.dbc` 32): groups of its size, of level 80 (patch 3.3.3);
    // a match takes its battleground's numbers (`BattlegroundQueue.updateRandom`).
    static if (isWotlk)
        if (const e = client.battlemasterList.lookup(randomWireId))
            templates[BattlegroundType.randomBattleground] = BattlegroundTemplate(BattlegroundType.randomBattleground,
                0, e.maxGroupSize, randomLevel, randomLevel);
}

/// The battleground copies this node runs.
final class Battlegrounds
{
    private enum checkpointInterval = 2.seconds;
    private enum checkpointFormat = "3:", pendingResultFormat = "F:";
    private enum checkpointLifetime = 120;

    private
    {
        import dmangos.world.core.spawnbook : SpawnBook;
        SpawnBook spawnBook; /// the spawns, their makers and respawns
        WorldContext context;
        import dmangos.cluster.services : ServiceHost;
        private ServiceHost services; /// the services this node hosts and calls
        import dmangos.world.cluster.hooks : ClusterHooks;
        import dmangos.world.instances.dungeons : Dungeons;
        private ClusterHooks cluster; /// how this node reaches the others
        private Dungeons dungeons; /// the dungeon copies
        imported!"dmangos.world.core.worldenvironment".WorldEnvironment env; // its roles (docs/ARCHITECTURE.md)
        MapDirectory maps; // ditto
        imported!"dmangos.world.character".PlayerDirectory players; // ditto
        Battleground[uint] copies;
        MonoTime[uint] mapRecoveryDue;
        bool[uint] mapsToRestore; // true when the old host transferred the live state
    }

    ///
    this(WorldContext context, ServiceHost services, ClusterHooks cluster, Dungeons dungeons)
    {
        this.context = context;
        this.services = services;
        this.cluster = cluster;
        this.dungeons = dungeons;
        this.env = context;
        this.spawnBook = context;
        this.maps = context;
        this.players = context;
    }

    /// Copy `instance`, if it runs here.
    Battleground find(uint instance)
    {
        return copies.get(instance, null);
    }

    /// The copies running here.
    @property Battleground[] all()
    {
        return copies.values;
    }

    /// Copy `instance` of `type`, made if it is new (when its first player comes).
    Battleground open(uint instance, BattlegroundType type)
    {
        import dmangos.log : info;

        if (auto known = instance in copies)
            return *known;
        info!"battleground: copy %s of %s made"(instance, type);
        auto copy = copies[instance] = new Battleground(context, instance, type, rulesFor(type));
        if (durable)
            queueChanged(copy, BattlegroundStatus.waitJoin);
        if (auto arena = cast(ArenaRules) copy.rules)
            services.call!(BattlegroundQueueHost.arenaMatch)(BattlegroundInstance(instance),
                (BattlegroundQueue.ArenaMatch m) { copy.matchKnown(m); });
        else
            askWhetherRandom(copy);
        return copy;
    }

    /// 3.3.5a: whether the queue made copy `copy` a Random Battleground match (its bonus rewards).
    private void askWhetherRandom(Battleground copy)
    {
        static if (isWotlk)
            services.call!(BattlegroundQueueHost.randomMatch)(BattlegroundInstance(copy.instance),
                (BattlegroundRandomMatch m) { copy.random = m.random; });
    }

    /// A region move preserves the live copy without announcing a new match to the queue.
    package Battleground restore(uint instance, BattlegroundType type, ref ByteReader reader, uint formatVersion = 3)
    {
        import dmangos.world.instances.battlegroundstate : BattlegroundState;

        auto restored = new Battleground(context, instance, type, rulesFor(type));
        auto state = BattlegroundState(env.now(), reader: &reader);
        restored.transferState(state, formatVersion);
        restored.checkpointRetired = formatVersion < 3 && restored.status == BattlegroundStatus.waitLeave;
        if (!isArena(type))
            askWhetherRandom(restored);
        return copies[instance] = restored;
    }

    /// The simulation is leaving with its map. Its queue slots remain valid on the new host.
    package void forgetMap(uint map)
    {
        if (context.battlegroup !is null && context.battlegroup.context !is context)
            return;
        mapsToRestore.remove(map);
        mapRecoveryDue.remove(map);
        foreach (id; copies.keys)
            if (copies[id].mapId == map)
                copies.remove(id);
    }

    /// Each battleground's rules (Warsong Gulch's, Arathi Basin's, ...); the shared ones for the others.
    BattlegroundRules rulesFor(BattlegroundType type)
    {
        import dmangos.world.instances.warsong : WarsongRules;

        switch (type)
        {
        case BattlegroundType.warsongGulch:
            return new WarsongRules;
        case BattlegroundType.arathiBasin:
        {
            import dmangos.world.instances.arathi : ArathiRules;

            return new ArathiRules;
        }
        case BattlegroundType.alteracValley:
        {
            import dmangos.world.instances.alterac : AlteracRules;

            return new AlteracRules;
        }
        static if (isTbc)
        {
        case BattlegroundType.eyeOfTheStorm:
            return new EyeRules;
        }
        static if (isWotlk)
        {
        case BattlegroundType.strandOfTheAncients:
        {
            import dmangos.world.instances.strand : StrandRules;

            return new StrandRules;
        }
        case BattlegroundType.isleOfConquest:
        {
            import dmangos.world.instances.isleofconquest : IsleRules;

            return new IsleRules;
        }
        case BattlegroundType.dalaranSewers:
        {
            import dmangos.world.instances.wratharenas : SewersRules;

            return new SewersRules;
        }
        case BattlegroundType.ringOfValor:
        {
            import dmangos.world.instances.wratharenas : RingRules;

            return new RingRules;
        }
        }
        case BattlegroundType.nagrandArena, BattlegroundType.bladesEdgeArena, BattlegroundType.ruinsOfLordaeron:
            return new ArenaRules;
        default:
            return new BattlegroundRules;
        }
    }

    /// New objects for the spawns of event pair (`event1`, `event2`) on `mapId`, for copy `instance`.
    MapObject[] eventSpawns(uint mapId, ubyte event1, ubyte event2, uint instance)
    {
        indexEvents();
        const ubyte[2] pair = [event1, event2];
        MapObject[] made;
        foreach (index; eventCreatures.get(eventKey(mapId, pair), null))
            if (auto c = spawnBook.creatureFactory.make(&env.worldData.creatureSpawns[index]))
            {
                c.instanceId = instance;
                made ~= c;
            }
        foreach (index; eventObjects.get(eventKey(mapId, pair), null))
        {
            auto go = spawnBook.objectFactory.make(env.worldData.gameObjectSpawns[index]);
            go.instanceId = instance;
            made ~= go;
        }
        return made;
    }

    private
    {
        size_t[][uint] eventCreatures, eventObjects; // by `eventKey`: indexes into the spawns
        bool indexed;

        static uint eventKey(uint mapId, const ubyte[2] pair) pure nothrow @nogc @safe
        {
            return mapId << 16 | pair[0] << 8 | pair[1];
        }
    }

    /// The spawns of each event pair (from `creature_battleground` and `gameobject_battleground`), found once.
    void indexEvents()
    {
        if (indexed)
            return;
        indexed = true;
        foreach (i, ref spawn; env.worldData.creatureSpawns)
            if (const e = spawn.guid in env.worldData.creatureBattleEvents)
                eventCreatures[eventKey(spawn.map, *e)] ~= i;
        foreach (i, ref spawn; env.worldData.gameObjectSpawns)
            if (const e = spawn.guid in env.worldData.gameObjectBattleEvents)
                eventObjects[eventKey(spawn.map, *e)] ~= i;
    }

    /// Each copy's tick.
    void tick(Duration elapsed)
    {
        foreach (map; mapsToRestore.keys)
            mapReady(map);
        reportRecoveredMaps();
        foreach (copy; copies.values)
            if (copy.mapId !in mapsToRestore && (!durable || env.canWrite()))
                copy.tick(elapsed);
        flushCheckpoints(periodic: true);
    }

    package(dmangos.world) @property bool durable() const
    {
        return cluster.battlegroundMapEpoch !is null;
    }

    package(dmangos.world) void recoverMap(uint map, bool transferred)
    {
        mapsToRestore[map] = transferred;
        mapReady(map);
    }

    /// Do not admit a player or report an empty map while its durable copies are still being loaded.
    package(dmangos.world) bool mapReady(uint map)
    {
        import dmangos.log : info, warning;
        import dmangos.mysql : DatabaseException;
        import std.algorithm.searching : startsWith;
        import std.base64 : Base64;

        if (map !in mapsToRestore)
            return true;
        if (!canCheckpoint(map))
            return false;
        const transferred = mapsToRestore[map];
        try
        {
            const since = transferred ? long.min : env.unixTime - checkpointLifetime;
            foreach (ref saved; env.worldDatabase.loadBattlegroundCheckpoints(env.settings.realmId, map, since))
            {
                if (auto copy = find(saved.instance))
                {
                    copy.checkpointRevision = saved.revision;
                    continue;
                }
                const formatVersion = saved.state.startsWith(checkpointFormat) || saved.state.startsWith(pendingResultFormat)
                    ? 3u : saved.state.startsWith("2:") ? 2u : saved.state.startsWith("1:") ? 1u : 0u;
                if (transferred || !formatVersion)
                    continue;
                // Claim the row before exposing the match. A late write using the old revision fails.
                if (!env.worldDatabase.saveBattlegroundCheckpoint(env.settings.realmId, map, saved))
                    return false;
                try
                {
                    dungeons.restoreBattleground(map, saved.instance, Base64.decode(saved.state[checkpointFormat.length .. $]),
                        formatVersion);
                    find(saved.instance).checkpointRevision = saved.revision + 1;
                    info!"battleground: copy %s restored on node %s after loss of its map host"(saved.instance, env.node);
                }
                catch (Exception error)
                {
                    copies.remove(saved.instance);
                    context.closeBattlegroundMap(saved.instance);
                    warning!"battleground: could not restore copy %s: %s"(saved.instance, error.msg);
                }
            }
        }
        catch (DatabaseException error)
        {
            warning!"battleground: could not read saved copies of map %s: %s"(map, error.msg);
            return false;
        }
        mapsToRestore.remove(map);
        mapRecoveryDue[map] = MonoTime.init;
        return true;
    }

    package(dmangos.world) void flushCheckpoints(bool periodic = false)
    {
        if (!durable)
            return;
        const now = env.now();
        foreach (copy; copies)
            if (!copy.checkpointRetired && !copy.endingPending
                && (copy.checkpointDirty || (periodic && now >= copy.nextCheckpoint)))
                saveCheckpoint(copy, retire: false);
    }

    private bool canCheckpoint(uint map)
    {
        return dungeons.hostsDungeon(map) && cluster.battlegroundMapEpoch(map) && env.canWrite();
    }

    package(dmangos.world.instances) bool retireCheckpoint(Battleground copy)
    {
        if (!durable || find(copy.instance) !is copy || copy.checkpointRetired)
            return true;
        if (copy.endingPending || !copy.publishFinalResult())
            return false;
        return saveCheckpoint(copy, retire: true);
    }

    package(dmangos.world.instances) bool saveCheckpoint(Battleground copy, bool retire)
    {
        import dmangos.log : warning;
        import dmangos.mysql : DatabaseException;
        import dmangos.world.data.database : BattlegroundCheckpoint;
        import std.base64 : Base64;

        if (copy.mapId in mapsToRestore || !canCheckpoint(copy.mapId))
            return false;
        try
        {
            const format = copy.finalPublicationPending ? pendingResultFormat : checkpointFormat;
            const state = retire ? null : format ~ Base64.encode(dungeons.snapshotBattleground(copy)).idup;
            const row = BattlegroundCheckpoint(copy.instance, copy.checkpointRevision, env.unixTime, state);
            // Its objectives' rewards with it, each named by this revision (which only one save can take) and its
            // place: written again after a failed save, they are the same rows, and a superseded owner writes none.
            foreach (i, ref reward; copy.eventRewards)
                reward.event = (copy.checkpointRevision << 20) | i;
            if (env.worldDatabase.saveBattlegroundCheckpoint(env.settings.realmId, copy.mapId, row, copy.eventRewards))
            {
                copy.eventRewards = null;
                ++copy.checkpointRevision;
                copy.checkpointDirty = false;
                copy.checkpointRetired = retire;
                copy.nextCheckpoint = env.now() + checkpointInterval;
                return true;
            }
            warning!"battleground: copy %s checkpoint was superseded by another owner"(copy.instance);
        }
        catch (DatabaseException error)
            warning!"battleground: could not checkpoint copy %s: %s"(copy.instance, error.msg);
        return false;
    }

    private void reportRecoveredMaps()
    {
        const now = env.now();
        foreach (map; mapRecoveryDue.keys)
        {
            if (!dungeons.hostsDungeon(map))
            {
                mapRecoveryDue.remove(map);
                continue;
            }
            if (now < mapRecoveryDue[map])
                continue;
            const epoch = cluster.battlegroundMapEpoch(map);
            if (!epoch)
                continue;
            mapRecoveryDue[map] = now + 5.seconds;
            sendRecoveredMap(map, epoch);
        }
    }

    private void sendRecoveredMap(uint map, ulong epoch)
    {
        BattlegroundChanged[] live;
        foreach (copy; copies)
            if (copy.mapId == map)
                live ~= BattlegroundChanged(copy.instance, copy.status, epoch);
        services.call!(BattlegroundQueueHost.mapRecovered)(BattlegroundMapRecovered(map, epoch, live),
            (BattlegroundMapRecoveryReply reply) {
                if (reply.received && cluster.battlegroundMapEpoch(map) == epoch)
                    mapRecoveryDue.remove(map);
            });
    }

    package(dmangos.world.instances) void queueChanged(Battleground copy, BattlegroundStatus status)
    {
        ulong epoch;
        if (durable)
        {
            if (!dungeons.hostsDungeon(copy.mapId))
                return;
            epoch = cluster.battlegroundMapEpoch(copy.mapId);
        }
        services.call!(BattlegroundQueueHost.changed)(BattlegroundChanged(copy.instance, status, epoch));
    }

    /// The copy closed: the queue told, its map gone.
    void closed(Battleground copy)
    {
        import dmangos.log : info;

        if (copies.get(copy.instance, null) !is copy)
            return;
        if (!retireCheckpoint(copy))
            return;
        copies.remove(copy.instance);
        queueChanged(copy, BattlegroundStatus.none);
        context.closeBattlegroundMap(copy.instance);
        info!"battleground: copy %s of %s closed"(copy.instance, copy.type);
    }
}
