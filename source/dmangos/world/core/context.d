/**
 * The state every session on a world server shares: `WorldContext`.
 *
 * A world node has one `WorldContext`. It owns the configuration, the world and login databases
 * (and the write-behind writer), the static world and client data, the scripts, the authenticated
 * sessions and the players online, the maps with their terrain, the dungeon instances with their
 * binds, groups, guilds, battlegrounds, weather, shutdown countdown, and the cluster's view of this
 * node (its regions, the players other nodes simulate, the delegates that reach other nodes).
 *
 * It runs the world's tick (`update`): each map's players, creatures and game objects, then the
 * deaths, then what belongs to no one map (instances, scripts, weather, respawns, auctions, mail,
 * the honor week). It also makes creatures, pets, summons and spawns, and settles what happens
 * outside any session. The server loop is single-threaded, so none of this needs locking.
 */
module dmangos.world.core.context;

import std.typecons : Flag, No, Yes;

import dmangos.cluster.protocol : PartyQuest;
import dmangos.bytes : ByteReader, ByteWriter;
import dmangos.cluster.services : ServiceHost, ServiceKind;
import dmangos.world.core.worldenvironment : WorldEnvironment;
import dmangos.world.core.idsource : IdSource;
import dmangos.world.core.scriptworld : ScriptWorld;
import dmangos.world.core.writebehind : pollingWrites, Writer;
import dmangos.clientversion : isTbc, isWotlk;
import dmangos.protocol.packet : Packet;
import dmangos.scripting.api : CreatureLoaded, Spawned;
import dmangos.world.character.corpse : Corpse;
import dmangos.world.cluster.hooks : ClusterHooks;
import dmangos.world.cluster.servicecheckpoint : RealmServiceCheckpoint;
import dmangos.world.core.remoteplayers : RemotePlayers;
import dmangos.world.core.scriptcredits : ScriptCredits;
import dmangos.world.core.sessions : Sessions;
import dmangos.world.core.spawner : Spawner;
import dmangos.world.core.spawnbook : SpawnBook;
import dmangos.world.creatures.creature : virtualItemOf;
import dmangos.world.creatures.factory : CreatureFactory;
import dmangos.world.data.database : ArenaForfeitRecord, MailItem;
import dmangos.world.data.scriptlookup : ScriptLookup;
import dmangos.world.data.worldconditions : WorldConditions;
import dmangos.world.data.worlddata : SpawnDataTemplate;
import dmangos.world.gm.ticketdesk : TicketDesk;
import dmangos.world.instances.battleground : Side;
import dmangos.world.objects : isPlayerGuid;
import dmangos.world.objects.factory : GameObjectFactory;
import dmangos.world.objects.spawnindex : SpawnIndex;
import dmangos.world.objects.traps : Traps;
import dmangos.world.social.arenaresults : ArenaResults;
import dmangos.world.spells.difficulty : eachLargerSpell;
import dmangos.world.spells.summons : Summons;
static import dmangos.protocol.updatefields;
import core.time : Duration, minutes, MonoTime, msecs, seconds;

import std.path : buildPath;
import std.random : Random, uniform, unpredictableSeed;
import std.typecons : Nullable, Tuple;

import dmangos.auth.accounts : AccountLevel;
import dmangos.auth.database : LoginDatabase, MemoryLoginDatabase;
import dmangos.cluster.ownership : IdCounters, IdKind, IdPool;
import dmangos.cluster.protocol : PresenceEntry;
import dmangos.world.session.whisper : WhisperFrom;
import dmangos.cluster.regions : Region, RegionState;
import dmangos.world.creatures.creature : Creature, CreatureParts, CreatureSpawn, CreatureTemplate, Npc, NpcStandIn, TempSpawn, TempSpawnType, VirtualItem;
import dmangos.world.objects.gameobject : GameObject, GameObjectSpawn, GameObjectTemplate, GameObjectType, GoLootState;
import dmangos.world.objects.pools : GameObjectPools;
import dmangos.world.social.auctionhouse;
import dmangos.world.data.database : MailRecord;
import dmangos.world.objects.movement : Position;
import dmangos.world.cluster.migration : Migrant, MigrantKind, encodeBundle;
import dmangos.world.cluster.replication : Replica, Replicator;
import dmangos.world.social.channel : ChannelSettings;
import dmangos.grid : cellKeyAt;
import dmangos.world.social.channelservice : channelCommand, ChannelCall, ChannelOp, ChannelService, ChannelsHost;
import dmangos.world.instances.battleground : Battlegrounds;
import dmangos.world.events.gameevents : GameEvents, scheduleFor;
import dmangos.world.creatures.linking : CreatureLink, inLinkRange, LinkFlag;
import dmangos.world.creatures.ai : LinkEvent;
import dmangos.world.objects : HighGuid, highGuidOf, makeGuid, temporaryCounterStart, UpdateValues;
import dmangos.world.combat.unit : UnitKind, UnitRef;
import dmangos.world.instances.bgqueue : battlegroundOfMap, BattlegroundQueue, BattlegroundQueueHost;
import dmangos.world.events.scourge : InvasionHost, InvasionState;
import dmangos.world.events.wareffort : WarEffort, WarEffortHost;
import dmangos.world.events.worldpvp : WorldPvp, WorldPvpFollower, WorldPvpHost;
import dmangos.cluster.protocol : ChannelCommand;
import dmangos.protocol.opcodes : ChatType, Language, Opcode;
import dmangos.world.core.map : GameObjectOnMap, Map, MapDirectory;
import dmangos.world.creatures.lore : CreatureLore;
import dmangos.world.core.mapworld : MapWorld;
import dmangos.world.creatures.npcdata : BroadcastText;
import dmangos.world.spells : SpellInfo;
import dmangos.scripting.api : ActionResult, EntityRef, GameObjectHost, Location, QuestProgress, Waypoint;
import dmangos.scripting.registry : ScriptHandle, ScriptKind, ScriptRuntime;
import dmangos.content : scriptModules;
import dmangos.world.instances.scripthost : InstanceScript;
import dmangos.world.instances.titanrunes : TitanRunes;
import dmangos.world.social.guild : Guilds, Guild, GuildRight;
import dmangos.world.character.store : DeleteOptions, GuidCounters;
import dmangos.world.objects.transports : ShipObject, mapAt, transportClock;
import dmangos.world.data.clientdata : ClientData;
import dmangos.world.core.config : WorldConfig;
import dmangos.world.data.database : DungeonFightCheckpoint, InstanceChestRecord, InstanceCorpseRecord, PickpocketRecord,
    QuestActorCheckpoint, WorldDatabase;
import dmangos.world.creatures.pools : CreaturePools;
import dmangos.vmap.gameobjectmodels : GameObjectModels;
import dmangos.world.objects.collision : GameObjectCollision;
import dmangos.world.objects.elevators : ElevatorPath;
import dmangos.vmap.maptree : ModelCache;
import dmangos.world.core.terrain : Terrain;
import dmangos.world.social.group : GroupDirectory, Groups, memberStatus, MemberStatus;
import dmangos.world.social.groupservice : groupCommand, GroupOp, GroupService;
import dmangos.cluster.protocol : AreaDamage, CreatureLoan, CreatureSwing, GameObjectSpell, GmRemote, GroupCommand, GroupLootRoll,
    KillShare, LootCoinShare, PartyHeal, PeriodicResult, QuestLootCheck, ScriptSignal, SwingRetaliation;
import dmangos.world.character.loot : Loot, LootItem, maxLootItems;
import dmangos.world.core.map : Inhabitant, MapObject, MapSettings, VisibilityFacts;
import dmangos.world.core.online : OnlinePlayer;
import dmangos.world.character : Character, PlayerDirectory;
import dmangos.world.character.player : PlayerState;
import dmangos.world.character.playercreate : CreationSettings;
import dmangos.world.spells.ids : ImplicitTarget, SpellEffect, noEffect;
import dmangos.world.data.worlddata : EventCreature, EventMail, PoolMember, Ship, SpawnGroupCondition, SpellListEntry, WorldData;

/// A cluster member has no ids of a kind left (`WorldContext.nextItemGuid`): the coordinator's next block has not come.
class IdsExhausted : Exception
{
    import std.exception : basicExceptionCtors;

    mixin basicExceptionCtors;
}

/// How a player simulated on another node than its client's talks to the other node.
interface PlayerRelay
{
    void toHome(ushort home, uint account, ushort opcode, const(ubyte)[] body_);
    void toOwner(ushort owner, uint account, ushort opcode, const(ubyte)[] body_);
    void disconnect(ushort owner, uint account);
    void migrate(ushort target, uint account, const(ubyte)[] state);
    void left(ushort home, uint account, bool toCharacterScreen);
    /// To the home: the player's simulation moved on from this node to `next`, a third node.
    void moved(ushort home, uint account, ushort next);
    /// The owner-side session of `account` is done (its player left the world or moved on).
    void remoteDone(uint account);
}

/// A dungeon or raid copy an account went into, and when (Unix time).
struct InstanceEntry
{
    uint instance; /// 0: one not known where it was counted (a copy another node was to make)
    long at;
}

/// The most dungeon and raid copies an account goes into in an hour (docs/FORMULAS.md, "Instances per hour").
enum maxInstancesPerHour = 5;

/// The entries of `entries` made less than an hour before `now`.
InstanceEntry[] withinTheHour(InstanceEntry[] entries, long now) pure nothrow @safe
{
    import std.algorithm.iteration : filter;
    import std.array : array;

    return entries.filter!(e => now - e.at < 3600).array;
}

/// Whether, having gone into `recent` within the hour, going into copy `instance` (0: a new one) is one too many.
bool tooManyInstances(const(InstanceEntry)[] recent, uint instance) pure nothrow @nogc @safe
{
    import std.algorithm.searching : canFind;

    if (instance && recent.canFind!(e => e.instance == instance))
        return false;
    return recent.length >= maxInstancesPerHour;
}

/// A player another node of the cluster simulates, as its node described it.
struct RemotePlayer
{
    ushort node;
    PresenceEntry entry;
}

/// What a `PresenceEntry.flags` says of a player.
enum PresenceFlags : uint
{
    gmTag = 1,
    afk = 2,
    dnd = 4,
    staff = 8,        /// its account has staff access
}

/// The phases of a tick, in their order (docs/DESIGN.md, step 4; `WorldContext.update`).
enum TickPhase : ubyte
{
    maps,   /// on each map: its players, then its creatures and game objects
    deaths, /// the creatures that died: their dungeon's scripts, their respawn
    world,  /// what belongs to no one map: dungeon copies, scripts, weather, respawns, auctions, mail
}

/// A shutdown or restart counting down.
struct ShutdownTimer
{
    MonoTime at;        /// when the server stops
    bool restart;       /// stop with the restart exit code
    long lastAnnounced = long.max; /// seconds left at the last warning
}

/**
 * The script signals applied from one node (`ScriptSignal.sequence`): each once, in whatever order they come (one
 * may come straight, another, sent before it, by way of a node it was passed on from: audit 2026-12-01, cluster
 * finding 12). Below `floor`, all are taken as seen; above it, those in `above` are. The window is bounded: past
 * `window` numbers above the floor, the floor rises to the lowest half's top.
 */
struct SignalsSeen
{
    enum window = 4096;
    ulong floor;
    bool[ulong] above;

    /// Whether `sequence` comes for the first time (it is then recorded).
    bool first(ulong sequence)
    {
        import std.algorithm.sorting : sort;

        if (sequence <= floor || sequence in above)
            return false;
        above[sequence] = true;
        if (above.length > window)
        {
            auto numbers = above.keys;
            numbers.sort();
            floor = numbers[$ / 2];
            foreach (n; numbers[0 .. $ / 2 + 1])
                above.remove(n);
        }
        return true;
    }
}

/**
 * Configuration, databases, static data and the authenticated sessions.
 *
 * The server runs a single-threaded event loop, so none of this needs locking.
 */
