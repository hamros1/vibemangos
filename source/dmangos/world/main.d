/**
 * Entry point of the world server.
 *
 * ---
 * worldserver [--config FILE]
 * ---
 */
module dmangos.world.main;

import core.time : Duration, minutes, MonoTime, msecs, seconds;
import std.algorithm.comparison : min;
import std.conv : to;
import std.getopt : defaultGetoptPrinter, getopt, GetOptException, GetoptResult;
import std.stdio : stderr;

import dmangos.clientversion : isTbc, isWotlk;
import dmangos.cluster.link : LoadReport;
import dmangos.cluster.node : ClusterNode, CoordinatorSetup;
import dmangos.cluster.ownership : IdCounters;
import dmangos.cluster.services : ServiceHost;
import dmangos.world.cluster.bridge : ClusterBridge;
import dmangos.world.objects.movement : Position;
import dmangos.world.cluster.fencing : FencedDatabase;
import dmangos.world.core.writebehind : replayLog, WriteBehind, Writer;
import dmangos.log;
import dmangos.metrics : ServerMetrics;
import dmangos.mysql : ConnectionInfo, MySqlConnection;
import dmangos.auth.mysqldb : MySqlLoginDatabase;
import dmangos.net.server : installShutdownHandlers, NetSession, requestShutdown, ServerOptions, TcpServer;
import dmangos.world.data.clientdata : ClientData;
import dmangos.world.core.config : loadWorldConfig, WorldConfig, writeStreamOf;
import dmangos.world.core.context : clusterBridgeServices, WorldContext;
import dmangos.world.cluster.battlegroup : Battlegroup;
import dmangos.world.cluster.battlegrouplease : battlegroupMaps, BattlegroupHostLease;
import dmangos.world.data.database : MySqlWorldDatabase;
import dmangos.world.data.database.schema : migrateLoginDatabase, migrateRealmDatabases, requireWorldSchema;
import dmangos.world.core.realm : RealmRegistration;
import dmangos.world.core.sessions : Sessions;
import dmangos.world.core.worldloop : WorldLoop;
import dmangos.world.session : WorldSession;
import dmangos.world.data.classicdata : applyClassicData;
import dmangos.world.data.worlddata : WorldData;
import dmangos.mysql : DatabaseException;
import dmangos.world.data.clientdata : isContinentMap;

private enum clientLabel = isWotlk ? "3.3.5a" : isTbc ? "2.4.3" : "1.12.x";
private enum usage = "dmangos world server for " ~ clientLabel ~ " clients

Usage:
  worldserver [--config FILE]
";

/*
 * The collector marks on one thread (docs/DESIGN.md, step 7): with one thread per core (the default),
 * marking the same heap took 57 ms on 32 cores against 20 on one; the threads mostly wait on each other.
 * A forked copy of the process marks while the server goes on (`fork:1`): the longest pause with 500 players fell
 * from 89-104 ms to 36 (docs/BENCHMARKS.md, "The fork collector"), for about a tenth more memory.
 * `--DRT-gcopt=fork:0` on the command line still overrides it.
 */
extern (C) __gshared string[] rt_options = ["gcopt=parallel:0 fork:1"];

int main(string[] args)
{
    enableConsoleLogColors();
    string configPath = "worldserver.json";
    string[] additionalRealms;
    GetoptResult options;
    try
        options = getopt(args, "config|c", "Configuration file (default: worldserver.json)", &configPath,
            "battlegroup-realm", "Config of an additional realm sharing battlegrounds (repeatable)", &additionalRealms);
    catch (GetOptException e)
    {
        stderr.writeln(e.msg);
        return 2;
    }
    if (options.helpWanted || args.length > 1)
    {
        defaultGetoptPrinter(usage, options.options);
        return options.helpWanted ? 0 : 2;
    }

    try
    {
        auto config = loadWorldConfig(configPath);
        setLogLevel(config.logLevel);
        if (additionalRealms.length)
            return runBattlegroup([configPath] ~ additionalRealms);
        if (config.battlegroupHostSlot)
            throw new Exception("Start this battlegroup host with --battlegroup-realm for its other realms.");
        return run(config, configPath);
    }
    catch (Exception e)
    {
        error!"%s"(e.msg);
        return 1;
    }
}

/// The exit code for a restart (2, as CMaNGOS restart scripts expect), for a script that starts it again.
private enum restartExitCode = 2;

/**
 * The write log a realm uses: its `write_log`, or for a cluster node left with the default, one of the node's own
 * (nodes started in one directory keep logs of their own); as an absolute path, so that two spellings of one file
 * compare equal. Empty when there is none.
 */
private string effectiveWriteLog(const ref WorldConfig config)
{
    import std.conv : to;
    import std.path : absolutePath, buildNormalizedPath;

    string path = config.writeLog;
    if (config.cluster.enabled && path == WorldConfig.init.writeLog)
        path = "writes-" ~ to!string(config.cluster.nodeId) ~ ".log";
    return path.length ? buildNormalizedPath(absolutePath(path)) : null;
}

/**
 * A cluster's fencing rolls a lapsed write back: not in a character table that takes no transaction, which CMaNGOS
 * ships some of as MyISAM (audit 2026-12-01, C3). A clustered node does not start while one is.
 */
private void requireTransactionalTables(const ref WorldConfig config, MySqlWorldDatabase db)
{
    import std.format : format;

    if (config.cluster.enabled)
        if (const plain = db.nonTransactionalTables())
            throw new Exception(format!("the character database's %-(%s, %) take no transactions, so a write fenced "
                ~ "after its lease lapsed could still change them: run sql/character-innodb.sql on it")(plain));
}

/// The client data of `config`'s data directory: a Forever realm's must be one (docs/forever/client-patch.md), or its
/// talents' rules would not run.
private ClientData clientDataFor(const ref WorldConfig config)
{
    import std.exception : enforce;

    auto client = ClientData.load(config.dataDir);
    enforce(!config.forever || client.foreverIds.length, "forever needs a Forever data directory (forever-ids.csv)");
    return client;
}

/// Independent realm simulations cooperate on one thread so a battleground map has exactly one writer.
private int runBattlegroup(string[] paths)
{
    import core.thread : Fiber, Thread;
    import std.exception : enforce;

    auto pool = new Battlegroup;
    WorldConfig[] configs;
    foreach (path; paths)
    {
        auto config = loadWorldConfig(path);
        enforce(config.battlegroupHostSlot,
            "Every co-hosted config must name its battlegroup and use one of its designated host nodes.");
        foreach (other; configs)
        {
            enforce(config.battlegroup == other.battlegroup && config.realmId != other.realmId,
                "Battlegroup configs must name the same group and different realm IDs.");
            enforce(config.battlegroupHostSlot == other.battlegroupHostSlot
                && !!config.battlegroupStandbyNode == !!other.battlegroupStandbyNode,
                "All co-hosted configs must be primary or all standby, and agree on automatic failover.");
            enforce(config.characterDatabase != other.characterDatabase && config.loginDatabase == other.loginDatabase,
                "Realms must share their login database and have separate character databases.");
            // The paths the realms will use (a cluster node's default included), compared as files: two realms
            // replaying one log would write each other's writes (audit 2026-12-01, C1).
            enforce(effectiveWriteLog(config).length && effectiveWriteLog(config) != effectiveWriteLog(other),
                "Give each realm its own write_log.");
        }
        configs ~= config;
    }
    auto first = configs[0];
    MySqlConnection electionDb;
    scope (exit)
        if (electionDb !is null)
            electionDb.close();
    BattlegroupHostLease sharedLease;
    if (first.battlegroupStandbyNode)
    {
        import std.algorithm.sorting : sort;
        import std.array : join;
        import std.format : format;
        import std.random : unpredictableSeed;

        auto topology = configs.dup;
        topology.sort!((a, b) => a.realmId < b.realmId);
        enforce(topology[0].realmId == first.realmId,
            "Run the lowest realm ID first on both battlegroup hosts. It stores the shared queue.");
        string[] entries;
        foreach (config; topology)
            entries ~= format!"%s/%s/%s"(config.realmId, config.battlegroupNode, config.battlegroupStandbyNode);
        const identity = entries.join(",");
        enforce(identity.length <= 1024, "Too many realms in this battlegroup.");
        const token = (cast(ulong) unpredictableSeed << 32) | unpredictableSeed | 1UL;
        electionDb = connect(first.loginDatabase, first.mysqlLibrary, "battlegroup lease");
        migrateLoginDatabase(electionDb); // the lease's table
        sharedLease = new BattlegroupHostLease(electionDb, first.battlegroup, identity, token,
            first.battlegroupHostSlot, configs.length, () => realmClusterClock(quorum: true));
    }
    int outcome;
    Fiber realmLoop(WorldConfig config, string path)
    {
        return new Fiber({
            try
            {
                const code = run(config, path, pool, { Fiber.yield(); }, sharedLease);
                if (code) outcome = code;
            }
            catch (Exception e)
            {
                error!"realm %s: %s"(config.realmId, e.msg);
                outcome = 1;
            }
            requestShutdown();
        }, 8 * 1024 * 1024);
    }
    Fiber[] realms;
    foreach (i, config; configs) realms ~= realmLoop(config, paths[i]);
    bool active;
    do
    {
        active = false;
        foreach (realm; realms)
            if (realm.state != Fiber.State.TERM)
            {
                realm.call();
                active = true;
            }
        if (active) Thread.sleep(1.msecs);
    } while (active);
    return outcome;
}

private MonoTime realmClusterClock(bool quorum)
{
    version (linux)
        if (quorum)
        {
            import core.time : ClockType, MonoTimeImpl;

            alias BootTime = MonoTimeImpl!(ClockType.bootTime);
            return MonoTime.init + (BootTime.currTime - BootTime.init);
        }
    return MonoTime.currTime;
}

private int run(WorldConfig config, string configPath, Battlegroup pool = null, void delegate() cooperate = null,
    BattlegroupHostLease sharedLease = null)
{
    auto realm = new RealmRun(config, configPath, pool, sharedLease);
    scope (exit)
        realm.close();
    realm.openDatabases();
    realm.loadData();
    realm.startWriter();
    auto context = realm.makeContext();
    realm.register(context);
    if (realm.config.cluster.enabled)
        realm.joinCluster(context);
    return realm.serve(cooperate);
}