final class WorldContext : GroupDirectory, IdCounters, WorldEnvironment, PlayerDirectory, MapDirectory,
    IdSource, ScriptWorld, MapWorld, CreatureLore, SpawnBook
{
    /// How this node reaches the others of its cluster: each hook null when it runs alone (set by world/main.d;
    /// `dmangos.world.cluster.hooks`).
    private ClusterHooks cluster_;
    /// ditto: its getter (a role, `MapWorld`, names it)
    @property ClusterHooks cluster() { return cluster_; }
    @property const(ClusterHooks) cluster() const { return cluster_; } /// ditto

    // `WorldEnvironment`: what a part runs on (its accessors read the fields below as they are now).
    WorldData worldData() { return worldData_; }
    const(WorldData) worldData() const { return worldData_; } /// ditto
    ref const(WorldConfig) settings() const { return config; }
    MonoTime now() const { return clock(); }
    ushort node() const { return nodeId; }
    WorldDatabase worldDatabase() { return database; }

    import dmangos.world.objects.respawns : ObjectRespawns;

    /// See `dmangos.world.objects.respawns`.
    private ObjectRespawns objectRespawns_;
    /// ditto: its getter (a role, `MapWorld`, names it)
    @property ObjectRespawns objectRespawns() { return objectRespawns_; }
    @property const(ObjectRespawns) objectRespawns() const { return objectRespawns_; } /// ditto

    import dmangos.world.objects.scriptrunner : ObjectScripts;

    /// See `dmangos.world.objects.scriptrunner`.
    private ObjectScripts objectScripts_;
    /// ditto: its getter (a role, `MapWorld`, names it)
    @property ObjectScripts objectScripts() { return objectScripts_; }
    @property const(ObjectScripts) objectScripts() const { return objectScripts_; } /// ditto

    import dmangos.world.social.grouprelay : GroupRelay;

    /// See `dmangos.world.social.grouprelay`.
    private GroupRelay groupRelay_;
    /// ditto: its getter (a role, `MapWorld`, names it)
    @property GroupRelay groupRelay() { return groupRelay_; }
    @property const(GroupRelay) groupRelay() const { return groupRelay_; } /// ditto

    import dmangos.world.spells.remotespells : RemoteSpells;

    /// See `dmangos.world.spells.remotespells`.
    private RemoteSpells remoteSpells_;
    /// ditto: its getter (a role, `MapWorld`, names it)
    @property RemoteSpells remoteSpells() { return remoteSpells_; }
    @property const(RemoteSpells) remoteSpells() const { return remoteSpells_; } /// ditto

    import dmangos.world.cluster.migration : MigrantKeeper;

    /// See `dmangos.world.cluster.migration`.
    MigrantKeeper migrants;

    import dmangos.world.cluster.creatureloans : CreatureLoans;

    /// See `dmangos.world.cluster.creatureloans`.
    private CreatureLoans loans_;
    /// ditto: its getter (a role, `MapWorld`, names it)
    @property CreatureLoans loans() { return loans_; }
    @property const(CreatureLoans) loans() const { return loans_; } /// ditto

    import dmangos.world.cluster.regionrecovery : RegionRecoverer;

    /// See `dmangos.world.cluster.regionrecovery`.
    RegionRecoverer recovery;

    import dmangos.world.creatures.deaths : DeadCreatures;

    /// See `dmangos.world.creatures.deaths`.
    private DeadCreatures deadCreatures_;
    /// ditto: its getter (a role, `MapWorld`, names it)
    @property DeadCreatures deadCreatures() { return deadCreatures_; }
    @property const(DeadCreatures) deadCreatures() const { return deadCreatures_; } /// ditto

    import dmangos.world.gm.spawnediting : SpawnEditor;

    /// See `dmangos.world.gm.spawnediting`.
    SpawnEditor spawnEditor;

    import dmangos.world.events.scourge : InvasionFollower;

    /// See `dmangos.world.events.scourge`.
    private InvasionFollower invasionHere_;
    /// ditto: its getter (a role, `CreatureLore`, names it)
    @property InvasionFollower invasionHere() { return invasionHere_; }
    @property const(InvasionFollower) invasionHere() const { return invasionHere_; } /// ditto

    import dmangos.world.events.gameevents : EventCalendar;

    /// See `dmangos.world.events.gameevents`.
    EventCalendar calendar;

    import dmangos.world.creatures.linking : Linking;

    /// What the links of this node's creatures do (`dmangos.world.creatures.linking.Linking`).
    private Linking links_;
    /// ditto: its getter (a role, `MapWorld`, names it)
    @property Linking links() { return links_; }
    @property const(Linking) links() const { return links_; } /// ditto

    import dmangos.world.events.wareffort : WarEffortFollower;

    /// See `dmangos.world.events.wareffort`.
    private WarEffortFollower warEffortHere_;
    /// ditto: its getter (a role, `CreatureLore`, names it)
    @property WarEffortFollower warEffortHere() { return warEffortHere_; }
    @property const(WarEffortFollower) warEffortHere() const { return warEffortHere_; } /// ditto

    import dmangos.world.objects.ships : Ships;

    /// See `dmangos.world.objects.ships`.
    private Ships fleet_;
    /// ditto: its getter (a role, `CreatureLore`, names it)
    @property Ships fleet() { return fleet_; }
    @property const(Ships) fleet() const { return fleet_; } /// ditto

    import dmangos.world.social.postoffice : PostOffice;

    /// See `dmangos.world.social.postoffice`.
    PostOffice postOffice;

    import dmangos.world.instances.dungeons : Dungeons;

    /// The dungeon copies this node hosts and the binds to them (`dmangos.world.instances.dungeons`).
    Dungeons dungeons;

    import dmangos.world.creatures.dbscripts : DbScripts;

    /// The database scripts (`dbscripts_on_*`) under way (`dmangos.world.creatures.dbscripts`).
    DbScripts dbScripts;

    /// See `DbScripts.startScript`.
    bool startScript(imported!"dmangos.world.creatures.dbscripts".DbScriptType type, uint id, Map map, ulong source,
        ulong target, imported!"dmangos.world.creatures.dbscripts".ScriptUnique unique
            = imported!"dmangos.world.creatures.dbscripts".ScriptUnique.no)
    {
        return dbScripts.startScript(type, id, map, source, target, unique);
    }

    /// See `DbScripts.placeWildGameObject`.
    void placeWildGameObject(Map map, uint entry, Position at, uint duration, ushort from = 0, bool forwarded = false)
    {
        dbScripts.placeWildGameObject(map, entry, at, duration, from, forwarded);
    }

    /// See `DbScripts.usesOutdoorObjectQueue`.
    bool usesOutdoorObjectQueue(Map map, uint entry, uint duration)
    {
        return dbScripts.usesOutdoorObjectQueue(map, entry, duration);
    }

    /// See `DbScripts.queueOutdoorObject`.
    bool queueOutdoorObject(Map map, uint entry, Position at, uint duration)
    {
        return dbScripts.queueOutdoorObject(map, entry, at, duration);
    }

    import dmangos.world.events.weatherservice : WeatherHost, WeatherNotice, ZoneWeather;

    /// The realm's weather as this node knows it (`dmangos.world.events.weatherservice.ZoneWeather`).
    ZoneWeather weather;

    import dmangos.world.data.worldcatalog : CatalogFollower;

    /// The world catalogs (vendors, trainers, quests, ...) as staff edits on any node change them.
    CatalogFollower catalogs;

    WorldConfig config;
    WorldDatabase database;
    /// The thread `database` writes through (`dmangos.world.core.writebehind`); null: writes are immediate.
    Writer writer;
    /**
     * The cluster services this node hosts and calls (docs/SERVICES.md). Standalone, it hosts them all
     * (`startAllServices`); in a cluster, those whose regions it was granted (`regionsChanged`).
     */
    private ServiceHost services_;
    /// ditto: its getter (a role, `MapWorld`, names it)
    @property ServiceHost services() { return services_; }
    @property const(ServiceHost) services() const { return services_; } /// ditto
    private WorldData worldData_; // `worldData`: the world's static data (spells, creatures, items, quests, ...)
    private ClientData clientData_; // `clientData` to read it, `editClientData` to change it
    /// The guilds, all of them, as saved (`dmangos.world.social.guild`).
    Guilds guilds;

    /// The gameplay scripts (docs/SCRIPTING.md), found in `dmangos.content` at compile time.
    private ScriptRuntime scripts_;
    /// ditto: its getter (a role, `MapWorld`, names it)
    /// The scripts' numbers the world database changes (`script_tunable`): a row no script declares, or whose value
    /// does not read, is reported and left out.
    package(dmangos.world) void loadTunables()
    {
        import dmangos.log : warning;
        import dmangos.scripting.tunables : applyTunables;

        foreach (problem; applyTunables(database.loadScriptTunables()))
            warning!"%s"(problem);
    }

    @property ScriptRuntime scripts() { return scripts_; }
    @property const(ScriptRuntime) scripts() const { return scripts_; } /// ditto
    package(dmangos.world) InstanceScript[uint] instanceScripts; // by instance id: the scripts of the copies loaded here
    package(dmangos.world) InstanceScript[uint] worldScripts;    // by map id, the continents' scripts here

    /// Next free character, item and mail ids.
    GuidCounters next;

    /// The sessions authenticated on this node (`dmangos.world.core.sessions`).
    Sessions sessions;

    /// The maps that have players on them, by map id.
    package(dmangos.world) Map[uint] maps;
    private Terrain[uint] terrains;
    private ModelCache vmapModels;     // the buildings and doodads all maps share
    private GameObjectModels gameObjectModels;

    /// Players in the world, by guid and by lower-cased name.
    package(dmangos.world) Character[ulong] online;
    private Character[dstring] onlineByName;

    /// Parties and raids, online or not.
    private Groups groups_;
    /// ditto: its getter (a role, `MapWorld`, names it)
    @property Groups groups() { return groups_; }
    @property const(Groups) groups() const { return groups_; } /// ditto

    /// This node is shutting down cleanly (a drain): players visiting it move on at once.
    bool draining;

    /// The rules of what changes groups (on the coordinator; other nodes send it their players' commands).
    GroupService groupService;

    /// The players other nodes simulate, and where one was last heard of (`dmangos.world.core.remoteplayers`).
    RemotePlayers remotePlayers;

    /// Quest credit scripts on other nodes gave players here (`dmangos.world.core.scriptcredits`).
    ScriptCredits scriptCredits;

    /// Accounts and bans in the login database, as the login server manages them (GM commands).
    LoginDatabase accounts;

    /// A shutdown counting down, if any (`.server shutdown`).
    Nullable!ShutdownTimer shutdown;

    /// Set when the server stopped for a restart.
    bool restartRequested;

    /// In a cluster, where maps send replicas of their objects; null when standalone.
    Replicator replicator;

    /// On a cluster member, the id blocks the coordinator handed out; null otherwise.
    IdPool idPool;

    /// In a cluster, this node's id, and the node that owns a map's ground around a point:
    /// a player simulated here moves to the owner of where it stands. Null when standalone.
    ushort nodeId;
    PlayerRelay playerRelay; /// ditto

    void relayToHome(ushort home, uint account, ushort opcode, const(ubyte)[] body_)
    {
        playerRelay.toHome(home, account, opcode, body_);
    }

    void relayToOwner(ushort owner, uint account, ushort opcode, const(ubyte)[] body_)
    {
        playerRelay.toOwner(owner, account, opcode, body_);
    }

    void relayDisconnect(ushort owner, uint account)
    {
        playerRelay.disconnect(owner, account);
    }

    /// A player arrives from another node: in the lists of who is online, and on its map.
    void enterWorldMigrated(Character who, const(ulong)[] known)
    {
        import dmangos.world.data.worlddata : toLowerName;

        online[who.state.guid] = who;
        onlineByName[toLowerName(who.state.name)] = who;
        mapOf(who).addMigrated(who, known);
        if (cluster.announcePresence !is null)
            cluster.announcePresence(who, true);
    }

    /// A player's simulation leaves for node `next`: off the map and the lists, without a word.
    void leaveWorldForMigration(Character who, ushort next)
    {
        import dmangos.world.data.worlddata : toLowerName;

        mapOf(who).removeForMigration(who, next);
        remotePlayers.leftFor(who.state.guid, next, who.state.level);
        online.remove(who.state.guid);
        onlineByName.remove(toLowerName(who.state.name));
        if (cluster.announcePresence !is null)
            cluster.announcePresence(who, false);
    }

    private ulong gameplaySequence;

    /// The cluster incarnation supplies a floor compatible with numbers issued before range reservations.
    ulong incarnation;
    private ulong gameplayReservedUntil;
    private enum uint gameplayBlockSize = 1 << 20;

    ulong nextGameplaySequence()
    {
        import std.datetime.systime : Clock;
        import dmangos.mysql : DatabaseException;

        if (incarnation && (!gameplayReservedUntil || gameplaySequence == gameplayReservedUntil))
        {
            const first = database.reserveGameplaySequences(config.realmId, config.cluster.nodeId,
                incarnation << 20, gameplayBlockSize);
            if (!first)
                throw new DatabaseException("could not reserve gameplay sequence numbers");
            gameplaySequence = first - 1;
            gameplayReservedUntil = gameplaySequence + gameplayBlockSize;
        }
        else if (!incarnation && !gameplaySequence)
            gameplaySequence = cast(ulong) Clock.currStdTime;
        return ++gameplaySequence;
    }

    import dmangos.cluster.protocol : PartySummon;

    import dmangos.cluster.protocol : TotemWeaponEnchant;
    import dmangos.cluster.protocol : MindVisionTarget;

    /// Find a remote solo recipient even when it has no replica near the victim.
    Tuple!(ushort, "node", uint, "level") remoteKillRecipient(ulong guid, Map map_)
    {
        import dmangos.protocol.updatefields : TypeId, UNIT_FIELD_LEVEL;

        alias Route = typeof(return);
        if (const hint = remotePlayers.recentHandoff(guid))
            return Route(hint.node, hint.level);
        if (const owner = remotePlayer(guid))
            return Route(owner.node, owner.entry.level);
        if (auto copy = cast(Replica) map_.findObject(guid))
            if (copy.fields.type == TypeId.player)
                return Route(copy.owner, copy.fields.level);
        return Route.init;
    }

    package(dmangos.world) void killShareArrived(const ref KillShare share)
    {
        import dmangos.world.combat.honor : HonorVictim;

        auto player = onlinePlayer(share.target);
        if (player is null || player.state is null)
        {
            // A peer sent the credit before its presence caught up with our handoff.
            if (!share.forwarded && cluster.killShareElsewhere !is null)
                if (const hint = remotePlayers.recentHandoff(share.target))
                {
                    auto onward = cast(KillShare) share;
                    onward.forwarded = true;
                    cluster.killShareElsewhere(hint.node, onward);
                }
            return;
        }
        if (share.entry)
            return player.looting.killShared(share);
        if (isPlayerGuid(share.victim) && share.victim != share.target)
            player.honor.playerKilledByMe(HonorVictim(share.victim, share.level, share.race, share.rank, share.visualRank,
                share.honorless, Position(share.x, share.y, share.z)), share.map, share.instance);
    }

    /// Node `node` is gone, and its players with it.
    void presenceLost(ushort node)
    {
        remotePlayers.nodeGone(node);
        if (auto channels = channelService)
            channels.nodeLost(node);
        if (battlegroup !is null)
            battlegroup.queue.nodeLost(config.realmId, node);
        else if (!config.battlegroup.length)
            if (auto queue = battlegroundQueue)
                queue.nodeLost(0, node);
    }

    /// A player another node simulates, by guid; null if none.
    const(RemotePlayer)* remotePlayer(ulong guid)
    {
        return remotePlayers.find(guid);
    }

    /// A player another node simulates, by name (any case); null if none.
    const(RemotePlayer)* remotePlayer(string name)
    {
        return remotePlayers.find(name);
    }

    /// When `update` last ran.
    private MonoTime lastUpdate;

    /// When the server started, in Unix time and on `MonoTime`'s clock.
    package(dmangos.world) long startUnixTime;
    package(dmangos.world) long startUnixMillis; /// the same, to the millisecond (ships' schedules)
    package(dmangos.world) MonoTime startClock;

    /// Chooses creatures' models and levels.
    package(dmangos.world) Random spawnRandom;
    ref Random random() { return spawnRandom; } /// See `WorldEnvironment.random`.
    @property TitanRunes titanRunes() { return dungeons.titanRunes; } /// See `MapSystems`.

    /// Makes creatures from their spawns, and other entries or levels of them (`dmangos.world.creatures.factory`).
    private CreatureFactory creatureFactory_;
    @property CreatureFactory creatureFactory() { return creatureFactory_; } /// ditto (`SpawnBook`)
    @property const(CreatureFactory) creatureFactory() const { return creatureFactory_; } /// ditto

    /// Makes game objects from their spawns (`dmangos.world.objects.factory`).
    private GameObjectFactory objectFactory_;
    @property GameObjectFactory objectFactory() { return objectFactory_; } /// ditto (`SpawnBook`)
    @property const(GameObjectFactory) objectFactory() const { return objectFactory_; } /// ditto

    /// Which spawns of a cell come up as it loads (`dmangos.world.core.spawner`).
    private Spawner spawner_;
    @property Spawner spawner() { return spawner_; } /// ditto (`SpawnBook`)
    @property const(Spawner) spawner() const { return spawner_; } /// ditto

    /// The time source sessions use (ping pacing); tests replace it.
    MonoTime delegate() clock;

    /// The configuration file, which `.server rehash` reads again; null when there is none (tests).
    string configPath;

    /// Lines written to the GM command log (tests read them; the file gets them too).
    string[] gmLogLines;

    this(WorldConfig config, WorldDatabase database, WorldData data, ClientData client,
        LoginDatabase accounts = null, Battlegroup sharedBattles = null)
    in (database !is null && data !is null && client !is null)
    {
        cluster_ = new ClusterHooks;
        cluster_.lookingForGroupListedHere = &lookingForGroupListed;
        sessions = new Sessions(cluster_, () => writer);
        remotePlayers = new RemotePlayers;
        scriptCredits = new ScriptCredits(this, this, &settleWrites);
        // (each takes those made before it: the order matters)
        services_ = new ServiceHost;
        fleet_ = new Ships(this);
        dbScripts = new DbScripts(this, fleet_, cluster_);
        tickets = new TicketDesk;
        objectRespawns_ = new ObjectRespawns(this, fleet_, cluster_, dbScripts);
        objectScripts_ = new ObjectScripts(this, services_);
        groupRelay_ = new GroupRelay(this, cluster_, remotePlayers);
        remoteSpells_ = new RemoteSpells(this, fleet_, cluster_, dbScripts, objectScripts_, remotePlayers);
        migrants = new MigrantKeeper(this, fleet_, cluster_, dbScripts, remoteSpells_);
        loans_ = new CreatureLoans(this, cluster_, migrants);
        recovery = new RegionRecoverer(this, services_, fleet_, cluster_, dbScripts, objectRespawns_, migrants, loans_);
        deadCreatures_ = new DeadCreatures(this, cluster_, objectRespawns_, migrants, loans_, recovery,
            guid => worldPvp.halaaGuardDied(guid));
        spawnEditor = new SpawnEditor(this, fleet_, cluster_, objectRespawns_, deadCreatures_);
        invasionHere_ = new InvasionFollower(this, services_);
        calendar = new EventCalendar(this, loans_, deadCreatures_, invasionHere_);
        links_ = new Linking(this);
        warEffortHere_ = new WarEffortFollower(this, services_);
        postOffice = new PostOffice(this, this, this);
        dungeons = new Dungeons(this, cluster_, dbScripts, objectRespawns_, migrants, loans_, recovery,
            deadCreatures_, calendar, links_);
        this.accounts = accounts is null ? new MemoryLoginDatabase : accounts;
        this.config = config;
        this.database = database;
        worldData_ = data;
        clientData_ = client;
        foreach (ref spawn; data.creatureSpawns)
            if (spawn.guid > initialCreatureSpawn)
                initialCreatureSpawn = spawn.guid;
        foreach (ref spawn; data.gameObjectSpawns)
            if (spawn.guid > initialGameObjectSpawn)
                initialGameObjectSpawn = spawn.guid;
        this.clock = () => MonoTime.currTime;
        this.spawnRandom = Random(unpredictableSeed);
        {
            import std.datetime.systime : Clock;

            const wall = Clock.currTime;
            startUnixTime = wall.toUnixTime;
            startUnixMillis = wall.toUnixTime!long * 1000 + wall.fracSecs.total!"msecs";
            startClock = MonoTime.currTime;
        }
        this.next = database.highestGuids();
        // (the database as it is at each write: cluster fencing replaces it after this)
        this.groups_ = new Groups(() => this.database, this, next.group, config.battlegroup.length ? config.realmId : 0);
        groupService = new GroupService(this, this, this, groups,
            (ServiceKind kind) => RealmServiceCheckpoint(this, kind));
        groupService.listingChanged = &lookingForGroupListedAnywhere;
        deadCreatures.respawnAt = database.loadCreatureRespawns();
        creaturePools_ = new CreaturePools(() => this.database, config.realmId, data, deadCreatures.respawnAt);
        objectRespawns.gameObjectRespawnAt = database.loadGameObjectRespawns();
        objectRespawns.gameObjectPools = new GameObjectPools(() => this.database, config.realmId, data, objectRespawns.gameObjectRespawnAt,
            config.cluster.enabled);
        groups.load(database.loadGroups());
        guilds = new Guilds;
        guilds.load(database.loadGuilds());
        guilds.arenaTeams.load(database.loadArenaTeams());
        scripts_ = ScriptRuntime.of!scriptModules();
        eachLargerSpell(this, &scripts_.alsoServe);
        loadTunables();
        creatureFactory_ = new CreatureFactory(data, client, calendar, scripts_,
            this, &spawnRandom, &terrain);
        objectFactory_ = new GameObjectFactory(data, fleet_, this, scripts_,
            () => worldPvp);
        summons = new Summons(this, this, this, creatureFactory, objectFactory, &spawnRandom, &dbScripts.scriptedGameObjects);
        objectScripts_.summonObjectAt = &summons.summonGameObjectAt;
        spawner_ = new Spawner(data, this, this, creatureFactory, objectFactory, loans_,
            deadCreatures_, recovery, objectRespawns_, creaturePools, calendar, dungeons, links_);
        scriptLookup = new ScriptLookup(this, scripts_);
        spawns = new SpawnIndex(this);
        reportScripts();
        creatureFactory.reportScriptedEventAi(&creatureSpawnOf);
        signalSequence = ulong(startUnixTime) << 20; // above what an earlier run of this node sent
        dungeons.loadInstances();
        // The cluster services this node can run (docs/SERVICES.md); standalone it runs them all at once.
        import dmangos.world.social.groupservice : LootTurnHost;

        services.provide!LootTurnHost((const(ubyte)[]) => LootTurnHost(groups, this));
        provideBattlegroundQueue();
        battlegrounds = new Battlegrounds(this, services_, cluster_, dungeons);
        traps = new Traps(this, battlegrounds, objectScripts_);
        conditions = new WorldConditions(this, battlegrounds, dungeons, calendar,
            warEffortHere, invasionHere, &instanceScript);
        if (config.cluster.enabled && !config.cluster.gateway)
            conditions.readOutdoorWorldStates();
        if (sharedBattles !is null) sharedBattles.attach(this);
        calendar.gameEvents = new GameEvents;
        data.npcs.conditions.eventActive = (uint id) => calendar.gameEvents.isActive(id);
        data.npcs.conditions.holidayActive = (uint holiday) => calendar.gameEvents.holidayActive(holiday);
        calendar.updateGameEvents(clock(), Yes.ignoreThrottle); // before any cell loads, so its spawns follow the events now
        services.provide!ChannelsHost((const(ubyte)[] state) => ChannelsHost(new ChannelService(this, cluster_, client,
            ChannelSettings(config.allowTwoSideInteractionChannel, config.classicChanges.servicesChannel), state)));
        services.provide!InvasionHost(&invasionHere.newInvasionHost);
        services.listen!(InvasionHost, InvasionState)(&invasionHere.invasionHeard);
        services.provide!WeatherHost((const(ubyte)[] state) => WeatherHost(this, state, uniform!uint(spawnRandom)));
        weather = ZoneWeather(this);
        services.listen!(WeatherHost, WeatherNotice)(&weather.heard);
        services.provide!WarEffortHost(&warEffortHere.newWarEffortHost);
        services.checkpoint = (ServiceKind kind, const(ubyte)[] saved) {
            if (kind == ServiceKind.warEffort) warEffortHere.checkpoint(saved);
        };
        services.recover = (ServiceKind kind) => kind == ServiceKind.warEffort ? warEffortHere.recovered() : null;
        services.listen!(WarEffortHost, WarEffort)(&warEffortHere.warEffortHeard); // before it starts: it tells as it does
        calendar.followSunsReach(services, this); // its service provided, its news heard
        worldPvp = new WorldPvpFollower(this, services_);
        services.provide!WorldPvpHost(&worldPvp.newHost);
        services.listen!(WorldPvpHost, WorldPvp)(&worldPvp.heard);
        startAllServices();
    }

    /// The battleground copies this node runs.
    Battlegrounds battlegrounds;
    import dmangos.world.cluster.battlegroup : Battlegroup, battlegroupInstance, realmPlayerGuid;
    Battlegroup battlegroup;
    string realmDisplayName;

    ulong playerGuid(uint local) const
    {
        return realmPlayerGuid(config.battlegroup.length ? config.realmId : 0, local);
    }

    // -----------------------------------------------------------------------
    // Spawns in dungeon copies, and when one may come back (a boss dead, a reroll); mail templates
    // -----------------------------------------------------------------------

    /// The spawn of creature spawn guid `guid`; null if unknown.
    const(CreatureSpawn)* creatureSpawnOf(uint guid)
    {
        return spawns.creatureSpawnOf(guid);
    }

    /// A dead creature of dungeon copy `m` (its corpse `corpse`, or none: gone already) is back
    /// now, as a linked boss's wipe brings its adds back; the copy's script hears of it as of any creature.
    void respawnInCopy(Map m, const(CreatureSpawn)* spawn, Creature corpse)
    {
        if (corpse !is null && m.findObject(corpse.guid) is corpse)
            m.corpseExpired(corpse);
        if (auto state = m.instanceId in dungeons.instances)
        {
            state.trashRespawns.remove(spawn.guid);
            if (state.dead.remove(spawn.guid))
                database.deleteInstanceRespawn(spawn.guid, m.instanceId);
        }
        if (m.findObject(makeGuid(HighGuid.unit, spawn.entry, spawn.guid)) !is null)
            return;
        auto back = creatureFactory.make(spawn, 0, m.difficulty);
        if (back is null)
            return;
        back.instanceId = m.instanceId;
        m.addObject(back);
        links.queueLinked(m.id, m.instanceId, back);
        if (auto script = m.instanceId in instanceScripts)
            script.raise(CreatureLoaded(EntityRef(back.guid)));
    }

    /// Spawn `guid`, dead and waiting, is due now.
    void respawnSpawnNow(uint guid)
    {
        if (creaturePools.manages(guid))
        {
            if (creaturePools.waiting(guid))
                creaturePools.dead(guid, unixTime, earlier: true);
            return;
        }
        if (auto at = guid in deadCreatures.respawnAt)
            if (*at > unixTime)
            {
                *at = unixTime;
                database.saveCreatureRespawn(guid, unixTime);
            }
    }

    /**
     * In a dungeon copy, a slave that waits on its master: `cantSpawnIfBossDead` while its master
     * is dead, `cantSpawnIfBossAlive` while it lives.
     */
    bool cantSpawnWhileBossDead(const ref CreatureSpawn spawn, const(Dungeons.InstanceState)* state)
    {
        if (state is null)
            return false;
        const link = worldData.creatureLinks.linkOf(spawn.guid, spawn.entry, spawn.map);
        if (link is null || !(link.flags & (LinkFlag.cantSpawnIfBossDead | LinkFlag.cantSpawnIfBossAlive)))
            return false;
        uint master = link.masterGuid;
        if (!master)
        {
            float nearest = float.infinity;
            foreach (indices; worldData.creatureCells.get(spawn.map, null))
                foreach (index; indices)
                {
                    const ref candidate = worldData.creatureSpawns[index];
                    if (candidate.entry != link.masterEntry || candidate.guid == spawn.guid
                        || !inLinkRange(spawn.x, spawn.y, candidate.x, candidate.y, link.range))
                        continue;
                    const distance = (spawn.x - candidate.x) ^^ 2 + (spawn.y - candidate.y) ^^ 2;
                    if (distance < nearest || (distance == nearest && candidate.guid < master))
                    {
                        master = candidate.guid;
                        nearest = distance;
                    }
                }
        }
        if (!master)
            return false;
        const bossDead = master in state.dead;
        return ((link.flags & LinkFlag.cantSpawnIfBossDead) && bossDead)
            || ((link.flags & LinkFlag.cantSpawnIfBossAlive) && !bossDead);
    }

    /**
     * A pooled spawn's respawn time is up: its pool rolls again (CMaNGOS's `UpdatePool`). True if it comes back
     * itself; otherwise the member rolled in its place comes after a respawn time of its own (`respawnIn`, given
     * the member: saved as its respawn), and this one stays away.
     */
    bool rerolledBack(PoolMember.Kind kind, uint guid, scope void delegate(uint member) respawnIn)
    {
        if (worldData.pools is null || !worldData.pools.inPool(kind, guid))
            return true;
        const next = worldData.pools.reroll(kind, guid, spawnRandom);
        if (next == guid)
            return true;
        if (next)
            respawnIn(next);
        return false;
    }

    /**
     * A letter of `MailTemplate.dbc` from creature `sender` to character `guid` (a `game_event_mail`'s, a
     * `mail_level_reward`'s): its template's text and the first item its loot gives, `delay` seconds from now.
     */
    void templateLetter(uint mailTemplate, uint sender, uint guid, uint money = 0, uint delay = 0)
    {
        import dmangos.world.data.database : MailRecord;
        import dmangos.world.character.inventory : Item;
        import dmangos.world.character.loot : Loot;
        import dmangos.world.objects : HighGuid, makeGuid;

        enum ubyte mailCreature = 3;
        MailRecord mail;
        mail.messageType = mailCreature;
        mail.sender = sender;
        mail.receiver = guid;
        mail.templateId = mailTemplate;
        mail.money = money;
        if (const template_ = worldData.loot.mail[mailTemplate])
        {
            auto loot = new Loot(0, null);
            loot.fill(template_, worldData.loot, worldData.items, spawnRandom, (uint c) => true, null);
            foreach (lootItem; loot.items)
                if (auto proto = lootItem.itemId in worldData.items)
                {
                    enum maxItems = isTbc ? 12 : 1; // a letter's (2.4.3: twelve)
                    if (mail.items.length >= maxItems)
                        break;
                    auto item = new Item(nextItemGuid(), proto, playerGuid(guid));
                    item.count = lootItem.count ? lootItem.count : 1;
                    const record = item.record;
                    database.saveLooseItem(record, guid);
                    mail.items ~= MailItem(record.guid, record.entry);
                }
        }
        postOffice.postMail(mail, delay);
    }

    import dmangos.world.events.scourgelayout : InvasionLayout;

    // -----------------------------------------------------------------------
    // The conditions' world side (`dmangos.world.data.worldconditions`)
    // -----------------------------------------------------------------------

    /// The world's side of the conditions (`dmangos.world.data.worldconditions`).
    WorldConditions conditions;

    package(dmangos.world) bool mapConditionMet(Map where, uint id) { return conditions.mapConditionMet(where, id); } ///
    int conditionMapWorldState(Map where, uint id) { return conditions.mapWorldState(where, id); } ///
    bool worldStateExpressionMet(Map map, uint expression) { return conditions.worldStateExpressionMet(map, expression); } ///
    bool conditionEncounterCompleted(Map where, uint id) { return conditions.encounterCompleted(where, id); } ///
    bool conditionWorldScript(uint id, uint expected) { return conditions.worldScript(id, expected); } ///

    // -----------------------------------------------------------------------
    // World PvP (`dmangos.world.events.worldpvp`), the battleground queue, and the services characters use:
    // channels, the GM log, creation and deletion settings
    // -----------------------------------------------------------------------

    /// World PvP as this node follows it: the state it last heard, and what it does with it.
    WorldPvpFollower worldPvp;

    /// The shrines world PvP brings and takes away: the spawns of loaded cells made to agree with it.
    void worldPvpSpawnsChanged()
    {
        calendar.gameEventSpawnsChanged();
    }

    /// The battleground queues, as the service on this node runs them (docs/SERVICES.md).
    package(dmangos.world) BattlegroundQueue newBattlegroundQueue()
    {
        import dmangos.cluster.ownership : IdKind;

        auto q = new BattlegroundQueue;
        foreach (type, t; worldData.battlegroundTemplates)
            q.templates[type] = t;
        q.clock = () => clock();
        q.newInstanceId = (out uint id) => takeId(IdKind.instance, id);
        q.deliver = &deliverQueuePacket;
        q.currentNode = &queuePlayerNode;
        q.forfeited = (const f) => publishForfeit(this, f);
        return q;
    }

    /// 2.4.3: a rated match's forfeit written to `realm`'s database (its team's).
    package(dmangos.world) static void publishForfeit(WorldContext realm,
        const ArenaForfeitRecord f)
    {
        import dmangos.log : warning;
        import dmangos.mysql : DatabaseException;

        if (realm is null)
            return;
        try
            realm.database.publishArenaForfeit(f);
        catch (DatabaseException error)
            warning!"arena: could not write player %s's forfeit of copy %s: %s"(f.player, f.match, error.msg);
    }

    package(dmangos.world) ushort queuePlayerNode(ulong guid)
    {
        if (onlinePlayer(guid) !is null)
            return nodeId;
        if (auto remote = remotePlayer(guid))
            return remote.node;
        return 0;
    }

    package(dmangos.world) void deliverQueuePacket(ulong guid, ushort node, Opcode opcode, const(ubyte)[] body_)
    {
        if (auto local = onlinePlayer(guid))
            return local.deliver(opcode, body_);
        if (cluster.deliverRemote is null) return;
        if (auto remote = remotePlayer(guid))
            node = remote.node;
        if (node && node != nodeId)
            cluster.deliverRemote(node, guid, cast(ushort) opcode, body_);
    }

    private void provideBattlegroundQueue()
    {
        services.provide!BattlegroundQueueHost((const(ubyte)[] state) =>
            BattlegroundQueueHost(battlegroup is null ? newBattlegroundQueue() : battlegroup.queue, state,
                battlegroup is null || battlegroup.context is this, this));
        static if (isTbc && !isWotlk)
            cluster_.arenaTeamQueued = &queryArenaTeamQueued;
    }

    /// Ask the queue host about a team in this realm's GUID space.
    private void queryArenaTeamQueued(uint team, void delegate(bool) reply)
    {
        import dmangos.world.instances.bgqueue : QueuedArenaTeam;

        services.call!(BattlegroundQueueHost.arenaTeamQueued)(QueuedArenaTeam(cast(uint)(playerGuid(1) >> 32), team),
            reply);
    }

    /// The battleground queue service, if it runs on this node (standalone it does).
    @property BattlegroundQueue battlegroundQueue()
    {
        if (auto host = services.local!BattlegroundQueueHost())
            return host.queue;
        return null;
    }

    /// A battleground copy closed: its map goes (its players have left it).
    void closeBattlegroundMap(uint instance)
    {
        dungeons.instances.remove(instance);
        dungeons.dropInstanceMap(instance);
    }

    /// The channels, if this node hosts them (standalone it does); null if another node does.
    @property ChannelService channelService()
    {
        if (auto host = services.local!ChannelsHost())
            return host.channels;
        return null;
    }

    /// A line in the GM command log (`gm_command_log`), with the time in front.
    void writeGmLog(string line)
    {
        import dmangos.log : warning;
        import std.datetime.systime : SysTime;
        import std.file : append;
        import std.format : format;

        const now = SysTime.fromUnixTime(unixTime);
        const stamped = format!"[%04d-%02d-%02d %02d:%02d:%02d] %s"(now.year, now.month, now.day, now.hour,
            now.minute, now.second, line);
        gmLogLines ~= stamped;
        if (config.gmCommandLog.length)
        {
            try
                append(config.gmCommandLog, stamped ~ "\n");
            catch (Exception e)
                warning!"cannot write the GM command log %s: %s"(config.gmCommandLog, e.msg);
        }
    }

    /// Character creation settings from the configuration.
    @property CreationSettings creationSettings() const
    {
        return CreationSettings.of(config);
    }

    /// Character deletion settings from the configuration.
    @property DeleteOptions deleteOptions() const
    {
        return DeleteOptions(config.charDeleteMethod, config.charDeleteMinLevel, config.mailDeliveryDelay);
    }

    // -----------------------------------------------------------------------
    // GM tickets (`gm_tickets`); the clock; the maps, made when first needed, and their terrain
    // -----------------------------------------------------------------------

    /// What the ticket system keeps beside the table (`dmangos.world.gm.ticketdesk`).
    TicketDesk tickets;

    /// Unix time, moving with `clock` (so tests that replace the clock move it too).
    long unixTime()
    {
        return startUnixTime + (clock() - startClock).total!"seconds";
    }

    /// When the server started, in Unix time.
    @property long startTime() const
    {
        return startUnixTime;
    }

    /// Milliseconds on the server's clock, as movement and create blocks carry them.
    uint serverTime()
    {
        return cast(uint)(clock() - MonoTime.init).total!"msecs";
    }

    /// The map `id`, created when its first player arrives.
    /// A map's ground, from `data_dir`'s `.map` files, loaded the first time it is asked for.
    Terrain terrain(uint mapId)
    {
        if (vmapModels is null)
        {
            const directory = buildPath(config.dataDir, "vmaps");
            vmapModels = new ModelCache(directory);
            gameObjectModels = GameObjectModels.load(directory, vmapModels);
        }
        return terrains.require(mapId, new Terrain(mapId, config.dataDir, clientData_, vmapModels, config.mmaps));
    }

    Map map(uint id)
    {
        if (auto found = id in maps)
            return *found;
        return maps[id] = makeMap(id, 0);
    }

    /// Map `id`'s instance `instance` (0: the map itself), created when its first player arrives.
    Map map(uint id, uint instance)
    {
        if (battlegroup !is null && battlegroup.context !is this && (instance & battlegroupInstance) && battlegroundOfMap(id))
            return battlegroup.context.map(id, instance);
        if (instance == 0)
            return map(id);
        if (auto found = instance in dungeons.instanceMaps)
            return *found;
        if (instance !in dungeons.instances)
            dungeons.instances[instance] = dungeons.InstanceState(id, 0, unixTime);
        auto created = dungeons.instanceMaps[instance] = makeMap(id, instance);
        created.difficulty = dungeons.instances[instance].difficulty;
        if (!dungeons.copyArriving)
        {
            deadCreatures.restoreInstanceCorpses(created);
            if (recovery.ownsDungeonFights(created))
                recovery.restoreDungeonFights(created, clean: false);
        }
        return created;
    }

    /// The map `who` is on.
    Map mapOf(const OnlinePlayer who)
    {
        return map(who.state.mapId, who.instanceId);
    }

    /// Spell `spell` teleports player `guid` to its `spell_target_position` (a creature's cast: a boss's room).
    void teleportBySpell(ulong guid, uint spell)
    {
        if (const to = spell in worldData.spellTargets)
            if (auto c = onlinePlayer(guid))
                c.spellTeleport(to.map, to.at);
    }

    /// What `Map`'s `playerSees` needs of the world: a group, a side, the viewer's corpse.
    private VisibilityFacts visibilityFacts(Map map_, ulong viewer, ulong seen, Position seenAt)
    {
        VisibilityFacts f;
        f.sameGroup = groups.sameGroup(viewer, seen);
        ubyte raceOf(ulong guid)
        {
            if (auto local = onlinePlayer(guid))
                return local.state.race;
            if (auto remote = remotePlayer(guid))
                return remote.entry.race;
            return 0;
        }
        const a = raceOf(viewer), b = raceOf(seen);
        f.cooperate = a && b && clientData_.teamForRace(a) == clientData_.teamForRace(b);
        // Stealth: whether the viewer detects the other (both players here; another node's are taken as seen).
        {
            auto watcher = onlinePlayer(viewer), hidden = onlinePlayer(seen);
            if (watcher !is null && hidden !is null && watcher.state !is null && hidden.state !is null)
            {
                import dmangos.world.combat : detects, maxPlayerStealthDetectRange, seesThrough;

                const watcherFighter = watcher.state.fighter, hiddenFighter = hidden.state.fighter;
                f.detected = (!hiddenFighter.stealthed || detects(watcherFighter, hiddenFighter, maxPlayerStealthDetectRange))
                    && seesThrough(watcherFighter, hiddenFighter);
                f.dueling = watcher.dueling.duelingWith(seen);
            }
        }
        if (auto local = onlinePlayer(viewer))
            if (const body_ = local.ownCorpse())
                if (body_.map == map_.id)
                    f.corpseDistance = (body_.at.distanceSq2d(seenAt)
                        + (body_.at.z - seenAt.z) ^^ 2) ^^ 0.5f;
        return f;
    }

    private Map makeMap(uint id, uint instance)
    {
        if (cluster.sharesCells)
            cluster.owns = (ulong cell) => cluster.ownsCell(id, cell) && !recovery.recoveryHolds(id, cell);
        else if (config.cluster.enabled)
            cluster.owns = (ulong cell) => !recovery.recoveryHolds(id, cell);
        MapObject[] delegate(uint, ulong) fill = &spawner.cell;
        if (instance)
            fill = (uint m, ulong cell) => dungeons.spawnCellIn(m, instance, cell);
        auto mapTerrain = terrain(id);
        auto created = new Map(id, MapSettings(config.visibilityDistance, config.visibilityRelocationLimit,
            config.gridCleanUpDelay * 1000, config.hardcore),
            &serverTime, fill, mapTerrain, cluster.owns, gameObjectModels is null ? null :
                new GameObjectCollision(gameObjectModels, clientData_, &fleet.transportNow));
        created.instanceId = instance;
        created.sharePhases(worldData.questSpawnPhases, worldData.spawnPhaseMasks);
        created.gameObjectTemplate = (uint entry) => entry in worldData.gameObjectTemplates;
        created.elevatorPath = &fleet.elevatorPathOf;
        created.elevatorClock = &fleet.transportNow;
        created.elevatorHomes = fleet.elevatorHomesFor(id);
        if (instance == 0) // a dungeon's copies are all on one node: nobody else needs replicas of them
            created.replicator = replicator;
        created.world = this; // what happens beyond the map is this world's, called from the map where it happens
        created.visibilityFacts = (ulong viewer, ulong seen, Position seenAt) => visibilityFacts(created, viewer,
            seen, seenAt);
        if (instance)
            if (const name = id in worldData.instanceScriptNames)
            {
                auto state = instance in dungeons.instances;
                auto script = InstanceScript.make(scripts, *name, instance, id, state is null ? null : state.data,
                    (string saved, bool checkpoint) {
                        const durable = checkpoint && config.cluster.enabled && dungeons.hostsDungeon(id) && canWrite();
                        // The gateway picks the recovery map from the saved character's position. The quest credit
                        // the script gave (Ysida saved, "Dead Man's Plea" done) is kept with the checkpoint that
                        // records it, or a crash would leave the encounter done and the credit lost for the lockout.
                        if (durable)
                            foreach (who; created.playersNow())
                                if (auto session = cast(Character) who)
                                {
                                    if (!session.savedUnread)
                                        session.quests.save();
                                    const progress = who.state.progress(session.secondsInWorld());
                                    database.saveProgress(progress);
                                }
                        if (auto st = instance in dungeons.instances)
                            st.data = saved;
                        database.saveInstanceData(instance, saved);
                        if (durable && settleWrites())
                        {
                            import dmangos.log : info;

                            info!"instance %s of map %s saved an encounter checkpoint"(instance, id);
                        }
                    }, (MigrantKind kind, uint guid) {
                        if (kind == MigrantKind.gameObject)
                        {
                            const spawn = gameObjectSpawnOf(guid);
                            return spawn is null || spawn.map != id ? EntityRef.init
                                : EntityRef(makeGuid(HighGuid.gameObject, spawn.entry, guid));
                        }
                        const spawn = creatureSpawnOf(guid);
                        return spawn is null || spawn.map != id || dungeons.deadInInstance(instance, guid) ? EntityRef.init
                            : EntityRef(makeGuid(HighGuid.unit, spawn.entry, guid));
                    }, (uint guid) => dungeons.deadInInstance(instance, guid));
                if (script !is null)
                {
                    wireMapScript(script, created);
                    script.bindPlayers = &dungeons.lockDungeonCopy;
                    script.captureSummon = (EntityRef ref_) {
                        auto object = created.findObject(ref_.guid);
                        if (auto creature = cast(Creature) object)
                        {
                            if (!creature.alive || creature.petOwner || creature.meleeController)
                                return Migrant.init;
                            auto migrant = migrants.saveMigratingObject(creature, No.departing);
                            migrant.home = cellKeyAt(creature.spawn.x, creature.spawn.y);
                            return migrant;
                        }
                        if (auto go = cast(GameObject) object)
                        {
                            const expires = dbScripts.scriptedGameObjects.get(GameObjectOnMap(created, go.guid), 0L);
                            auto migrant = migrants.saveMigratingObject(go, No.departing, expiresOverride: expires);
                            migrant.home = cellKeyAt(go.spawn.x, go.spawn.y);
                            return migrant;
                        }
                        return Migrant.init;
                    };
                    script.restoreSummon = (const ref Migrant migrant) {
                        import dmangos.log : warning;

                        try
                        {
                            auto object = migrants.restoreWorldMigrant(migrant, created);
                            if (object !is null && !config.cluster.enabled && migrant.spawn >= temporaryCounterStart)
                            {
                                import std.algorithm.comparison : max;

                                summonsMade = max(summonsMade, migrant.spawn - temporaryCounterStart);
                            }
                            return object;
                        }
                        catch (Exception error)
                        {
                            warning!"instance %s: could not restore encounter summon %s: %s"(instance,
                                migrant.spawn, error.msg);
                            return cast(MapObject) null;
                        }
                    };
                    script.captureScriptRuns = (const(uint)[] selected) {
                        ByteWriter work;
                        dbScripts.saveDungeonScriptRuns(id, work, departing: false, instance, selected);
                        return work.data;
                    };
                    script.restoreScriptRuns = (const(ubyte)[] saved) {
                        auto work = ByteReader(saved);
                        dbScripts.restoreDungeonScriptRuns(id, work, cold: true);
                    };
                    script.startDatabaseEvent = (uint event, EntityRef source, EntityRef target) {
                        startScript(imported!"dmangos.world.creatures.dbscripts".DbScriptType.event, event,
                            created, source.guid, target.guid);
                    };
                    script.entryKilled = &dungeons.entryKilledInInstance;
                    script.spawnKilled = (uint copy, ulong guid) => dungeons.deadInInstance(copy, cast(uint)(guid & 0xFF_FFFF));
                    script.respawnKilled = &dungeons.respawnKilledInCopy;
                    instanceScripts[instance] = script;
                    if (!dungeons.copyArriving) // a copy from another node brings its creatures: their fights go on
                        script.restored();
                }
            }
        if (instance == 0) // the continent's script (`world_template`)
            if (const name = id in worldData.worldScriptNames)
                if (auto script = InstanceScript.makeWorld(scripts, *name, id))
                {
                    wireMapScript(script, created);
                    worldScripts[id] = script;
                }
        if (instance == 0) // the ships on this map now
            foreach (ref ship; fleet.ships)
                if (ship.map == id)
                    created.addEverywhere(ship.object);
        return created;
    }

    private void wireMapScript(InstanceScript script, Map created)
    {
        script.attachTo(created, this, clientData_, &fleet.transportNow, &unixTime);
        script.spawnObjects = &spawnDungeonObjects;
        script.signalObject = &objectScripts.gameObjectSignalled;
        script.respawnObjectOf = &respawnObjectOfEntry;
        script.summonObjectAt = &summons.summonGameObjectAt;
    }
    // -----------------------------------------------------------------------
    // What a map tells its world of (`Map.world`): each called by the map where it happens.
    // -----------------------------------------------------------------------

    /// The group player `player` is in (0: none), for what a `PerViewer` shows it.
    uint groupIdOf(ulong player)
    {
        auto group = groups.of(player);
        return group is null ? 0 : group.id;
    }

    /**
     * Whether `object` keeps its cell of `map` loaded with nobody near: in a dungeon, a game object its script keeps
     * in its checkpoint, a creature called for good; outdoors on a clustered server, a quest's actor that lasts (a timed summon, one whose
     * faction a quest changed) or its game object.
     */
    bool keepsIdleObjectLoaded(Map map, MapObject object)
    {
        if (map.instanceId)
        {
            if (auto creature = cast(Creature) object)
                return creature.calledForGood;
            auto script = map.instanceId in instanceScripts;
            return script !is null && cast(GameObject) object !is null
                && script.keepsCheckpoint(EntityRef(object.guid));
        }
        if (!config.cluster.enabled || object.guid !in recovery.outdoorQuestActors)
            return false;
        if (auto creature = cast(Creature) object)
            return creature.alive && (creature.summon.timed || recovery.hasOutdoorFactionChange(creature));
        return (cast(GameObject) object) !is null;
    }

    /// A freshly spawned object became `map`'s own (loaded with its cell or put there by a script): a scripted game
    /// object's `Spawned` is raised in the world's phase.
    void objectArrived(Map map, MapObject object)
    {
        if (auto go = cast(GameObject) object)
            if (go.behaviour && scripts.handles!(Spawned)(go.behaviour))
                objectScripts.objectArrivals ~= objectScripts.GameObjectArrival(go, map);
    }

    /// An object left `map` for good (gone, or handed to another node) after its state was saved: what the world
    /// held of it goes.
    void objectLeft(Map map, MapObject object)
    {
        if (auto creature = cast(Creature) object)
            ownedSummonGone(map, creature);
        else if (auto trap = cast(GameObject) object)
            if (trap.type == GameObjectType.trap && trap.owner)
                if (auto session = onlinePlayer(trap.owner))
                    if (session.currentMap is map)
                        session.pets.checkpointSummons(Yes.immediate, trap.guid);
        objectGone(map, object);
    }

    /// A creature of `map` died of something no player is credited with: it dies, and its death is queued for the
    /// deaths phase.
    void creatureDies(Map map, Creature c)
    {
        links.linkedDeath(map, c); // its pack's part first, while it is still known
        c.die(map, unixTime);
        if (const checkpoint = c.guid in recovery.outdoorQuestActors)
            if (!checkpoint.player)
                recovery.discardQuestActor(c);
        ownedSummonGone(map, c);
        map.creatureDeaths.put(c);
        battlegroundCreatureKilled(map, c.template_.entry, 0);
    }

    /// A creature of `map` was hurt and lives: its fight is kept for a crash (a clustered server's).
    void checkpointCreatureFight(Map map, Creature creature)
    {
        if (!config.cluster.enabled)
            return;
        if (!map.instanceId)
            recovery.checkpointOutdoorFight(creature);
        else if (!battlegroundOfMap(map.id))
            recovery.checkpointDungeonFight(map, creature);
    }

    /// A quest's actor on `map` did something its script's state follows: kept for a crash (outdoors, clustered).
    void questActorChanged(Map map, Creature creature, ulong player, bool immediate)
    {
        if (!map.instanceId && config.cluster.enabled)
            recovery.checkpointQuestActor(map, creature, player, immediate);
    }

    /// Whether a creature of `map` may ask another node's creatures for help, and send its swings to a target there
    /// (the open world of a clustered server).
    bool lendsCreatures(const Map map) const
    {
        return !map.instanceId && cluster.sendCreatureLoan !is null;
    }

    bool swingsRemotely(const Map map) const /// ditto
    {
        return !map.instanceId && cluster.sendCreatureSwing !is null;
    }

    /// A creature of `map` reached a waypoint with a script: the script starts, the creature its source and target.
    void waypointScript(Map map, Creature creature, uint scriptId)
    {
        import dmangos.world.creatures.dbscripts : DbScriptType;

        startScript(DbScriptType.creatureMovement, scriptId, map, creature.guid, creature.guid);
    }

    /// A player was put on `map`: its dungeon's script hears of it, and the rolls under way on what lies there are
    /// the player's to join again.
    void playerAdded(Map map, Inhabitant who)
    {
        import dmangos.scripting.api : PlayerEntered;

        const instance = map.instanceId, id = map.id;
        if (!instance && !config.cluster.enabled)
            return;
        auto created = map;
        if (auto s = instance in instanceScripts)
            s.raise(PlayerEntered(EntityRef(who.state.guid)));
        if (const state = instance in dungeons.instances)
            if (state.corpses.length || state.chests.length)
                created.forEachObject((MapObject object) {
                    if (auto corpse = cast(Creature) object)
                        if (corpse.loot !is null && corpse.spawn.guid in state.corpses)
                            corpse.loot.resumeRollsFor(who.state.guid);
                    if (auto chest = cast(GameObject) object)
                        if (chest.loot !is null && chest.spawn.guid in state.chests)
                            chest.loot.resumeRollsFor(who.state.guid);
                });
        if (!instance)
        {
            foreach (ref corpse; deadCreatures.outdoorCorpses.byValue)
            {
                const spawn = recovery.outdoorCorpseSpawn(corpse);
                if (spawn.guid && spawn.map == id)
                    if (auto creature = created.creatureAt(loans.loanGuid(&spawn)))
                        if (creature.loot !is null)
                            creature.loot.resumeRollsFor(who.state.guid);
            }
            foreach (guid; objectRespawns.outdoorChests.byKey)
                if (const index = guid in gameObjectSpawnIndex)
                {
                    const spawn = &worldData.gameObjectSpawns[*index];
                    if (spawn.map == id)
                        if (auto chest = created.gameObjectAt(makeGuid(HighGuid.gameObject, spawn.entry, guid)))
                            if (chest.loot !is null)
                                chest.loot.resumeRollsFor(who.state.guid);
                }
        }
    }

    /// Per-viewer faction for an opposite-faction party member. The authoritative faction never changes.
    uint groupViewerFaction(ulong target, const ref UpdateValues fields, const PlayerState viewer) const
    {
        import dmangos.protocol.updatefields : UNIT_FIELD_BYTES_0, UNIT_FIELD_FACTIONTEMPLATE;

        if (!config.allowTwoSideInteractionGroup
            || clientData_.teamForRace(fields.getByte!UNIT_FIELD_BYTES_0(0)) == clientData_.teamForRace(viewer.data.race)
            || !groups.sameGroup(target, viewer.guid))
            return 0;
        return viewer.values.factionTemplate;
    }

    private auto battlegroundOf(Map map) // the battleground or arena it is a copy of; null if none
    {
        auto copy = map.instanceId ? battlegrounds.find(map.instanceId) : null;
        return copy !is null && copy.mapId == map.id ? copy : null;
    }

    bool battlegroundFeat(Map map, uint criterion, ulong player) => battlegroundOf(map) !is null
        && battlegroundOf(map).rules.achievementHolds(battlegroundOf(map), criterion, player);
    bool battlegroundPaused(Map map) => battlegroundOf(map) !is null && battlegroundOf(map).paused;

    /// Battleground objectives use the player credited with the killing blow, independently of the loot tap.
    package(dmangos.world) void battlegroundCreatureKilled(Map map, uint entry, ulong killer)
    {
        if (auto copy = battlegroundPaused(map) ? null : battlegroundOf(map))
            copy.rules.creatureKilled(copy, entry, killer);
    }

    /// The map `id` if it exists; null otherwise.
    Map existingMap(uint id)
    {
        return maps.get(id, null);
    }

    /// Map `id`'s instance `instance` if it exists (0: the map itself); null otherwise.
    Map existingMap(uint id, uint instance)
    {
        if (battlegroup !is null && battlegroup.context !is this && (instance & battlegroupInstance) && battlegroundOfMap(id))
            return battlegroup.context.existingMap(id, instance);
        return instance ? dungeons.instanceMaps.get(instance, null) : existingMap(id);
    }

    /// An object left its map for good (`objectLeft`): its script's state goes.
    package(dmangos.world) void objectGone(Map map, MapObject object)
    {
        if (auto creature = cast(Creature) object)
        {
            recovery.discardQuestActor(creature);
            creature.ai.releaseBehaviour();
        }
        else if (auto go = cast(GameObject) object)
        {
            const checkpoint = go.guid in recovery.outdoorQuestActors;
            if (checkpoint !is null && canWrite()
                && cluster.ownsCell(go.spawn.map, checkpoint.home))
            {
                recovery.outdoorQuestActors.remove(go.guid);
                if (go.type == GameObjectType.chest)
                {
                    objectRespawns.outdoorChests.remove(go.spawn.guid);
                    database.finishScriptedOutdoorChest(config.realmId, go.guid, go.spawn.guid);
                }
                else
                    database.deleteQuestActor(config.realmId, go.guid);
                settleWrites();
            }
            auto key = GameObjectOnMap(map, go.guid);
            objectScripts.tickingObjects.remove(key);
            dbScripts.scriptedGameObjects.remove(key);
            scripts.destroy(go.behaviour);
        }
    }

    private void ownedSummonGone(Map map, Creature creature)
    {
        const owner = creature.totemOwner ? creature.totemOwner : creature.guardianOwner;
        if (owner)
            if (auto session = onlinePlayer(owner))
                if (session.currentMap is map)
                    session.pets.checkpointSummons(Yes.immediate, creature.guid);
    }

    /// The script of dungeon copy `id`; null if it has none here.
    InstanceScript instanceScript(uint id) { return instanceScripts.get(id, null); }
    /// ditto, the script of continent `map` here (null if none).
    InstanceScript worldScript(uint map) { return worldScripts.get(map, null); }

    /// At start-up: which `ScriptName`s of the world database scripts serve, and which they do not.
    private void reportScripts()
    {
        import dmangos.log : info, warning;

        size_t served, unserved;
        bool[string] used;
        foreach (name; worldData.creatureScriptNames)
        {
            used["creature:" ~ name] = true;
            if (scripts.serves(ScriptKind.creature, name))
                ++served;
            else
                ++unserved;
        }
        foreach (name; worldData.instanceScriptNames)
        {
            used["instance:" ~ name] = true;
            if (scripts.serves(ScriptKind.instance, name))
                ++served;
            else
                ++unserved;
        }
        foreach (kind, names; [ScriptKind.gameObject: worldData.gameObjectScriptNames, ScriptKind.spell: worldData.spellScriptNames,
                ScriptKind.areaTrigger: worldData.areaTriggerScriptNames, ScriptKind.event: worldData.eventScriptNames,
                ScriptKind.item: worldData.itemScriptNames, ScriptKind.world: worldData.worldScriptNames])
        {
            import std.conv : to;

            bool[string] distinct;
            foreach (name; names)
                distinct[name] = true;
            foreach (name, _; distinct)
            {
                used[kind.to!string ~ ":" ~ name] = true;
                if (scripts.serves(kind, name))
                    ++served;
                else
                    ++unserved;
            }
        }
        info!"scripts: %s script names served, %s in the world database not (yet): those run as before"(served, unserved);
        info!"scripts: %s spells served by id (what CMaNGOS's core scripts by id)"(scripts.spellsServedById.length);
        import std.conv : to;

        foreach (name; scripts.spellsServedById) // its spells named in the code (`@spellIds`), no row needed
            used["spell:" ~ name] = true;
        foreach (k; [ScriptKind.creature, ScriptKind.instance, ScriptKind.gameObject, ScriptKind.spell,
                ScriptKind.areaTrigger, ScriptKind.event, ScriptKind.item, ScriptKind.world])
            foreach (name; scripts.names(k))
                if (k.to!string ~ ":" ~ name !in used)
                    warning!"scripts: no %s row names script %s"(k, name);
    }

    /// Instance `id`'s state, or null.
    const(Dungeons.InstanceState)* instanceState(uint id) const
    {
        return id in dungeons.instances;
    }

    /**
     * What NPC services see of a map object: a creature, or a stand-in for a replica of a
     * creature another node simulates; null for anything else.
     */
    Npc npcFor(MapObject object)
    {
        import dmangos.world.creatures.creature : NpcStandIn;
        import dmangos.world.cluster.replication : Replica;
        import dmangos.protocol.updatefields : OBJECT_FIELD_ENTRY, TypeId;

        if (auto creature = cast(Creature) object)
            return creature;
        auto replica = cast(Replica) object;
        if (replica is null || replica.fields.type != TypeId.unit)
            return null;
        const template_ = replica.fields[OBJECT_FIELD_ENTRY] in worldData.creatureTemplates;
        if (template_ is null)
            return null;
        if (auto standIn = replica.guid in standIns)
        {
            standIn.follow(replica);
            return *standIn;
        }
        return standIns[replica.guid] = new NpcStandIn(replica, template_);
    }

    private NpcStandIn[ulong] standIns; // by guid: the vendor stock they count lives on

    /// Every map that exists, instances included.
    Map[] allMaps()
    {
        return maps.values ~ dungeons.instanceMaps.values;
    }

    /// `IdCounters.take`: a block of ids for a cluster member, from this server's counters.
    uint take(IdKind kind, uint count)
    {
        uint takeFrom(ref uint counter)
        {
            const first = counter;
            counter += count;
            return first;
        }
        return takeFrom(counterOf(kind));
    }

    /**
     * Phase 7: this node has become the coordinator: ids come from its counters from now on, raised
     * to what the database holds (what the old coordinator and the members saved).
     */
    void takeOverIds()
    {
        idPool = null;
        const saved = database.highestGuids();
        raise(IdKind.character, saved.character);
        raise(IdKind.item, saved.item);
        raise(IdKind.mail, saved.mail);
        raise(IdKind.group, saved.group);
        raise(IdKind.instance, saved.instance);
        raise(IdKind.pet, saved.pet);
        if (groups.nextId < next.group)
            groups.nextId = next.group;
    }

    /// `IdCounters.raise`: a member holds ids up to `atLeast`; they are not handed out again.
    void raise(IdKind kind, uint atLeast)
    {
        import std.algorithm.comparison : max;

        counterOf(kind) = max(counterOf(kind), atLeast);
    }

    private ref uint counterOf(IdKind kind) return
    {
        final switch (kind)
        {
        case IdKind.character: return next.character;
        case IdKind.item: return next.item;
        case IdKind.mail: return next.mail;
        case IdKind.group: return groups.nextId; // the groups keep their own counter
        case IdKind.instance: return next.instance;
        case IdKind.pet: return next.pet;
        }
    }

    /// See `CreatureLore.changeEntry` (`CreatureFactory.changeEntry`).
    bool changeEntry(Creature creature, uint entry)
    {
        return creatureFactory.changeEntry(creature, entry);
    }

    /// See `MapWorld.spawnDataFor` (`CreatureFactory.spawnDataFor`).
    const(SpawnDataTemplate)* spawnDataFor(uint guid) const
    {
        return creatureFactory.spawnDataFor(guid);
    }

    /// The event whose `game_event_creature_data` spawn `guid` should be made with now (0: none).
    package(dmangos.world) ushort eventShapeOf(uint guid)
    {
        if (auto list = guid in worldData.eventCreatures)
            foreach (ref e; *list)
                if (calendar.gameEvents.isActive(e.event))
                    return e.event;
        return 0;
    }

    // -----------------------------------------------------------------------
    // What creatures' scripts need
    // -----------------------------------------------------------------------

    /// The spell; null if there is none.
    const(SpellInfo)* spellInfo(uint id)
    {
        return worldData.spells.spell(id);
    }

    /// The client's tables. `editClientData` gives them to change (a test's own DBC rows); the game only reads them.
    @property const(ClientData) clientData() const { return clientData_; }
    @property ClientData editClientData() { return clientData_; } /// ditto

    /// A `broadcast_text`; null if there is none.
    const(BroadcastText)* broadcastText(uint id)
    {
        return id in worldData.npcs.broadcastTexts;
    }

    /// `ListenRange.Say`, `.Yell`, `.TextEmote` in yards.
    float listenRange(ChatType type)
    {
        switch (type)
        {
        case ChatType.CHAT_MSG_MONSTER_YELL:
            return config.listenRangeYell;
        case ChatType.CHAT_MSG_MONSTER_EMOTE:
            return config.listenRangeTextEmote;
        default:
            return config.listenRangeSay;
        }
    }

    // -----------------------------------------------------------------------
    // The spawns' indexes; players entering and leaving the world, and who is online (across the cluster)
    // -----------------------------------------------------------------------

    /// Where each spawn is in the world data (`dmangos.world.objects.spawnindex`).
    SpawnIndex spawns;
    @property ref size_t[uint] spawnIndex() { return spawns.creatures; } /// See `SpawnIndex`.
    @property ref size_t[uint] gameObjectSpawnIndex() { return spawns.gameObjects; } /// ditto
    private uint initialCreatureSpawn, initialGameObjectSpawn;

    /// Saved GM additions can predate a takeover without appearing in the old owner's bundle.
    package(dmangos.world) void discoverSavedSpawns(const(Region)[] gained)
    {
        import dmangos.log : warning;
        import dmangos.mysql : DatabaseException;
        import std.algorithm.iteration : filter;
        import std.algorithm.searching : any;

        auto world = gained.filter!(r => !r.creature.spawn && clientData_.maps.lookup(r.map) !is null);
        if (world.empty)
            return;
        indexSpawns();
        bool gainedHome(uint mapId, float x, float y, float z, float facing)
        {
            if (!clientData_.isValidMapCoord(mapId, x, y, z, facing))
                return false;
            const key = cellKeyAt(x, y);
            return world.any!(r => r.map == mapId && r.rect.containsKey(key));
        }
        try
        {
            // Keep the snapshot bounds fixed. Concurrent inserts can become visible out of ID order.
            foreach (ref saved; database.savedCreatureSpawnsAfter(initialCreatureSpawn))
                if (saved.guid < temporaryCounterStart && saved.guid !in spawnIndex && saved.entry in worldData.creatureTemplates
                    && gainedHome(saved.map, saved.x, saved.y, saved.z, saved.orientation))
                    spawnEditor.registerCreatureSpawn(saved);
            foreach (ref saved; database.savedGameObjectSpawnsAfter(initialGameObjectSpawn))
            {
                if (saved.guid >= temporaryCounterStart || saved.guid in gameObjectSpawnIndex
                    || !gainedHome(saved.map, saved.x, saved.y, saved.z, saved.orientation))
                    continue;
                const template_ = saved.entry in worldData.gameObjectTemplates;
                if (template_ is null || template_.type == GameObjectType.moTransport)
                    continue;
                spawnEditor.registerGameObjectSpawn(saved);
                if (template_.type == GameObjectType.transport)
                {
                    fleet.longElevatorHomes.remove(saved.map);
                    if (auto map_ = saved.map in maps)
                        (*map_).elevatorHomes = fleet.elevatorHomesFor(saved.map);
                }
            }
        }
        catch (DatabaseException error)
            warning!"could not discover newly saved spawns for gained regions: %s"(error.msg);
    }

    void indexSpawns() { spawns.index(); } /// See `SpawnIndex`.
    const(GameObjectSpawn)* gameObjectSpawnOf(uint guid) { return spawns.gameObjectSpawnOf(guid); } /// ditto

    /// Puts a player in the world: on its map and in the lists of who is online.
    void enterWorld(Character who, bool shipsShown = false)
    in (who.state.guid !in online, "a character is in the world once")
    {
        import dmangos.world.data.worlddata : toLowerName;

        online[who.state.guid] = who;
        onlineByName[toLowerName(who.state.name)] = who;
        mapOf(who).add(who, shipsShown);
        if (cluster.announcePresence !is null)
            cluster.announcePresence(who, true);
    }

    /// A player in the world was renamed (`.character rename`): it is found by its new name.
    void renamed(Character who, string oldName)
    {
        import dmangos.world.data.worlddata : toLowerName;

        onlineByName.remove(toLowerName(oldName));
        onlineByName[toLowerName(who.state.name)] = who;
    }

    /// Takes a player out of the world.
    void leaveWorld(Character who, Map from = null)
    {
        import dmangos.world.data.worlddata : toLowerName;

        if (who.state.guid !in online)
            return;
        // `from`: the map it was on, when its saved place is elsewhere already (a ghost saved at its graveyard).
        auto current = from !is null ? from : mapOf(who);
        if (current.find(who.state.guid) !is null)
            current.remove(who);
        online.remove(who.state.guid);
        onlineByName.remove(toLowerName(who.state.name));
        if (cluster.announcePresence !is null)
            cluster.announcePresence(who, false);
    }

    /// The player in the world with this guid, or null.
    Character onlinePlayer(ulong guid)
    {
        return online.get(guid, null);
    }

    /// The player in the world with this name (any case), or null.
    Character onlinePlayer(string name)
    {
        import dmangos.world.data.worlddata : toLowerName;

        return onlineByName.get(toLowerName(name), null);
    }

    /// Every player in the world.
    Character[] onlinePlayers()
    {
        return online.values;
    }

    /**
     * A packet for every player in the world, on every node; with
     * `staffOnly`, only for staff announcement recipients.
     */
    void toEveryone(const Packet packet, bool staffOnly = 0)
    {
        toEveryone(packet.opcode, packet.body_, staffOnly);
    }

    /// ditto
    void toEveryone(Opcode opcode, const(ubyte)[] body_, bool staffOnly = 0)
    {
        deliverToOwn(opcode, body_, staffOnly);
        if (cluster.toEveryoneElsewhere !is null)
            cluster.toEveryoneElsewhere(cast(ushort) opcode, staffOnly, body_);
    }

    /// `toEveryone`, for this node's players only.
    void deliverToOwn(Opcode opcode, const(ubyte)[] body_, bool staffOnly = 0)
    {
        foreach (other; online)
            if (!staffOnly || other.allowsStaff("staff.announce"))
                other.deliver(opcode, body_);
    }

    // -----------------------------------------------------------------------
    // Summons, temporary creatures and bones; what a creature noticed
    // -----------------------------------------------------------------------

    package(dmangos.world) uint summonsMade; // standalone counters
    private ulong nextClusterTemporary, clusterTemporaryEnd; // reserved by the realm database

    /// Bones lying on a map here, with when they go (`bonesLifetime` after they were left).
    private struct LyingBones
    {
        uint map, instance;
        ulong guid;
        long goesAt;
    }

    private LyingBones[] bones_;

    /// `bones` were left on `where`: they go in an hour (`removeExpiredBones`).
    package(dmangos.world) void bonesLeft(Map where, Corpse bones)
    {
        import dmangos.world.character.corpse : bonesLifetime;

        bones_ ~= LyingBones(where.id, bones.instanceId, bones.guid, unixTime + bonesLifetime);
    }

    /// Takes away the bones whose hour is up (they lie in time order).
    private void removeExpiredBones()
    {
        size_t gone;
        while (gone < bones_.length && bones_[gone].goesAt <= unixTime)
        {
            if (auto there = existingMap(bones_[gone].map, bones_[gone].instance))
                there.removeObject(bones_[gone].guid);
            ++gone;
        }
        if (gone)
            bones_ = bones_[gone .. $].dup;
    }

    /// A GUID counter for a temporary object (a summon, a fishing bobber).
    uint nextTemporaryCounter()
    {
        if (!config.cluster.enabled)
            return temporaryCounterStart + (++summonsMade & 0xFFFF);
        enum uint block = 1024, count = 0x100_0000 - temporaryCounterStart;
        if (nextClusterTemporary == clusterTemporaryEnd)
        {
            import dmangos.mysql : DatabaseException;

            const first = database.reserveTemporaryCounters(config.realmId, block);
            if (first.isNull)
                throw new DatabaseException("temporary object ID reservation was fenced");
            nextClusterTemporary = first.get;
            clusterTemporaryEnd = nextClusterTemporary + block;
        }
        return temporaryCounterStart + cast(uint)(nextClusterTemporary++ % count);
    }

    /// Summoned creatures and pets' creatures (`dmangos.world.spells.summons`).
    Summons summons;

    Creature summonCreature(Map map, uint entry, Position at, TempSpawnType type, uint durationMs, ulong summoner,
        uint phases = 0)
    {
        return summons.summonCreature(map, entry, at, type, durationMs, summoner, phases);
    }

    /// See `Summons.makePetCreature`.
    Creature makePetCreature(Map map, uint entry, uint number, Position at, uint handedOffCounter = 0)
    {
        return summons.makePetCreature(map, entry, number, at, handedOffCounter);
    }

    /// See `Summons.summon`.
    Creature summon(Map map, uint entry, Position at, uint type, uint durationMs, ulong summoner, uint phases = 0)
    {
        return summons.summon(map, entry, at, type, durationMs, summoner, phases);
    }

    /// Whether two players are in one group.
    bool sameGroup(ulong a, ulong b)
    {
        return groups.sameGroup(a, b);
    }

    /// See `Summons.summonSpot`.
    bool summonSpot(uint id, out Position at, out uint seconds)
    {
        return summons.summonSpot(id, at, seconds);
    }

    private NoticeThrottle noticedLately; // a player moved for a creature: not again for a while

    /**
     * A player comes into sight of another node's creature (CLUSTER.md): if it would attack the
     * player on sight (an aggressive enemy, the player within its aggro radius and in sight), the
     * player moves to the creature's node, where the creature decides for itself. A player is moved
     * for the same creature once in 30 seconds, so one that does not attack after all is not
     * followed back and forth.
     */
    void replicaNoticing(Inhabitant who, Replica replica)
    {
        import dmangos.world.combat : levelFor;
        import dmangos.world.creatures.ai : isNeutralToAll;
        import dmangos.world.core.defines : UnitFlags;
        import dmangos.world.session.inworld : ArrivalAction;
        import dmangos.world.combat.relations : canAttack, isEnemy, Relating;
        import dmangos.protocol.updatefields;

        auto session = cast(Character) who;
        if (session is null || replica.owner == nodeId)
            return;
        const values = &replica.fields();
        const template_ = values.get!OBJECT_FIELD_ENTRY in worldData.creatureTemplates;
        if (template_ is null || template_.detection == 0)
            return;
        const faction = clientData_.factionTemplates.lookup(values.factionTemplate);
        if (faction is null || isNeutralToAll(*faction))
            return;
        const flags = values.unitFlags;
        if (flags & (UnitFlags.spawning | UnitFlags.uninteractible))
            return;
        const self = Relating.nonPlayer(flags, faction), other = session.relating;
        if (!canAttack(self, other, clientData_) || !isEnemy(self, other, clientData_) || !session.state.alive
            || session.untouchable)
            return;
        // The creature's aggro radius against the player (as `CreatureAI.attackDistance`).
        const at = session.state.position, from = replica.position;
        int levelDiff = int(session.fighter.level) - int(values.level);
        if (levelDiff < -25)
            levelDiff = -25;
        float radius = template_.detection - levelDiff;
        if (radius < 5)
            radius = 5;
        if (at.distanceSq(from) > radius * radius)
            return;
        auto map_ = existingMap(session.state.mapId);
        if (map_ is null || !map_.inLineOfSight(from, at))
            return;
        if (!noticedLately.mayAct(session.state.guid, replica.guid, MonoTime.currTime))
            return;
        ArrivalAction action;
        action.noticedBy = replica.guid;
        session.actAtReplica(replica.guid, action);
    }

    // -----------------------------------------------------------------------
    // Traps; scripts' texts, the script runtime and its lookups; signals to creatures
    // -----------------------------------------------------------------------

    /// The traps players step near (`dmangos.world.objects.traps`).
    Traps traps;

    void trapSprung(Map map, Inhabitant who, GameObject trap) { traps.sprung(map, who, trap); } /// See `Traps`.
    package(dmangos.world) Character trapTarget(GameObject trap, Inhabitant who) { return traps.target(trap, who); } /// ditto
    package(dmangos.world) bool gameObjectTrapDisarmed(GameObject go, Map map, ulong player) /// ditto
    {
        return traps.disarmed(go, map, player);
    }

    /// A `script_texts` row, else a `broadcast_text` one (positive); null if there is none. Its sound (0: none).
    const(BroadcastText)* scriptText(int entry)
    {
        return entry > 0 && entry !in worldData.scriptTexts ? broadcastText(entry) : entry in worldData.scriptTexts;
    }

    /// ditto
    uint scriptTextSound(int entry)
    {
        return worldData.scriptTextSounds.get(entry, 0);
    }

    /// What a creature holding item `entry` shows (nothing for 0 or an unknown item).
    VirtualItem virtualItem(uint entry)
    {
        return virtualItemOf(entry, worldData.items, clientData_);
    }

    /// The server's scripts, and the script of spell `id` (no handle if none serves it).
    @property ScriptRuntime scriptRuntime()
    {
        return scripts;
    }

    /// The scripts of spells, area triggers, scripted events and items (`dmangos.world.data.scriptlookup`).
    ScriptLookup scriptLookup;

    ScriptHandle spellScript(uint id) { return scriptLookup.spellScript(id); } /// See `ScriptLookup`.
    ScriptHandle areaTriggerScript(uint id) { return scriptLookup.areaTriggerScript(id); } /// ditto
    ScriptHandle eventScript(uint id) { return scriptLookup.eventScript(id); } /// ditto
    ScriptHandle itemScript(uint entry) { return scriptLookup.itemScript(entry); } /// ditto

    /**
     * A `Signal` for creature `to` on `map`: its script here, or
     * (a replica here: another node simulates it) a `ScriptSignal` to that node.
     */
    ActionResult signalCreature(Map map, EntityRef from, EntityRef to, uint id, int value)
    {
        import dmangos.scripting.api : ActionResult;
        import dmangos.world.cluster.replication : Replica;

        if (map is null)
            return ActionResult.notHere;
        if (auto creature = map.creatureAt(to.guid))
        {
            creature.ai.signalled(from, id, value);
            return ActionResult.ok;
        }
        auto replica = cast(Replica) map.findObject(to.guid);
        if (replica is null || cluster.signalElsewhere is null)
            return objectScripts.signalObject(map, from, to, id, value);
        ScriptSignal m;
        m.to = to.guid;
        m.from = from.guid;
        m.map = map.id;
        m.instance = map.instanceId;
        m.id = id;
        m.value = value;
        m.origin = nodeId;
        m.sequence = ++signalSequence;
        cluster.signalElsewhere(replica.owner, m);
        return ActionResult.ok;
    }

    // -----------------------------------------------------------------------
    // Guilds and arena teams across the node; script signals, and what creatures' scripts ask of the world
    // -----------------------------------------------------------------------

    import dmangos.world.social.guildmutation : GuildWriter;

    /// On a cluster member, guild changes made one at a time across the cluster (`GuildWriter`).
    GuildWriter guildWriter;
    /// 2.4.3: rated arena results applied to this realm's teams.
    ArenaResults arenaResults;

    /// A guild's packet for its members online here whose rank has `right` (0: all).
    void guildToMembersHere(uint guild, Opcode opcode, const(ubyte)[] body_, uint right)
    {
        auto g = guilds.find(guild);
        Character[] recipients;
        foreach (session; onlinePlayers)
            if (session.state !is null)
            {
                const low = cast(uint) session.state.guid;
                auto m = g is null ? null : g.member(low);
                if (m is null && opcode != Opcode.SMSG_GUILD_EVENT)
                    continue;
                if (m is null && guilds.of(low) !is null)
                    continue;
                if (m is null && session.guildOfField != guild)
                    continue; // a disbanded guild's last word: to those who were in it
                if (right && m !is null && !g.hasRight(m.rank, cast(GuildRight) right))
                    continue;
                if (guildWriter.active)
                    recipients ~= session;
                else
                    session.deliver(opcode, body_);
            }
        if (recipients.length)
            guildWriter.after({
                foreach (session; recipients)
                    session.deliver(opcode, body_);
            });
    }

    /// The guild fields of every player here, from their guilds now.
    void guildFieldsHere()
    {
        foreach (session; onlinePlayers)
            if (session.state !is null)
                session.guild.refreshGuildFields();
    }

    /// Another node changed guild `id`: read again (gone if it is gone), its members' fields here updated.
    void guildReloaded(uint id, bool arenaTeam = false)
    {
        if (arenaTeam)
            return arenaTeamReloaded(id);
        auto record = database.loadGuild(id);
        guilds.replace(id, record.isNull ? null : new Guild(record.get));
        guildFieldsHere();
    }

    /// 2.4.3: another node changed arena team `id`: read again (gone if it is gone), its members' fields here updated.
    private void arenaTeamReloaded(uint id)
    {
        import dmangos.world.social.arenateam : ArenaTeam;

        auto record = database.loadArenaTeam(id);
        guilds.arenaTeams.replace(id, record.isNull ? null : new ArenaTeam(record.get));
        guildFieldsHere();
    }

    /// An invitation from another node for a player here.
    void guildInvitationArrived(ulong target, uint guild, ulong inviter, string inviterName, string guildName,
        bool arenaTeam = false)
    {
        if (auto session = onlinePlayer(target))
            if (session.state !is null)
            {
                if (arenaTeam)
                    session.arenaTeams.invite(guild, inviter, inviterName, guildName);
                else
                    session.guild.invite(guild, inviter, inviterName, guildName);
            }
    }

    private ulong signalSequence; // set at start-up above anything an earlier run of this node sent
    private SignalsSeen[ushort] signalsSeen; // node -> the sequences applied from it

    /// A script's signal from another node (`ScriptSignal`): applied once (a resent one is dropped),
    /// passed on if its creature has moved on again.
    void scriptSignalArrived(const ref ScriptSignal m)
    {
        import dmangos.scripting.api : EntityRef;
        import dmangos.world.cluster.replication : Replica;

        if (!signalsSeen.require(m.origin, SignalsSeen.init).first(m.sequence))
            return;
        auto map = existingMap(m.map, m.instance);
        if (map is null)
            return;
        if (auto creature = map.creatureAt(m.to))
            return creature.ai.signalled(EntityRef(m.from), m.id, m.value);
        if (auto replica = cast(Replica) map.findObject(m.to))
            if (m.hops < 3 && cluster.signalElsewhere !is null && replica.owner != nodeId)
            {
                ScriptSignal next = m;
                ++next.hops;
                cluster.signalElsewhere(replica.owner, next);
            }
    }

    /// The escort path (`script_waypoint`) of creature `entry`; empty if it has none.
    const(Waypoint)[] escortPath(uint entry)
    {
        return worldData.escortPaths.get(entry, null);
    }

    /// Spell list `id`'s spells (`creature_spell_list`); empty if none.
    const(SpellListEntry)[] spellList(uint id)
    {
        return worldData.creatureSpellLists.get(id, null);
    }

    /// A model of creature `entry` (its template's first); 0 if none.
    uint displayOf(uint entry)
    {
        if (const t = entry in worldData.creatureTemplates)
            foreach (model; t.modelIds)
                if (model)
                    return model;
        return 0;
    }

    /// The game object of the first spawn of `entry` on `map` (one not there by default) put
    /// in the world for `seconds` (0: for good); false if the map has no spawn of it.
    private bool respawnObjectOfEntry(Map map, uint entry, uint seconds)
    {
        foreach (ref spawn; worldData.gameObjectSpawns)
            if (spawn.entry == entry && spawn.map == map.id)
            {
                dbScripts.scriptSpawnGameObject(map, spawn.guid, null, seconds);
                return true;
            }
        return false;
    }

    /// See `Summons.summonWildGameObject`.
    GameObject summonWildGameObject(Map map, uint entry, Position at, uint seconds)
    {
        return summons.summonWildGameObject(map, entry, at, seconds);
    }

    /// See `Summons.summonCreatureTrap`.
    GameObject summonCreatureTrap(Map map, Creature owner, uint entry, Position at, uint seconds)
    {
        return summons.summonCreatureTrap(map, owner, entry, at, seconds);
    }

    /// The answer of dungeon copy `instance`'s script to question `id` from `from` (0: none).
    int askDungeon(uint instance, EntityRef from, uint id) { return answerOf(instance in instanceScripts, from, id); }
    /// ditto, of continent `map`'s script (0: none here).
    int askWorld(uint map, EntityRef from, uint id) { return answerOf(map in worldScripts, from, id); }
    private static int answerOf(InstanceScript* script, EntityRef from, uint id)
    {
        return script is null ? 0 : (*script).ask(from, id);
    }

    /// `creature`, not fighting, goes back to its spawn point and then moves as it does by itself.
    void sendCreatureHome(Map map, Creature c)
    {
        import dmangos.vmap.math : Vector3;
        import dmangos.world.creatures.motion : PointMovement, selectMovement;

        // Back to its spawn point, walking, and then as it moves by itself (`MoveTargetedHome`).
        const home = c.spawn;
        c.generator = new PointMovement(Vector3(home.x, home.y, home.z), home.orientation, walk: true,
            selectMovement(c, worldData.waypoints));
        c.generator.initialize(c, map);
        map.wake(c.guid);
    }

    /// A `Signal` for the script of continent `map` (nothing if it has none here).
    void signalWorld(uint map, EntityRef from, uint id, int value)
    {
        import dmangos.scripting.api : Signal;

        if (auto script = map in worldScripts)
            script.raise(Signal(from, id, value));
    }

    /// A `Signal` from `from` for the script of the continent `map` is (nothing in a dungeon, or without one).
    void signalWorldMap(Map map, EntityRef from, uint id, int value)
    {
        if (map !is null)
            if (map.instanceId == 0)
                signalWorld(map.id, from, id, value);
    }

    /// The creature entries `spell_script_target` gives spell `spell` (type 1); empty if none.
    const(uint)[] spellScriptTargets(uint spell, size_t effect = size_t.max)
    {
        const entries = worldData.spellScriptTargets.get(spell, null);
        if (effect >= 3 || spell !in worldData.spellScriptTargetMasks)
            return entries;
        uint[] allowed;
        foreach (entry; entries)
            if (!(scriptTargetExclusions(spell, entry) & (1u << effect)))
                allowed ~= entry;
        return allowed;
    }

    uint scriptTargetExclusions(uint spell, uint entry) const
    {
        if (const mask = spell in worldData.spellScriptTargetMasks)
            return (*mask).get(entry, 0);
        return 0;
    }

    /// Whether the player `player` (a pet's owner for a pet) meets condition `id` (`conditions`); false if the
    /// player is not online here.
    bool conditionMet(uint id, ulong player)
    {
        auto c = onlinePlayer(player);
        if (c is null || c.state is null)
            return false;
        return c.npcs.conditionMet(id);
    }

    /// The zone and area at `at` on map `map`; zeros where the terrain is not known.
    uint[2] zoneAndAreaAt(uint map, Position at)
    {
        auto t = terrain(map);
        return t is null || !t.knows(at.x, at.y) ? [0u, 0u] : t.zoneAndArea(at.x, at.y, at.z);
    }

    /// A creature's base damage at `level` for its class (`creature_template_classlevelstats`); 0 if none.
    float creatureBaseDamage(uint level, uint unitClass)
    {
        import dmangos.world.creatures.creature : classStatsKey;

        const stats = classStatsKey(level, unitClass) in worldData.creatureClassStats;
        return stats is null ? 0 : stats.baseDamage;
    }

    /// The waypoint path a creature of `entry` (spawn `guid`) walks by default; none if it has none.
    const(imported!"dmangos.world.creatures.motion".WaypointNode)[] creaturePath(uint entry, uint guid, uint pathId = 0)
    {
        return worldData.waypoints is null ? null : worldData.waypoints.pathFor(entry, guid, pathId, fromTable: false);
    }

    /// `defender`'s zone is under attack by `attacker` (a player, or a pet): the players of the other side
    /// on this node are told (`SMSG_ZONE_UNDER_ATTACK`; the client writes it in its defense channel).
    void zoneUnderAttack(Map map, Creature defender, ulong attacker)
    {
        import dmangos.bytes : ByteWriter;
        import dmangos.world.combat.unit : UnitKind;

        if (map is null)
            return;
        auto unit = map.unit(attacker);
        Character session;
        if (unit.kind == UnitKind.player)
            session = unit.session;
        else if (unit.kind == UnitKind.creature && unit.creature.petOwner)
            session = onlinePlayer(unit.creature.petOwner);
        if (session is null || session.state is null)
            return;
        auto t = terrain(map.id);
        const p = defender.position;
        if (t is null || !t.knows(p.x, p.y))
            return;
        const zone = t.zoneAndArea(p.x, p.y, p.z)[0];
        const enemies = clientData_.teamForRace(session.state.race);
        const attacked = imported!"dmangos.protocol.battleground".zoneUnderAttack(zone);
        foreach (other; online)
            if (auto c = cast(Character) other)
                if (c.state !is null && clientData_.teamForRace(c.state.race) != enemies)
                    c.deliver(attacked);
    }

    /// A `Signal` for the script of dungeon copy `instance` (nothing if it has none).
    void signalDungeon(uint instance, EntityRef from, uint id, int value)
    {
        import dmangos.scripting.api : Signal;

        if (auto script = instance in instanceScripts)
            script.raise(Signal(from, id, value));
    }

    /// A creature of dungeon copy `instance` began fighting `enemy`, or (no enemy) gave its fight up:
    /// the copy's script hears of it (`CreatureEngaged`, `CreatureEvaded`).
    void dungeonFight(uint instance, EntityRef creature, EntityRef enemy)
    {
        import dmangos.scripting.api : CreatureEngaged, CreatureEvaded;

        if (auto script = instance in instanceScripts)
        {
            if (enemy)
                script.raise(CreatureEngaged(creature, enemy));
            else
                script.raise(CreatureEvaded(creature));
        }
    }

    /// Scripted event `event` (a spell's `SEND_EVENT`, a goober's event) happens on `map`, `source` using
    /// `target`: the dungeon copy's script hears of it, then (unless it consumed it) the event's database script runs.
    void scriptedEvent(uint event, Map map, ulong source, ulong target)
    {
        import dmangos.scripting.api : EntityRef, EventHappened;
        import dmangos.world.creatures.dbscripts : DbScriptType;

        if (map is null || event == 0)
            return;
        if (map.instanceId && battlegroundOfMap(map.id)) // a battleground's objective: its rules
            if (auto copy = battlegrounds.find(map.instanceId))
            {
                import dmangos.world.combat.unit : combatRelations;

                auto who = map.unit(source);
                const player = who.kind == UnitKind.none ? 0 : combatRelations(who, clientData).controller;
                if (copy.rules.eventHappened(copy, event, player ? player : source, target))
                    return;
            }
        // Its own script (`@scriptedEvent`), around the player who started it (or its creature's owner) or its target.
        if (const handle = eventScript(event))
        {
            auto player = onlinePlayer(map.creatureAt(source) ? map.creatureAt(source).summon.summoner : source);
            if (player is null)
                player = onlinePlayer(target);
            if (player !is null && player.scriptHooks.eventScript(handle, event, source, target))
                return; // the script did what the event does
        }
        if (map.instanceId)
            if (auto script = map.instanceId in instanceScripts)
                if (script.raise(EventHappened(event, EntityRef(source), EntityRef(target))))
                    return; // the script did what the event does
        startScript(DbScriptType.event, event, map, source, target);
    }

    /// See `AreaTriggerContext.respawnObjectsNear` (a used-up object, or one not there by default).
    uint respawnObjectsNear(Map map, uint entry, Location near, float range, uint seconds)
    {
        return spawnDungeonObjects(map, entry, seconds, near, range > 0 ? range : 1);
    }

    /// See `InstanceContext.spawnObjects`: the game objects of `entry` on `map` (near a place) not in the world come.
    private uint spawnDungeonObjects(Map map, uint entry, uint despawnSeconds, Location near, float range)
    {
        import dmangos.world.objects : makeGuid, HighGuid;

        uint count;
        foreach (ref spawn; worldData.gameObjectSpawns)
            if (spawn.entry == entry && spawn.map == map.id
                && (range <= 0 || (spawn.x - near.x) ^^ 2 + (spawn.y - near.y) ^^ 2 + (spawn.z - near.z) ^^ 2 <= range * range)
                && map.findObject(makeGuid(HighGuid.gameObject, spawn.entry, spawn.guid)) is null)
            {
                dbScripts.scriptSpawnGameObject(map, spawn.guid, null, despawnSeconds);
                count += map.findObject(makeGuid(HighGuid.gameObject, spawn.entry, spawn.guid)) !is null;
            }
        return count;
    }

    /// Starts relay script `id` (`DbScriptType.relay`) on `map` (negative `id`: one of the relay group -`id`).
    void startRelay(int id, Map map, ulong source, ulong target)
    {
        import dmangos.world.creatures.dbscripts : DbScriptType;

        const relay = id < 0 ? worldData.dbScripts.randomRelay(-id) : id;
        if (relay)
            startScript(DbScriptType.relay, relay, map, source, target);
    }

    /// `.respawn`: the corpse goes now, and the creature comes back in a second.
    void respawnSoon(Creature corpse, Map map)
    {
        if (corpse.instanceId)
        {
            // In an instance: it comes back now, there.
            if (auto state = corpse.instanceId in dungeons.instances)
                state.dead.remove(corpse.spawn.guid);
            map.corpseExpired(corpse);
            if (auto back = creatureFactory.make(&corpse.spawn, 0, map.difficulty))
            {
                back.instanceId = corpse.instanceId;
                map.addObject(back);
            }
            return;
        }
        if (creaturePools.manages(corpse.spawn.guid))
            creaturePools.dead(corpse.spawn.guid, unixTime + 1, earlier: true);
        else
        {
            deadCreatures.respawnAt[corpse.spawn.guid] = unixTime + 1;
            database.saveCreatureRespawn(corpse.spawn.guid, deadCreatures.respawnAt[corpse.spawn.guid]);
        }
        map.corpseExpired(corpse);
    }

    /// `GroupDirectory.local`
    OnlinePlayer local(ulong guid)
    {
        return onlinePlayer(guid);
    }

    /**
     * Sends a packet to a player online on any node (`GroupDirectory.deliverTo`): here, or to the node
     * presence says simulates it, or (until presence says) the node its last command came from.
     */
    bool deliverTo(ulong guid, Opcode opcode, const(ubyte)[] body_)
    {
        if (auto here = onlinePlayer(guid))
        {
            here.deliver(opcode, body_);
            return true;
        }
        if (cluster.deliverRemote is null)
            return false;
        if (auto remote = remotePlayer(guid))
        {
            cluster.deliverRemote(remote.node, guid, cast(ushort) opcode, body_);
            return true;
        }
        if (const node = remotePlayers.heardOn(guid, nodeId))
        {
            cluster.deliverRemote(node, guid, cast(ushort) opcode, body_);
            return true;
        }
        return false;
    }

    /// `GroupDirectory.statusOf`: online, away, busy, between maps; for another node's player, by presence.
    ubyte statusOf(ulong guid)
    {
        if (auto here = onlinePlayer(guid))
            return memberStatus(here);
        if (auto remote = remotePlayer(guid))
        {
            ubyte status = MemberStatus.online;
            if (remote.entry.flags & PresenceFlags.afk)
                status |= MemberStatus.afk;
            if (remote.entry.flags & PresenceFlags.dnd)
                status |= MemberStatus.dnd;
            return status;
        }
        if (remotePlayers.heardOn(guid, nodeId))
            return MemberStatus.online;
        return MemberStatus.offline;
    }

    /// A command from `guid` came from `node`: it is there, until presence says otherwise.
    void heardFrom(ulong guid, ushort node)
    {
        remotePlayers.heardFrom(guid, node, nodeId);
    }

    /// A group command of `who`'s, run by the coordinator's groups (here, standalone or on it).
    void groupCommand(const OnlinePlayer who, GroupOp op, ulong target = 0, string text = null,
        string text2 = null, uint number = 0, uint number2 = 0, const(uint)[] numbers = null)
    {
        const command = .groupCommand(who, op, target, text, text2, number, number2, numbers);
        if (cluster.forwardGroup !is null)
            cluster.forwardGroup(command);
        else
            groupService.run(command, nodeId);
    }

    /// `GroupDirectory.seeEachOther`: both on the same map, and in sight of each other.
    bool seeEachOther(ulong a, ulong b)
    {
        auto first = onlinePlayer(a), second = onlinePlayer(b);
        if (first is null || second is null || first.state.mapId != second.state.mapId
            || first.instanceId != second.instanceId)
            return false;
        if (auto onMap = existingMap(first.state.mapId, first.instanceId))
            return onMap.seeEachOther(a, b);
        return false;
    }

    /// 2.4.3: the Looking For Group tool listed player `guid`, or no longer does: its node is told.
    void lookingForGroupListedAnywhere(ulong guid, bool listed)
    {
        import dmangos.cluster.protocol : LookingForGroupListed;

        if (onlinePlayer(guid) !is null)
            return lookingForGroupListed(guid, listed);
        if (cluster.lookingForGroupListedElsewhere is null)
            return;
        if (auto remote = remotePlayer(guid))
        {
            const message = LookingForGroupListed(guid, listed);
            cluster.lookingForGroupListedElsewhere(remote.node, message);
        }
    }

    /// ditto, for a player here (none: nothing): only a listed player may join the LookingForGroup channel, and one
    /// no longer listed leaves it.
    void lookingForGroupListed(ulong guid, bool listed)
    {
        auto who = onlinePlayer(guid);
        if (who is null)
            return;
        who.state.lookingForGroupListed = listed;
        if (!listed)
            channelCommand(who, ChannelOp.leaveLookingForGroup, null);
    }

    /// A channel command of `who`'s, for the channels service wherever it runs (docs/SERVICES.md).
    void channelCommand(const OnlinePlayer who, ChannelOp op, string channel, string arg = null,
        Language language = Language.LANG_UNIVERSAL)
    {
        services.call!(ChannelsHost.run)(ChannelCall(.channelCommand(who, op, channel, arg, language), nodeId));
    }

    /// Number of players in the world.
    @property size_t worldPopulation() const
    {
        return online.length;
    }

    /**
     * Called every second by the server loop: runs the tick, and counts a shutdown down, warning
     * everyone as the time left passes each step. Returns true when the server should stop.
     */
    bool update(MonoTime now)
    {
        import dmangos.world.session.packets : ServerMessageType, ServerServerMessage;
        import dmangos.world.core.map : packetBody;
        import dmangos.protocol.opcodes : Opcode;

        // The world's tick, in its phases (docs/DESIGN.md, step 4).
        const elapsed = lastUpdate == MonoTime.init || now < lastUpdate ? Duration.zero : now - lastUpdate;
        if (now > lastUpdate)
            lastUpdate = now;
        const started = MonoTime.currTime;
        Duration[TickPhase.max + 1] spent;
        void timed(TickPhase phase, scope void delegate() run)
        {
            const before = MonoTime.currTime;
            isolated(phase, run); // one phase's fault does not skip the others
            spent[phase] += MonoTime.currTime - before;
        }
        timed(TickPhase.maps, () {
            // Ownership notifications run after the world tick. A stalled borrower can resume
            // after its lease expires, so fence its combat before ticking borrowed creatures.
            if (!loans.localCreatureLoans.length || canWrite())
                mapsPhase(elapsed);
        });
        timed(TickPhase.deaths, () => deathsPhase());
        timed(TickPhase.world, () => pollingWrites(writer, () { // timers that come again: none waits on a backlog
            loans.updateCreatureLoans(now);
            remoteSpells.deliverReplicaSpells(now);
            worldPhase(now, elapsed);
        }));
        // A slow tick says where its time went (net/server.d warns about it).
        if (MonoTime.currTime - started > 500.msecs)
        {
            import dmangos.log : warning;

            warning!"slow tick: %s ms in maps (players and objects), %s ms in deaths, %s ms in the world's timers"(
                spent[TickPhase.maps].total!"msecs", spent[TickPhase.deaths].total!"msecs",
                spent[TickPhase.world].total!"msecs");
        }

        if (shutdown.isNull)
            return false;
        auto timer = &shutdown.get();
        const left = (timer.at - now).total!"seconds";
        if (left <= 0)
        {
            restartRequested = timer.restart;
            return true;
        }
        // Every 5 minutes, then every minute under 15, every 15 s under 5 minutes, every second under 15 s:
        // a warning whenever the time left enters a new step, however late this call comes.
        static long step(long seconds)
        {
            return seconds < 15 ? seconds : seconds < 5 * 60 ? 1000 + seconds / 15 : seconds < 15 * 60
                ? 2000 + seconds / 60 : 3000 + seconds / (5 * 60);
        }
        if (timer.lastAnnounced == long.max || step(left) != step(timer.lastAnnounced))
        {
            timer.lastAnnounced = left;
            const type = timer.restart ? ServerMessageType.restartTime : ServerMessageType.shutdownTime;
            const message = imported!"dmangos.protocol.packet".packet(ServerServerMessage(type, durationText(left)));
            foreach (player; online)
                player.deliver(message);
        }
        return false;
    }

    /**
     * The tick's maps phase: on each map, its players, then its creatures and game
     * objects. A map's own players and objects tick together, which is the unit a map's
     * own thread will run. A player between two maps (the halves of a far teleport) ticks after.
     */
    private void mapsPhase(Duration elapsed)
    {
        updatedPlayers.clear();
        // Each player and each map apart: one that throws does not stop the others (it is logged and counted).
        void tickMap(Map map_)
        {
            map_.snapshotPlayers(mapTickPlayers);
            scope (exit) clearTickSnapshot(mapTickPlayers);
            foreach (who; mapTickPlayers)
                if (auto player = cast(OnlinePlayer) who)
                    if (player.state !is null && player.state.guid !in updatedPlayers)
                    {
                        updatedPlayers[player.state.guid] = true;
                        isolated(player, () => player.update(elapsed));
                    }
            isolated(map_, () => map_.update(elapsed));
        }
        void tickMaps(Key)(Map[Key] active)
        {
            snapshotValues(active, tickMapsNow);
            scope (exit) clearTickSnapshot(tickMapsNow);
            foreach (map_; tickMapsNow)
                tickMap(map_);
        }
        tickMaps(maps);
        tickMaps(dungeons.instanceMaps);
        snapshotValues(online, tickPlayersNow);
        scope (exit) clearTickSnapshot(tickPlayersNow);
        foreach (player; tickPlayersNow) // an update may log a player out
            if (player.state !is null && player.state.guid !in updatedPlayers)
                isolated(player, () => player.update(elapsed));
    }

    /// Exceptions a tick caught and went on past (a phase, a map or a player's part skipped), since the start.
    ulong tickFaults;

    /**
     * Runs `part` of the tick; an `Exception` it throws is logged with what threw it (`where`) and counted,
     * and the tick goes on with the rest. `Error`s still end the process.
     */
    private void isolated(T)(T where, scope void delegate() part)
    {
        import dmangos.log : error;

        try
            part();
        catch (Exception e)
        {
            ++tickFaults;
            static if (is(T : Map))
                error!"tick: map %s (instance %s) failed and was skipped this tick: %s (%s:%s)"(where.id,
                    where.instanceId, e.msg, e.file, e.line);
            else static if (is(T : OnlinePlayer))
                error!"tick: player %s's update failed and was skipped this tick: %s (%s:%s)"(
                    where.state is null ? 0 : where.state.guid, e.msg, e.file, e.line);
            else
                error!"tick: the %s phase failed and was cut short: %s (%s:%s)"(where, e.msg, e.file, e.line);
        }
    }

    /// The tick's deaths phase: each creature that died is told to its dungeon's script, and its respawn is set.
    private void deathsPhase()
    {
        void drain(Map map_)
        {
            bool savedCorpse;
            foreach (creature; map_.creatureDeaths.take())
            {
                deadCreatures.creatureDied(creature);
                if (config.cluster.enabled)
                    if (const state = creature.instanceId in dungeons.instances)
                        savedCorpse |= (creature.spawn.guid in state.corpses) !is null;
            }
            if (savedCorpse && canWrite())
            {
                foreach (who; map_.playersNow())
                    if (auto session = cast(Character) who)
                    {
                        const progress = who.state.progress(session.secondsInWorld());
                        database.saveProgress(progress);
                    }
                settleWrites();
            }
        }
        foreach (map_; maps)
            drain(map_);
        foreach (map_; dungeons.instanceMaps)
            drain(map_);
    }

    /// The tick's world phase: what is not on one map: dungeon copies unloading, scripts, weather,
    /// respawns, auctions and old mail.
    /// Movement map tiles of areas that came into use, a few milliseconds' worth a tick (`Terrain.addPendingNavigation`).
    private void addPendingNavigation()
    {
        enum budget = 3.msecs;
        const until = MonoTime.currTime + budget;
        foreach (terrain; terrains)
        {
            const now = MonoTime.currTime;
            if (now >= until)
                break;
            terrain.addPendingNavigation(until - now);
        }
    }

    private MonoTime lastConditionalSpawnCheck;

    private long nextOutdoorCorpsePurge;

    /**
     * Once an hour, the outdoor corpses that expired over an hour ago go from the database. A native spawn's row
     * is replaced at its next death, but a scripted summon's counter is never used again, and the row of one whose
     * corpse expired while no worker held it (a takeover, or a restore that failed) would otherwise stay for good.
     */
    package(dmangos.world) void purgeExpiredOutdoorCorpses()
    {
        import dmangos.log : warning;
        import dmangos.mysql : DatabaseException;

        if (!config.cluster.enabled || config.cluster.gateway || unixTime < nextOutdoorCorpsePurge || !canWrite())
            return;
        nextOutdoorCorpsePurge = unixTime + 3600;
        try
            database.purgeExpiredOutdoorCorpses(unixTime - 3600);
        catch (DatabaseException error)
            warning!"outdoor corpses: could not delete the expired ones: %s"(error.msg);
    }

    private void worldPhase(MonoTime now, Duration elapsed)
    {
        if (dungeons.instances.length)
            dungeons.unloadEmptyInstances(now);
        recovery.refreshQuestActors(retry: true);
        recovery.retryRegionRecovery();
        purgeExpiredOutdoorCorpses();
        if (config.cluster.enabled && !config.cluster.gateway)
            conditions.pollOutdoorWorldStates(now);
        dbScripts.updateScripts(cast(uint) elapsed.total!"msecs");
        recovery.updateOutdoorScriptActors();
        recovery.updateDungeonFights();
        foreach (script; instanceScripts) // the dungeon scripts' own timers
            script.tick(cast(int) elapsed.total!"msecs");
        foreach (script; worldScripts) // the continents'
            script.tick(cast(int) elapsed.total!"msecs");
        objectScripts.gameObjectScriptsTick(cast(int) elapsed.total!"msecs");
        weather.poll(now);
        catalogs.poll(this, now);
        guildWriter.poll(this, now);
        static if (isTbc)
            arenaResults.poll(this, now);
        addPendingNavigation();
        checkHonorWeek(now);
        services.tick(elapsed);
        groupRelay.pollLootCoinCredits(now);
        scriptCredits.poll(now);
        sessions.releaseSettled();
        groupRelay.pollBattlegroundRewards(now);
        worldPvp.tick(elapsed);
        if (battlegroup is null || battlegroup.context is this) battlegrounds.tick(elapsed);
        remoteSpells.landObjectAnimations(now);
        calendar.updateGameEvents(now);
        if (lastConditionalSpawnCheck == MonoTime.init || now - lastConditionalSpawnCheck >= 1.seconds)
        {
            lastConditionalSpawnCheck = now;
            dungeons.refreshConditionalSpawns();
        }
        removeExpiredBones();
        if (cluster.forwardGroup is null) // the coordinator, or alone (not while starting: who coordinates is not known yet)
        {
            calendar.eventMails();
            groupService.meetingStonesTick(elapsed); // the meeting stones' queue is the groups' keeper's
        }
        fleet.updateShips();
        links.linkFollowers();
        dbScripts.scriptedGameObjectsDue();
        deadCreatures.respawnDue(now);
        postOffice.update(now, cluster.forwardGroup is null ? Yes.settles : No.settles);
    }

    private bool[ulong] updatedPlayers; // the players the maps phase has updated this tick
    private Map[] tickMapsNow;
    private Inhabitant[] mapTickPlayers;
    private Character[] tickPlayersNow;

    private static void snapshotValues(T, Key)(T[Key] source, ref T[] snapshot)
    {
        snapshot.length = source.length;
        size_t i;
        foreach (value; source)
            snapshot[i++] = value;
    }

    private static void clearTickSnapshot(T)(ref T[] snapshot)
    {
        // Release the objects while keeping capacity for the next snapshot.
        snapshot[] = null;
        snapshot.length = 0;
        snapshot.assumeSafeAppend();
    }

    /// `secsToTimeString`: "1h 2m 3s", as the shutdown message shows it.
    static string durationText(long seconds) pure @safe
    {
        import std.format : format;

        string text;
        if (seconds >= 3600)
            text ~= format!"%sh "(seconds / 3600);
        if (seconds >= 60)
            text ~= format!"%sm "(seconds / 60 % 60);
        text ~= format!"%ss"(seconds % 60);
        return text;
    }

    /**
     * The next id of `kind`: from this server's counters, or on a cluster member from its blocks;
     * false if a member has none left (its next block has not come).
     */
    bool takeId(IdKind kind, out uint id)
    {
        if (idPool !is null)
            return idPool.take(kind, id);
        id = counterOf(kind)++;
        return true;
    }

    /// Allocates the next item guid; throws if a cluster member has none (rather than reuse one).
    uint nextItemGuid()
    {
        return takeIdOrThrow(IdKind.item);
    }

    /// Allocates the next mail id; throws if a cluster member has none.
    uint nextMailId()
    {
        return takeIdOrThrow(IdKind.mail);
    }

    private uint takeIdOrThrow(IdKind kind)
    {
        import std.conv : to;

        uint id;
        if (!takeId(kind, id))
            throw new IdsExhausted("no " ~ kind.to!string ~ " ids: the coordinator's next block has not come");
        return id;
    }

    /// Creatures and game objects on every map.
    @property size_t objectCount() const
    {
        size_t count;
        foreach (map_; maps)
            count += map_.objectCount;
        return count;
    }

    /// Creatures and game objects in the tick now (not resting), on every map.
    @property size_t tickingCount() const
    {
        size_t count;
        foreach (map_; maps)
            count += map_.tickingCount;
        return count;
    }

    /**
     * Waits until every write queued so far is in the database (docs/DESIGN.md, step 6): before another
     * node may load what this one saved. False if the database refused one of them (it is kept in the
     * file of failed writes, `dmangos.world.core.writebehind.failedPath`), or if the writer does not get through
     * them soon (the database is away or slow: `Writer.settle`); the game goes on meanwhile.
     */
    bool settleWrites()
    {
        if (writer is null)
            return true;
        const failedBefore = writer.statistics.failed;
        if (writer.settle())
            return true;
        if (writer.statistics.failed != failedBefore)
            imported!"dmangos.log".error!"the database refused a write while waiting for the writes (kept in the file of failed writes)"();
        else if (MonoTime.currTime - lastSettleWarning >= 5.seconds)
        {
            lastSettleWarning = MonoTime.currTime;
            imported!"dmangos.log".warning!"the database is slow or away: going on without waiting for %s queued write(s)"(
                writer.statistics.waiting);
        }
        return false;
    }
    private MonoTime lastSettleWarning;

    /// ditto
    bool databaseStalled()
    {
        return cluster.writesStalled !is null && cluster.writesStalled();
    }

    /// Whether this server may write to the databases (false on a cluster node whose lease lapsed).
    bool canWrite()
    {
        import dmangos.world.cluster.fencing : FencedBase;

        if (auto fenced = cast(FencedBase) database)
            return fenced.writesAllowedNow;
        return true;
    }

    /// Ends every session (a cluster node whose lease lapsed: its writes are fenced, docs/CLUSTER.md).
    /// A standalone server hosts every service it provides (docs/SERVICES.md).
    void startAllServices()
    {
        foreach (kind; services.provided)
            if (!services.hosts(kind))
                services.start(kind);
    }

    /// The weekly honor maintenance ran (`dmangos.world.combat.honorweek`): online players load their honor again.
    void honorMaintained()
    {
        import dmangos.world.session : WorldSession;

        foreach (session; sessions.allSessions)
            if (auto world = cast(WorldSession) session)
                if (auto character = world.character)
                    character.honorReckoned();
    }

    /// Whether this node keeps the honor week (a standalone server, or a cluster's coordinator).
    bool keepsHonorWeek = true;
    private MonoTime nextHonorCheck;

    /// Checks every 10 minutes whether the honor week's maintenance is due, and runs it.
    private void checkHonorWeek(MonoTime now)
    {
        import core.time : minutes;
        import dmangos.log : error;
        import dmangos.world.combat.honorweek : runHonorMaintenance;

        if (!keepsHonorWeek || now < nextHonorCheck)
            return;
        nextHonorCheck = now + 10.minutes;
        try
            runHonorMaintenance(this);
        catch (Exception e)
            error!"honor maintenance failed: %s"(e.msg);
    }

    private CreaturePools creaturePools_;
    @property CreaturePools creaturePools() { return creaturePools_; } /// The creatures' spawn pools (`SpawnBook`).
    @property const(CreaturePools) creaturePools() const { return creaturePools_; } /// ditto
}

/**
 * When each player last moved to another node for a creature that noticed it: not again for the same pair
 * within `quiet`. Keyed by the pair itself (two guids XORed together collide between pairs).
 */
struct NoticeThrottle
{
    private static struct Pair
    {
        ulong player, creature;
    }

    enum quiet = 30.seconds;
    private MonoTime[Pair] last;

    /// Whether `player` may move for `creature` now; if so, it is noted.
    bool mayAct(ulong player, ulong creature, MonoTime now)
    {
        const key = Pair(player, creature);
        if (auto when = key in last)
            if (now - *when < quiet)
                return false;
        last[key] = now;
        if (last.length > 4096)
            foreach (k, when; last.dup)
                if (now - when >= quiet)
                    last.remove(k);
        return true;
    }
}