/**
 * One realm's run, phase by phase (`run`): its connections, static data, writer, world, cluster node and server,
 * and what its tick keeps between ticks. `close` undoes what the phases set up, last first.
 */
private final class RealmRun
{
    WorldConfig config;
    string configPath;
    Battlegroup pool;
    BattlegroupHostLease sharedLease;

    MySqlConnection login, characters, world;
    MySqlConnection writerLogin, writerCharacters, writerWorld;
    ClientData client;
    WorldData data;
    uint writeStream;
    Writer writer;
    bool writerStarted;
    WriteBehind behind;
    WorldLoop simulation;
    Sessions sessions;
    ServiceHost services;
    TcpServer.SessionFactory acceptClient;
    void delegate() flushBattlegrounds;
    RealmRegistration realm;
    bool speaksForRealm;
    ClusterNode cluster;
    ClusterBridge bridge;
    TcpServer server;

    string realmAddress;     // where the realm list sends clients now (a cluster's coordinator chooses)
    MonoTime lastSteering, lastPopulation, lastUptime, lastMetrics, lastLoadReport;
    Duration uptimeInterval, metricsInterval, lastBusy;
    ServerMetrics metrics;
    double tickAverageUs = 0; // a moving average, for the cluster's load reports
    bool leaseHeld;
    Duration silentWhileLeased; // how long the database had taken none of the writes at the last tick the lease held
    MonoTime nextBattlegroupPoll;
    ubyte battlegroupSlot;
    bool tracksBattlegroup;

    this(WorldConfig config, string configPath, Battlegroup pool, BattlegroupHostLease sharedLease)
    {
        this.config = config;
        this.configPath = configPath;
        this.pool = pool;
        this.sharedLease = sharedLease;
    }

    /// The realm's own connections, its login and character databases migrated before anything reads them.
    void openDatabases()
    {
        login = connect(config.loginDatabase, config.mysqlLibrary, "login");
        characters = connect(config.characterDatabase, config.mysqlLibrary, "character");
        migrateRealmDatabases(login, characters); // before anything reads them (docs/SETUP.md, upgrading)
        world = connect(config.worldDatabase, config.mysqlLibrary, "world");
    }

    /// The client data and the world database's static data, frozen out of the collector's heap.
    void loadData()
    {
        client = clientDataFor(config);
        // The nodes of a cluster must choose the same pooled and grouped spawns: they share a seed made from the
        // cluster's name and the realm (docs/CLUSTER.md). Standalone, the choice is new at every start.
        ulong spawnSeed;
        if (config.cluster.enabled)
        {
            import std.digest.crc : crc32Of;

            const crc = crc32Of(config.cluster.name ~ "/" ~ to!string(config.realmId));
            spawnSeed = (ulong(crc[0]) | crc[1] << 8 | crc[2] << 16 | ulong(crc[3]) << 24) | 1;
        }
        requireWorldSchema(world); // an older world database stops here, naming its missing migrations
        data = applyClassicData(WorldData.load(world, client, spawnSeed), config.classicChanges); // (before frozen)
        {
            // Out of the collector's heap (docs/DESIGN.md, step 7): it no longer marks them at every collection.
            import dmangos.frozen : arenaPlaced, freezeAll;

            freezeAll(data);
            info!"static data: %s MiB moved out of the collector's heap"(arenaPlaced >> 20);
        }
    }

    /**
     * Writes go behind the game loop (docs/DESIGN.md, step 6): to a thread with connections of its own,
     * logged first. What the log still holds from the last run is written before anything else.
     */
    void startWriter()
    {
        config.writeLog = effectiveWriteLog(config);
        writerLogin = connect(config.loginDatabase, config.mysqlLibrary, "login (writer)");
        writerCharacters = connect(config.characterDatabase, config.mysqlLibrary, "character (writer)");
        writerWorld = connect(config.worldDatabase, config.mysqlLibrary, "world (writer)");
        auto writerDatabase = new MySqlWorldDatabase(writerLogin, writerCharacters, writerWorld);
        requireTransactionalTables(config, writerDatabase);
        // The stream of writes this server's ledger row counts (`WriteLedger`): one per realm and node.
        writeStream = writeStreamOf(config);
        if (config.writeLog.length)
            replayLog(config.writeLog, writerDatabase, writeStream);
        writer = new Writer(writerDatabase, config.writeLog, false, writeStream);
        // A cluster node's writer probes an idle database, so that the coordinator learns whose database takes no
        // writes while it has nothing to write too (docs/CLUSTER.md, "A worker whose database stalls").
        if (config.cluster.enabled)
            writer.probeAfterMs = 500;
        writer.start();
        writerStarted = true;
    }

    /// The world itself, on the realm's connections and writer.
    WorldContext makeContext()
    {
        behind = new WriteBehind(new MySqlWorldDatabase(login, characters, world), writer, null);
        auto context = new WorldContext(config, behind, data, client, new MySqlLoginDatabase(login), pool);
        if (pool !is null)
        {
            auto rows = login.query!"SELECT name FROM realmlist WHERE id = ?"(config.realmId);
            foreach (row; rows) context.realmDisplayName = row.get!string(0).idup;
            if (!context.realmDisplayName.length) throw new Exception("Missing realmlist row for battlegroup realm");
        }
        context.writer = writer;
        context.configPath = configPath;
        simulation = context;
        sessions = context.sessions;
        services = context.services;
        acceptClient = (string address) => cast(NetSession) new WorldSession(context, address);
        return context;
    }

    /// Every node serves clients (docs/CLUSTER.md); only a standalone server or a cluster's coordinator speaks
    /// for the realm: its row in the realm list.
    void register(WorldContext context)
    {
        speaksForRealm = !config.cluster.enabled || config.cluster.isCoordinator; // the standby may take it over
        context.keepsHonorWeek = speaksForRealm; // the honor week is reckoned once, by the realm's speaker
        config.cluster.enabled ? context.database.markOfflineOf(writeStream, config.realmId) // (others' may have players on)
            : context.database.markAllOffline(config.realmId); // nobody is online after a restart
        if (config.cluster.enabled && config.cluster.clientAddress.length == 0)
            config.cluster.clientAddress = "127.0.0.1:" ~ to!string(config.port);
        info!"next ids: character %s, item %s, mail %s"(context.next.character, context.next.item, context.next.mail);
        realm = new RealmRegistration(login, config.realmId);
        if (speaksForRealm)
            realm.markOnline(config.allowedBuilds, config.gameType, config.realmZone);
        lastSteering = lastPopulation = lastUptime = lastMetrics = MonoTime.currTime;
        uptimeInterval = config.uptimeUpdateMinutes.minutes;
        metricsInterval = config.metricsIntervalSeconds.seconds;
        tracksBattlegroup = config.battlegroupStandbyNode && config.cluster.voter(config.cluster.nodeId) !is null;
    }

    /// Undoes what the phases set up, last first: the realm's row, the writer (what the last sessions saved is
    /// written before the connections close), then the connections.
    void close()
    {
        if (realm !is null && ownsRealm())
            realm.markOffline();
        if (writerStarted)
        {
            writer.stop();
            const s = writer.statistics;
            info!"writes: %s queued, %s written, %s replaced by newer ones, %s refused (lease), %s failed, %s retried"(
                s.queued, s.written, s.replaced, s.refused, s.failed, s.retried);
        }
        foreach (connection; [writerWorld, writerCharacters, writerLogin, world, characters, login])
            if (connection !is null)
                connection.close();
    }

    bool ownsRealm()
    {
        return speaksForRealm && (cluster is null || cluster.isCoordinator)
            && (sharedLease is null || !sharedLease.fenced);
    }

    MonoTime clusterClock()
    {
        return realmClusterClock(config.cluster.quorum);
    }

    void loseWorldLease()
    {
        writer.leaseLapsed(writer.now);
        bridge.fenceDirectDepartures();
        // The writer may have dropped the held writes as the lease ran out, before this tick: the silence is the
        // one seen while the lease held.
        const silent = silentWhileLeased > writer.databaseSilentFor ? silentWhileLeased : writer.databaseSilentFor;
        if (silent >= ClusterNode.databaseStalledAfter)
            error!"cluster: this node's lease lapsed while its database had taken none of its writes for %s s: its queued writes are dropped, and its players are loaded elsewhere as last saved (what they did since is rolled back)"(
                silent.total!"seconds");
        if (config.cluster.quorum && config.cluster.gateway)
            warning!"cluster: the gateway's lease lapsed: holding client connections for the next coordinator"();
        else
        {
            error!"cluster: this node's lease lapsed: every session ends, and nothing more is written"();
            sessions.kickAll("this server lost contact with the rest of the realm");
        }
        leaseHeld = false;
    }

    /// A cluster node (docs/CLUSTER.md): the node, the bridge its world talks to the others through, the cluster
    /// services, the write fence and what changes when its role does.
    void joinCluster(WorldContext context)
    {
        services.stopAll(); // in a cluster, only those whose regions it is granted (docs/SERVICES.md)
        startNode(context);
        bridgeWorld(context);
        // A node whose lease lapsed writes nothing: by the time its accounts and regions go elsewhere it has
        // certainly stopped, and writes after that could overwrite theirs.
        context.database = new FencedDatabase(context.database, () => cluster.regions.leaseHolds(clusterClock())
            && (sharedLease is null || !sharedLease.engaged || sharedLease.holds()));
        placeServices(context);
        fenceWrites();
        // One login per account across the cluster, and members' ids from the coordinator's blocks.
        cluster.sessions = sessions;
        context.cluster.claimSession = (uint account, ulong serial, bool held) => cluster.claimSession(account, serial, held);
        context.cluster.releaseSession = (uint account, ulong serial) => cluster.releaseSession(account, serial);
        if (!cluster.isCoordinator)
        {
            context.idPool = cluster.pool;
            // Groups are the coordinator's: this node mirrors them.
            context.groups.clear();
        }
        else
            context.groupService.startCoordinator(takeOver: false);
        followRole(context);
        flushBattlegrounds = () => context.battlegrounds.flushCheckpoints();
        info!"cluster: node %s, incarnation %s, %s; clients at %s"(cluster.id, cluster.incarnation,
            cluster.isCoordinator ? "coordinator" : "member of " ~ config.cluster.coordinator,
            config.cluster.clientAddress);
    }

    /// The cluster node, its writes' marks, the battlegroup's maps and what the world asks it of regions.
    void startNode(WorldContext context)
    {
        const linkIdle = (2 * config.cluster.failureTimeoutMs).msecs; // the links time out first, on heartbeats
        CoordinatorSetup setup;
        if (config.cluster.isCoordinator || config.cluster.standby || config.cluster.voter(config.cluster.nodeId))
            setup = coordinatorSetup(config.cluster.regionCount, data, client, context.config, context);
        // Recorded beside the write log, so that a restart after the wall clock stepped back is not refused.
        const incarnation = ClusterNode.newIncarnation(config.writeLog.length ? config.writeLog ~ ".incarnation" : null);
        cluster = new ClusterNode(config.cluster, incarnation, &clusterClock,
            (host, port, session) => server.connect(host, port, session, linkIdle),
            () => LoadReport(cast(uint) tickAverageUs, cast(uint) sessions.sessionCount, cast(uint) simulation.objectCount,
                cast(uint) min(writer.databaseSilentFor.total!"msecs", uint.max)),
            setup, config.realmId);
        // While its database takes none of its writes, the node refuses logins and holds arrivals.
        context.cluster.writesStalled = () => writer.databaseSilentFor >= ClusterNode.databaseStalledAfter;
        // A region's release (with its objects) waits for what this node wrote of it: its next owner reads it.
        cluster.writeMark = () => writer.mark;
        cluster.writtenThrough = (ulong mark) => writer.writtenThrough(mark);
        cluster.writtenUpTo = () => writer.writtenUpTo;
        cluster.lastRefusedWrite = () => writer.statistics.lastRefused;
        context.incarnation = incarnation;
        if (config.battlegroupStandbyNode)
        {
            import dmangos.cluster.services : ServiceKind;
            import std.algorithm.searching : all, canFind;

            if (sharedLease !is null)
                sharedLease.addRealm(() => cluster.regions.leaseHolds(clusterClock()) && !cluster.fenced,
                    () => battlegroupMaps.all!(map => cluster.regions.ownerAt(map, 0) == cluster.id));
            cluster.regions.allowMap = (uint map) {
                if (!battlegroupMaps.canFind(map))
                    return true;
                return sharedLease !is null && sharedLease.assignedEverywhere()
                    && (pool.context is context || pool.context.services.hosts(ServiceKind.battlegroundQueue));
            };
        }
        // The world simulates only what this node owns: maps ask, and are told of changes.
        context.cluster.ownsCell = (uint map, ulong cell) => cluster.regions.ownsCell(map, cell);
        context.cluster.battlegroundMapEpoch = (uint map) {
            import dmangos.cluster.regions : RegionState;

            foreach (ref region; cluster.regions.latestTable)
                if (region.map == map && region.state == RegionState.granted)
                    return region.epoch;
            return 0UL;
        };
        cluster.onOwnership = &context.recovery.regionsChanged;
        cluster.onCreatureRelease = &context.loans.releaseCreatureLoan;
        context.cluster.sendCreatureLoan = &cluster.creatureLoan;
        context.cluster.creatureLease = &cluster.regions.creatureRegion;
    }

    /// Replicas, players and the world's calls to other nodes go over the bridge, both ways.
    void bridgeWorld(WorldContext context)
    {
        bridge = new ClusterBridge(cluster, clusterBridgeServices(context), config.cluster.leaseMs);
        cluster.replication = bridge;
        context.replicator = bridge;
        // Players move to the node that owns the ground they stand on, their clients staying put.
        cluster.players = bridge;
        context.playerRelay = bridge;
        // Whispers to players other nodes simulate.
        context.cluster.whisperRemote = &bridge.whisperRemote;
        context.cluster.deliverRemote = &bridge.deliverRemote;
        context.cluster.requestMemberStats = &bridge.requestMemberStats;
        context.cluster.toEveryoneElsewhere = &bridge.toEveryoneElsewhere;
        context.cluster.gmRemote = &bridge.sendGmRemote;
        context.cluster.killShareElsewhere = &bridge.sendKillShare;
        context.cluster.scriptQuestCreditElsewhere = &bridge.sendScriptQuestCredit;
        context.cluster.sendRemoteGroupLoot = &bridge.sendGroupLootRoll;
        context.cluster.canSendLootCoins = &bridge.canSendLootCoins;
        context.cluster.sendRemoteLootCoins = &bridge.sendLootCoinShare;
        context.cluster.sendPartyQuest = &bridge.sendPartyQuest;
        context.cluster.sendPartySummon = &bridge.sendPartySummon;
        context.cluster.sendQuestLootCheck = &bridge.sendQuestLootCheck;
        context.cluster.sendPartyHeal = &bridge.sendPartyHeal;
        context.cluster.sendPartyAreaAura = &bridge.sendPartyAreaAura;
        context.cluster.sendTotemWeaponEnchant = &bridge.sendTotemWeaponEnchant;
        context.cluster.sendMindVisionTarget = &bridge.sendMindVisionTarget;
        context.cluster.sendAreaDamage = &bridge.sendAreaDamage;
        context.cluster.sendGameObjectSpell = &bridge.sendGameObjectSpell;
        context.dbScripts.sendScriptGameObject = &bridge.sendScriptGameObject;
        context.dbScripts.sendScriptCreatureStep = &bridge.sendScriptCreatureStep;
        context.cluster.sendCreatureSwing = &bridge.sendCreatureSwing;
        context.cluster.sendPeriodicResult = &bridge.sendPeriodicResult;
        context.cluster.signalElsewhere = &bridge.sendScriptSignal;
        context.dungeons.askDungeonEntry = &bridge.askDungeonEntry;
        context.cluster.announceFriendElsewhere = &bridge.announceFriend;
        context.cluster.guildReloadElsewhere = &bridge.sendGuildReload;
        context.cluster.guildBroadcastElsewhere = &bridge.sendGuildBroadcast;
        context.cluster.guildInviteElsewhere = &bridge.sendGuildInvitation;
        if (cluster.isCoordinator)
        {
            context.groups.changes = &bridge.groupChanged;
            context.groups.removed = &bridge.groupRemoved;
        }
        else
        {
            context.cluster.forwardGroup = &bridge.forwardGroup;
        }
        context.cluster.reserveStock = &bridge.reserveStock;
        context.cluster.releaseStock = &bridge.releaseStock;
        context.nodeId = cluster.id;
        context.cluster.regionOwnerAround = (uint map, Position at, float radius) {
            import dmangos.grid : cellKeyAt;

            const owner = cluster.regions.ownerAt(map, cellKeyAt(at.x, at.y));
            foreach (offset; [[radius, 0], [-radius, 0], [0, radius], [0, -radius]])
                if (cluster.regions.ownerAt(map, cellKeyAt(at.x + offset[0], at.y + offset[1])) != owner)
                    return ushort(0);
            return owner;
        };
    }

    /// Cluster services (docs/SERVICES.md): where each runs is in the region table; calls go over the links.
    void placeServices(WorldContext context)
    {
        import dmangos.cluster.protocol : ServiceCall, ServiceNews, ServiceReply;
        import dmangos.cluster.services : serviceMap, ServiceKind;

        services.self = cluster.id;
        services.peerIncarnation = (ushort peer) {
            if (peer == cluster.id)
                return cluster.incarnation;
            if (auto link = cluster.linkTo(peer))
                return link.peer.incarnation;
            return 0UL;
        };
        services.placement = (ServiceKind kind) => kind == ServiceKind.lootTurns
            ? cluster.coordinatorNode : cluster.regions.ownerAt(serviceMap(kind), 0);
        if (cluster.isCoordinator)
            services.start(ServiceKind.lootTurns);
        services.sendCall = (ushort node, const ref ServiceCall c) => cluster.sendTo(node, c);
        services.sendReply = (ushort node, const ref ServiceReply r) => cluster.sendTo(node, r);
        cluster.onServiceCall = (ushort peer, const ref ServiceCall c) { services.receiveCall(peer, c); };
        cluster.onServiceReply = (ushort peer, const ref ServiceReply r) { services.receiveReply(peer, r); };
        services.sendNews = (const ref ServiceNews n) { cluster.broadcast(n); };
        cluster.onServiceNews = (ushort peer, const ref ServiceNews n) {
            // Weather from a revoked host can still be in flight during reassignment.
            if (n.kind != ServiceKind.weather || services.placement(ServiceKind.weather) == peer)
                services.receiveNews(peer, n);
        };
        context.invasionHere.askInvasion();
        context.warEffortHere.askWarEffort(); // how it stands, once its service is placed (and every change after)
        context.worldPvp.ask(); // the same for world PvP
    }

    /**
     * A queued write is dropped if the writer reaches it after the lease lapsed (step 6).
     * The writer's clock is monotonic like the cluster's, so a step of the wall clock moves neither end.
     * Outside quorum mode the cluster's stops while the host is suspended and the writer's (`bootClock`)
     * does not: the fence then ends sooner, never later.
     */
    void fenceWrites()
    {
        behind.writableUntil = () {
            import std.algorithm.comparison : min;

            const at = clusterClock();
            auto ends = cluster.regions.leaseEnds;
            if (sharedLease !is null && sharedLease.engaged)
                ends = sharedLease.holds() ? min(ends, sharedLease.validUntil) : at;
            if (ends == MonoTime.max)
                return long.max;
            return writer.now + (ends > at ? (ends - at).total!"hnsecs" : -1);
        };
    }

    /// What changes as the node becomes the coordinator, stops being it, sees a new term or is fenced out.
    void followRole(WorldContext context)
    {
        // Phase 7: the standby, become the coordinator, takes up the coordinator's part of the world server.
        cluster.onPromoted = () {
            import dmangos.cluster.services : ServiceKind;

            context.cluster.forwardGroup = null;
            context.groups.clear();        // the groups too, from the database the old coordinator kept them in
            context.groups.load(context.database.loadGroups());
            context.groupService.startCoordinator(takeOver: true);
            services.start(ServiceKind.lootTurns);
            context.groups.changes = &bridge.groupChanged;
            context.groups.removed = &bridge.groupRemoved;
            context.takeOverIds();
            speaksForRealm = true;
            context.keepsHonorWeek = true;
            realm.markOnline(config.allowedBuilds, config.gameType, config.realmZone);
            info!"cluster: this node is the coordinator now: groups, channels, ids and the realm are kept here"();
        };
        cluster.onDemoted = () {
            import dmangos.cluster.services : ServiceKind;

            speaksForRealm = false;
            context.keepsHonorWeek = false;
            context.cluster.forwardGroup = &bridge.forwardGroup;
            context.groups.changes = null;
            context.groups.removed = null;
            context.groupService.stopCoordinator();
            context.idPool = cluster.pool;
            services.stop(ServiceKind.lootTurns);
        };
        cluster.onTermChanged = () {
            bridge.fenceGatewaySimulations();
            bridge.forgetHeldArrivals();
            if (leaseHeld)
                loseWorldLease();
        };
        // Fenced out by the coordinator, the node starts again as a new incarnation: what the old one simulated
        // or queued under its lease is over first (its writes are dropped), as after a restart.
        cluster.incarnationRecord = config.writeLog.length ? config.writeLog ~ ".incarnation" : null;
        cluster.onFencedOut = () {
            if (leaseHeld)
                loseWorldLease();
            leaseHeld = false;
            writer.leaseLapsed(writer.now);
            bridge.fenceGatewaySimulations();
            bridge.forgetDepartures();
            bridge.forgetHeldArrivals();
        };
    }

    /// Serves clients (and the cluster's links) until the server stops; the exit code.
    int serve(void delegate() cooperate)
    {
        installShutdownHandlers();
        server = new TcpServer(
            ServerOptions(config.bindAddress, config.port, config.idleTimeoutSeconds.seconds,
                config.maxConnections, config.updateIntervalMs.msecs),
            acceptClient, &tick);
        if (cluster !is null && !cluster.isCoordinator)
            drainBeforeStopping();
        if (cluster !is null)
            server.addListener(config.cluster.listenAddress, config.cluster.listenPort,
                (string address) => cluster.accept(address), (2 * config.cluster.failureTimeoutMs).msecs);
        server.run(cooperate, sharedLease is null ? null : &canServeInput, flushBattlegrounds);
        if (sharedLease !is null && sharedLease.fenced)
            return restartExitCode;
        if (ownsRealm())
            realm.updateUptime(cast(uint) sessions.peakSessions);
        return simulation.needsRestart ? restartExitCode : 0;
    }

    bool canServeInput()
    {
        sharedLease.tick();
        if (!sharedLease.fenced)
            return true;
        writer.leaseLapsed(writer.now);
        warning!"battlegroup %s: shared lease lost, stopping both host and queue simulation"(config.battlegroup);
        return false;
    }

    /// A clean stop drains first: the regions go to the others with their objects, and the players
    /// visiting from other nodes move on; then the node stops (at most `drainLimit` later).
    void drainBeforeStopping()
    {
        enum drainLimit = 20.seconds;
        MonoTime drainStarted;
        server.mayStop = () {
            if (cluster.isCoordinator)
                return true; // the standby that took over: a coordinator does not drain
            const now = MonoTime.currTime;
            if (drainStarted == MonoTime.init)
            {
                drainStarted = now;
                if (!cluster.drain())
                    return true; // no coordinator to hand them to: stop as if failed
                simulation.startDraining();
                info!"cluster: shutting down: handing this node's regions to the others first"();
                return false;
            }
            if (cluster.ownsNothing && bridge.visitors == 0)
            {
                info!"cluster: drained in %s ms; stopping"((now - drainStarted).total!"msecs");
                return true;
            }
            if (now - drainStarted >= drainLimit)
            {
                warning!"cluster: not drained after %s (%s region(s), %s visiting player(s) left); stopping anyway"(
                    drainLimit, cluster.regions.ownedRegions.length, bridge.visitors);
                return true;
            }
            return false;
        };
    }

    /// The server's tick: the world, then the cluster and its lease, then the realm's bookkeeping.
    void tick(MonoTime now)
    {
        if (bridge !is null)
            bridge.fenceGatewaySimulations();
        if (simulation.update(now))
            requestShutdown();
        if (cluster !is null)
            tickCluster(now);
        const took = MonoTime.currTime - now;
        metrics.recordTick(took);
        tickAverageUs = tickAverageUs * 0.95 + took.total!"usecs" * 0.05;
        if (metricsInterval > Duration.zero && now - lastMetrics >= metricsInterval)
            reportMetrics(now);
        // What this node's regions cost it, for the coordinator's balancing.
        if (cluster !is null && now - lastLoadReport >= 10.seconds)
        {
            const busyNow = server.busyTotal;
            if (lastLoadReport != MonoTime.init)
                cluster.reportLoads(bridge.regionLoads(busyNow - lastBusy, now - lastLoadReport));
            lastBusy = busyNow;
            lastLoadReport = now;
        }
        // The coordinator sends new clients to the node with the fewest players.
        if (cluster !is null && cluster.isCoordinator && now - lastSteering >= 10.seconds)
            steerClients(now);
        // Timed before the call: while the login database is unavailable, tried again at the interval,
        // not at every tick.
        if (ownsRealm() && now - lastPopulation >= 1.minutes)
        {
            lastPopulation = now;
            realm.updatePopulation(sessions.sessionCount, config.playerLimit);
        }
        if (ownsRealm() && now - lastUptime >= uptimeInterval)
        {
            lastUptime = now;
            realm.updateUptime(cast(uint) sessions.peakSessions);
        }
    }

    /// The cluster's part of a tick: the battlegroup's placement, the bridge and node, and the lease.
    void tickCluster(MonoTime now)
    {
        if (tracksBattlegroup && now >= nextBattlegroupPoll)
        {
            nextBattlegroupPoll = now + 1.seconds;
            try
            {
                const slot = BattlegroupHostLease.currentSlot(login, config.battlegroup);
                if (slot != battlegroupSlot)
                {
                    battlegroupSlot = slot;
                    cluster.pinMaps(battlegroupMaps, config.battlegroupNodeAt(slot));
                }
            }
            catch (DatabaseException e)
                warning!"battlegroup %s: cannot read shared placement: %s"(config.battlegroup, e.msg);
        }
        bridge.tick();
        cluster.tick();
        // Queued writes from an expired lease cannot follow a new grant.
        const holds = cluster.regions.leaseHolds(clusterClock());
        if (leaseHeld && !holds)
            loseWorldLease();
        else if (holds)
        {
            writer.renewLease(behind.writableUntil()); // a write waiting for the database stays writable
            silentWhileLeased = writer.databaseSilentFor;
        }
        leaseHeld = holds;
    }

    void reportMetrics(MonoTime now)
    {
        lastMetrics = now;
        const writes = writer.statistics;
        info!"%s; world: %s players, %s objects, %s ticking; writes: %s waiting, %s written, %s replaced, %s failed, %s retried%s"(
            metrics.report(&server.busy), sessions.sessionCount, simulation.objectCount, simulation.tickingCount,
            writes.waiting, writes.written, writes.replaced, writes.failed, writes.retried,
            writes.stalled ? " (the database is unavailable)" : "");
        if (cluster !is null)
        {
            foreach (line; cluster.describe())
                info!"%s"(line);
            info!"%s"(services.describe());
        }
    }

    void steerClients(MonoTime now)
    {
        import dmangos.cluster.config : splitAddress;

        lastSteering = now;
        const target = cluster.leastBusyClientAddress();
        if (target.length && target != realmAddress)
        {
            string host;
            ushort port;
            splitAddress(target, host, port);
            realm.setAddress(host, port);
            realmAddress = target;
        }
    }
}

/**
 * The coordinator's start (docs/CLUSTER.md): every map of `Map.dbc` divided into about
 * `regionCount` regions by where creatures and game objects spawn, and the counters ids come from.
 */
private CoordinatorSetup coordinatorSetup(uint regionCount, WorldData data, ClientData client, const ref WorldConfig config,
    IdCounters counters)
{
    import dmangos.cluster.regions : CellCosts, costOf, partition;

    CellCosts costs;
    foreach (cells; [data.creatureCells, data.gameObjectCells])
        foreach (map, byCell; cells)
            foreach (cell, spawns; byCell)
                costs[map][cell] = costs.get(map, null).get(cell, 0) + cast(uint) spawns.length;
    uint[] maps;
    CoordinatorSetup setup;
    foreach (ref entry; client.maps.rows)
    {
        maps ~= entry.mapId;
        if (entry.isDungeon || entry.isBattleground)
            setup.whole[entry.mapId] = true; // one node hosts all of a dungeon's (or a battleground's) copies
    }
    if (config.battlegroup.length)
    {
        const host = config.battlegroupStandbyNode ? 0 : config.battlegroupNode;
        foreach (map; battlegroupMaps)
            setup.pinned[map] = cast(ushort) host;
    }
    setup.regions = partition(maps, costs, regionCount, setup.whole);
    foreach (ref r; setup.regions)
        setup.cost[r.id] = costOf(costs, r.map, r.rect);
    // The cluster services, a region each on maps of their own (docs/SERVICES.md): placed as regions are.
    {
        import dmangos.cluster.services : clusterServiceKinds, serviceRegions;

        uint next;
        foreach (ref r; setup.regions)
            next = r.id >= next ? r.id + 1 : next;
        foreach (r; serviceRegions(clusterServiceKinds, next))
        {
            setup.regions ~= r;
            setup.cost[r.id] = 1;
        }
    }
    setup.ids = counters;
    size_t split;
    foreach (ref r; setup.regions)
        split += isContinentMap(r.map);
    info!"cluster: the world is divided into %s regions (%s of them on the continents)"(setup.regions.length, split);
    foreach (ref r; setup.regions)
        if (setup.cost[r.id])
            info!"cluster:   region %s: map %s, cells x %s..%s, y %s..%s, %s spawns"(r.id, r.map, r.rect.x0, r.rect.x1 - 1,
                r.rect.y0, r.rect.y1 - 1, setup.cost[r.id]);
    return setup;
}

private MySqlConnection connect(string connectionString, string library, string what)
{
    const connection = ConnectionInfo.parse(connectionString);
    info!"%s database: %s"(what, connection.toString);
    return new MySqlConnection(connection, library);
}
