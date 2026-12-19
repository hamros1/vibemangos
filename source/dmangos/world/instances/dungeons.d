/**
 * The dungeon copies this node hosts and players' and groups' binds to them: which copy a player enters, a copy's
 * saved state (its dead, its used-up objects, its script's data), raid resets, a dungeon's copies handed between
 * nodes, and copies unloaded when empty (`WorldContext.dungeons`).
 */
module dmangos.world.instances.dungeons;

import dmangos.bytes : ByteReader, ByteWriter;
import core.time : MonoTime;
import dmangos.world.creatures.creature : Creature;
import dmangos.world.objects.gameobject : GameObject, GameObjectSpawn;
import dmangos.world.objects.movement : Position;
import dmangos.world.cluster.migration : Migrant, MigrantKind;
import dmangos.grid : cellKeyAt;
import dmangos.world.objects : HighGuid, makeGuid, temporaryCounterStart;
import dmangos.world.instances.bgqueue : battlegroundOfMap;
import dmangos.scripting.api : EntityRef;
import dmangos.world.instances.scripthost : InstanceScript;
import dmangos.world.instances.titanrunes : TitanRunes;
import dmangos.protocol.instance : instanceSaveCreated;
import dmangos.protocol.calendar : CalendarRaidReset, calendarRaidOrigin;
import dmangos.world.data.database : DungeonFightCheckpoint, InstanceChestRecord, InstanceCorpseRecord, PickpocketRecord,
    QuestActorCheckpoint, WorldDatabase;
import dmangos.world.core.map : Map, MapObject;
import dmangos.world.data.worlddata : PoolMember;
import dmangos.world.core.context : WorldContext;
import dmangos.clientversion : isTbc, isWotlk;
import dmangos.world.instances.battleground : Battleground;
import std.typecons : No;

/// See the module documentation.
final class Dungeons
{
    import dmangos.world.core.worldenvironment : WorldEnvironment;
    private WorldEnvironment env; /// what it runs on (docs/ARCHITECTURE.md, "Dependencies")

    import dmangos.world.core.map : MapDirectory;
    private MapDirectory mapDir; /// the maps
    import dmangos.world.character : PlayerDirectory;
    private PlayerDirectory players; /// the players, here and on other nodes
    import dmangos.world.core.idsource : IdSource;
    private IdSource ids; /// new ids
    import dmangos.world.core.spawnbook : SpawnBook;
    private SpawnBook spawnBook; /// the spawns, their makers and respawns
    private WorldContext context;
    import dmangos.world.cluster.hooks : ClusterHooks;
    import dmangos.world.creatures.dbscripts : DbScripts;
    import dmangos.world.objects.respawns : ObjectRespawns;
    import dmangos.world.cluster.migration : MigrantKeeper;
    import dmangos.world.cluster.creatureloans : CreatureLoans;
    import dmangos.world.cluster.regionrecovery : RegionRecoverer;
    import dmangos.world.creatures.deaths : DeadCreatures;
    import dmangos.world.events.gameevents : EventCalendar;
    import dmangos.world.creatures.linking : Linking;
    private ClusterHooks cluster; /// how this node reaches the others
    private DbScripts dbScripts; /// the database scripts under way
    private ObjectRespawns objectRespawns; /// the game objects' respawns
    private MigrantKeeper migrants; /// the objects that change node
    private CreatureLoans loans; /// the creatures lent across a border
    private RegionRecoverer recovery; /// the regions taken over
    private DeadCreatures deadCreatures; /// the dead creatures
    private EventCalendar calendar; /// the game events
    private Linking links; /// the linked creatures

    /// 3.3.5a: the Titan Rune protocols begun in the copies (`dmangos.world.instances.titanrunes`).
    TitanRunes titanRunes;

    this(WorldContext world, ClusterHooks cluster, DbScripts dbScripts, ObjectRespawns objectRespawns,
        MigrantKeeper migrants, CreatureLoans loans, RegionRecoverer recovery, DeadCreatures deadCreatures,
        EventCalendar calendar, Linking links)
    {
        this.env = world;
        this.context = world;
        this.cluster = cluster;
        this.dbScripts = dbScripts;
        this.objectRespawns = objectRespawns;
        this.migrants = migrants;
        this.loans = loans;
        this.recovery = recovery;
        this.deadCreatures = deadCreatures;
        this.calendar = calendar;
        this.links = links;
        this.mapDir = world;
        this.players = world;
        this.ids = world;
        this.spawnBook = world;
        titanRunes = new TitanRunes;
        levelOf = (ulong player) {
            auto here = world.onlinePlayer(player);
            return here is null || here.state is null ? 0u : here.state.level;
        };
    }

    // -----------------------------------------------------------------------
    // Dungeon instances: their copies, saved state and players' binds
    // -----------------------------------------------------------------------

    private enum delayedRaidBind = isTbc && !isWotlk;

    /// What is kept of an instance: its map, when it emptied, its dead and used-up spawns.
    static struct InstanceState
    {
        uint mapId;
        long resetAt;          /// a raid's reset (Unix time): its lockout lasts till then; 0 for a dungeon
        long createdAt;        /// when it was made (or, saved, read back), Unix time
        MonoTime emptySince;   /// MonoTime.init while someone is in it
        bool[uint] dead;       /// creature spawns killed there
        bool[uint] usedUp;     /// game object spawns used up there
        string data;           /// its dungeon script's state (`instance.data`)
        /// Its difficulty (`instance.difficulty`): 0 normal; 2.4.3, 1 a heroic copy; 3.3.5a, a raid's 1 twenty-five
        /// players, 2 and 3 ten and twenty-five heroic.
        ubyte difficulty;
        /// Whether it is another copy than the normal (2.4.3: a heroic one; 3.3.5a: a raid's 25-player or heroic too).
        @property bool heroic() const pure nothrow @nogc @safe { return difficulty != 0; }
        InstanceChestRecord[uint] chests; /// scripted reward loot, by spawn
        InstanceCorpseRecord[uint] corpses; /// unexpired defeated creatures, by spawn
        long[uint] trashRespawns;         /// Molten Core trash deadlines, by spawn
    }

    package(dmangos.world) Map[uint] instanceMaps;            // instance id -> its map
    package(dmangos.world) InstanceState[uint] instances;     // instance id -> its state
    package uint[uint][ulong] playerBinds;     // player guid -> bind key -> instance (`character_instance`)
    package uint[uint][ulong] groupBinds;      // group leader guid -> bind key -> instance (`group_instance`)

    /// 3.3.5a: a player's saved instance ID extended or expired (patch 3.2.0); a bind that is neither is `normal`.
    /// An expired bind is out of `playerBinds` (it locks no more) but kept, its copy too, till the next reset.
    enum BindExtension : ubyte { normal, extended, expired }
    package BindExtension[uint][ulong] bindExtensions; // player guid -> instance -> extended or expired
    /// Whether saved IDs are extended and expire as 3.3.5a's (patch 3.2.0); the other versions' tests turn it on.
    package(dmangos.world) bool extendsLocks = isWotlk;

    /// A bind's key: its map, with its difficulty in the top two bits (a map has a bind of each difficulty): 2.4.3's
    /// heroic copy (and 3.3.5a's 25-player raid) `heroicBind`, 3.3.5a's heroic raids `heroicRaidBind` besides.
    enum uint heroicBind = 0x8000_0000, heroicRaidBind = 0x4000_0000, difficultyBits = heroicBind | heroicRaidBind;
    /// ditto
    static uint bindKey(uint mapId, ubyte difficulty) pure nothrow @nogc @safe
    {
        return mapId | (difficulty & 1 ? heroicBind : 0) | (difficulty & 2 ? heroicRaidBind : 0);
    }
    /// ditto
    static uint bindKey(uint mapId, bool heroic) pure nothrow @nogc @safe
    {
        return bindKey(mapId, ubyte(heroic));
    }
    /// The difficulty of the bind of `key`.
    static ubyte bindDifficulty(uint key) pure nothrow @nogc @safe
    {
        return cast(ubyte)((key & heroicBind ? 1 : 0) | (key & heroicRaidBind ? 2 : 0));
    }

    unittest
    {
        foreach (ubyte d; 0 .. 4)
            assert(bindDifficulty(bindKey(631, d)) == d && (bindKey(631, d) & ~difficultyBits) == 631);
        assert(bindKey(555, true) == bindKey(555, ubyte(1)));
    }

    /**
     * The difficulty of the copy of `mapId` `player` goes into (`InstanceState.difficulty`). 3.3.5a: a raid's is its
     * raid difficulty where the map has it (`MapDifficulty.dbc`: Icecrown Citadel's and the Trial of the Crusader's
     * heroic ones), else the same size's normal, else ten players.
     */
    ubyte difficultyFor(ulong player, uint mapId)
    {
        const entry = env.clientData.maps.lookup(mapId);
        if (entry is null)
            return 0;
        static if (isWotlk)
            if (entry.isRaid)
            {
                const chosen = raidDifficultyOf(player);
                foreach (ubyte d; [chosen, cast(ubyte)(chosen & 1)])
                    if (d && env.clientData.mapDifficultyPlayers(mapId, d) != 0)
                        return d;
                return 0;
            }
        return entry.supportsHeroic && difficultyOf(player) != 0 ? 1 : 0;
    }

    /// 3.3.5a: the raid difficulty `player` has: its group's, else its own (0 ten players, 1 twenty-five, 2 and 3
    /// their heroic; 2.4.3 and 1.12: 0).
    ubyte raidDifficultyOf(ulong player)
    {
        static if (!isWotlk)
            return 0;
        else
        {
            if (auto group = context.groups.of(player))
                return group.raidDifficulty;
            return env.worldDatabase.loadRaidDifficulty(cast(uint) player);
        }
    }

    /**
     * The most players copy `instance` of `mapId` holds. Wrath raids use the size of their difficulty in
     * `MapDifficulty.dbc`. Other copies use `instance_template`. A zero value means there is no limit.
     */
    uint maxPlayersOf(uint mapId, uint instance)
    {
        static if (isWotlk)
            if (const state = instance in instances)
                if (const entry = env.clientData.maps.lookup(mapId))
                    if (entry.isRaid)
                        if (const most = env.clientData.mapDifficultyPlayers(mapId, state.difficulty))
                            return most;
        if (const most = mapId in env.worldData.instanceMaxPlayers)
            return *most;
        return 0;
    }

    /// 2.4.3: the dungeon difficulty `player` has: its group's, else its own choice (0 normal, 1 heroic; 1.12: 0).
    ubyte difficultyOf(ulong player)
    {
        static if (!isTbc)
            return 0;
        else
        {
            if (auto group = context.groups.of(player))
                return group.difficulty;
            return env.worldDatabase.loadDungeonDifficulty(cast(uint) player);
        }
    }

    /**
     * Whether map `mapId` is a dungeon whose groups each get a copy of it.
     * In a cluster a dungeon is one region (never split), and the node owning it hosts every copy.
     */
    bool instanceable(uint mapId)
    {
        const entry = env.clientData.maps.lookup(mapId);
        return entry !is null && (entry.isDungeon || entry.isBattleground);
    }

    /**
     * The node hosting dungeon `mapId`'s copies: the owner of its one region; this node standalone;
     * 0 while nobody owns it (a lost owner's lease not over yet).
     */
    ushort dungeonHost(uint mapId)
    {
        if (cluster.regionOwnerAround is null)
            return env.node;
        return cluster.regionOwnerAround(mapId, Position(0, 0, 0), 0);
    }

    /// Whether this node hosts dungeon `mapId`'s copies: it decides which one a player goes into.
    bool hostsDungeon(uint mapId)
    {
        return cluster.regionOwnerAround is null || dungeonHost(mapId) == env.node;
    }

    /**
     * The instance of `mapId` the player goes into: its group's, else its own, else a new one, to
     * which it (and its group) are bound.
     * 0 for a map that is not instanced, or (in a cluster) a dungeon another node hosts: the player
     * goes there (`InWorldHandlers.migrateTo`), and gets its copy there.
     */
    uint instanceFor(ulong player, uint mapId, scope bool delegate(uint) admit = null)
    {
        import dmangos.cluster.ownership : IdKind;
        import dmangos.log : info, warning;

        if (!instanceable(mapId) || !hostsDungeon(mapId))
            return 0;
        // A battleground's copy is the one the queue sent the player to.
        if (battlegroundOfMap(mapId))
            return env.worldDatabase.loadBattlegroundData(cast(uint) player).instance;
        auto group = context.groups.of(player);
        const difficulty = difficultyFor(player, mapId), key = bindKey(mapId, difficulty);
        // (a heroic copy locks out as a raid's does once its first boss dies: `lockHeroicCopy`)
        const raid = env.clientData.maps.lookup(mapId).isRaid;
        uint chosen = boundInstance(player, mapId);
        const fresh = chosen == 0;
        if (fresh)
        {
            // Ids are the cluster's (each node makes the copies of its own dungeons).
            if (!ids.takeId(IdKind.instance, chosen) || chosen == 0)
            {
                warning!"instance of map %s not made: no instance ids (the coordinator's next block has not come)"(mapId);
                return 0;
            }
        }
        if (admit !is null && !admit(chosen))
            return 0;
        if (fresh)
        {
            const resetAt = raid && !delayedRaidBind ? raidResetAt(mapId) : 0;
            instances[chosen] = InstanceState(mapId, resetAt, env.unixTime);
            instances[chosen].difficulty = difficulty;
            env.worldDatabase.saveInstance(chosen, mapId, resetAt, difficulty);
            info!"instance %s of map %s made (difficulty %s)"(chosen, mapId, difficulty);
        }
        if (playerBinds.get(player, null).get(key, 0) != chosen)
            savePlayerBind(player, key, chosen,
                raid && (!delayedRaidBind || instanceResetAt(chosen) != 0));
        lockForHardcore(player, chosen);
        if (group !is null && groupBinds.get(group.leader, null).get(key, 0) !in instances)
        {
            groupBinds.require(group.leader, null)[key] = chosen;
            env.worldDatabase.saveInstanceBind(group: true, cast(uint) group.leader, chosen,
                raid && (!delayedRaidBind || instanceResetAt(chosen) != 0));
        }
        return chosen;
    }

    /// The copy of `mapId` the player would go into, of those that exist: a raid's lockout, its
    /// group's, its own; 0 if a new one would be made.
    uint boundInstance(ulong player, uint mapId)
    {
        const difficulty = difficultyFor(player, mapId), heroic = difficulty != 0, key = bindKey(mapId, difficulty);
        const raid = env.clientData.maps.lookup(mapId).isRaid;
        auto group = context.groups.of(player);
        // its own lockout first: a raid's, a heroic copy's whose first boss died
        if (auto bound = key in playerBinds.get(player, null))
            if (auto state = *bound in instances)
                if ((raid && !delayedRaidBind) || ((raid || heroic || hardcoreLocked(player)) && state.resetAt))
                    return *bound;
        if (group !is null)
            if (auto bound = key in groupBinds.get(group.leader, null))
                if (*bound in instances)
                    return *bound;
        if (auto bound = key in playerBinds.get(player, null))
            if (*bound in instances)
                return *bound;
        return 0;
    }

    /**
     * On the node hosting dungeon `mapId`: whether `player` may go in (into `toInstance`, uint.max:
     * the copy it would get); 0 if so, else `SMSG_TRANSFER_ABORTED`'s reason (a lockout, a full copy).
     */
    ubyte dungeonEntryProblem(ulong player, uint mapId, uint toInstance, bool gameMaster)
    {
        enum ubyte abortMaxPlayers = 0x01, abortNotFound = 0x02;
        if (!instanceable(mapId) || !hostsDungeon(mapId))
            return abortNotFound;
        if (toInstance == uint.max ? lockedOutOfGroupRaid(player, mapId)
                : !gameMaster && lockedOutOfCopy(player, mapId, toInstance))
            return abortNotFound;
        const instance = toInstance != uint.max ? toInstance : boundInstance(player, mapId);
        if (instance && !gameMaster)
            if (const most = maxPlayersOf(mapId, instance))
                if (auto there = mapDir.existingMap(mapId, instance))
                    if (there.population >= most)
                        return abortMaxPlayers;
        return 0;
    }

    bool instanceLimitReached(uint account, uint instance)
    {
        return env.worldDatabase.instanceLimitReached(account, instance, env.unixTime);
    }

    bool enteredInstance(uint account, uint instance)
    {
        return env.worldDatabase.admitInstance(account, instance, env.unixTime);
    }

    /// Asks the node hosting a dungeon whether a player may go in (`dungeonEntryProblem` there); null standalone.
    void delegate(ushort host, ulong player, uint map, uint instance, bool gameMaster,
        void delegate(ubyte abort) then) askDungeonEntry;

    /**
     * Entering a dungeon: a player who is not a game master, sent into a copy of `mapId` (summoned,
     * appearing), is bound to it unless it is bound to a copy of that map already.
     */
    void bindOnEntering(ulong player, uint mapId, uint instance)
    {
        const key = instance in instances ? bindKey(mapId, instances[instance].difficulty) : mapId;
        if (!instance || instance !in instances || battlegroundOfMap(mapId))
            return;
        if (const previous = key in playerBinds.get(player, null))
        {
            if (!delayedRaidBind || *previous == instance || !env.clientData.maps.lookup(mapId).isRaid
                    || instanceResetAt(*previous))
                return;
        }
        lockForHardcore(player, instance);
        savePlayerBind(player, key, instance, instances[instance].resetAt != 0);
    }

    private void savePlayerBind(ulong player, uint key, uint instance, bool permanent)
    {
        auto saved = &playerBinds.require(player, null);
        if (delayedRaidBind && env.clientData.maps.lookup(key & ~difficultyBits).isRaid)
        {
            const previous = (*saved).get(key, 0);
            if (previous && previous != instance)
                env.worldDatabase.deleteInstanceBind(cast(uint) player, previous);
        }
        (*saved)[key] = instance;
        env.worldDatabase.saveInstanceBind(group: false, cast(uint) player, instance, permanent);
    }

    /**
     * A raid's lockout: whether the player is bound to another copy of raid `mapId` than its group's
     * (such a player may not enter).
     */
    bool lockedOutOfGroupRaid(ulong player, uint mapId)
    {
        auto group = context.groups.of(player);
        if (group is null)
            return false;
        const key = bindKey(mapId, difficultyFor(player, mapId));
        return lockedOutOfCopy(player, mapId, groupBinds.get(group.leader, null).get(key, 0));
    }

    /// Whether `player`'s own bind keeps it out of copy `copy` of `mapId`: bound to another (a summons into the
    /// summoner's copy: TrinityCore issue 20568), as for the group's (`lockedOutOfGroupRaid`).
    bool lockedOutOfCopy(ulong player, uint mapId, uint copy)
    {
        const entry = env.clientData.maps.lookup(mapId);
        const difficulty = difficultyFor(player, mapId), heroic = difficulty != 0, key = bindKey(mapId, difficulty);
        if (entry is null || !(entry.isRaid || heroic || hardcoreLocked(player)) || !instanceable(mapId))
            return false;
        const mine = playerBinds.get(player, null).get(key, 0);
        return mine && copy && mine != copy && mine in instances && copy in instances
            && ((entry.isRaid && !delayedRaidBind) || instances[mine].resetAt);
    }

    /// Hardcore: a dungeon's copy locks its players out of others for a day ("All dungeons have at least a 24-hour
    /// lockout timer for players below level 60", Blizzard 2023-06-28).
    enum long hardcoreLockout = 86_400;

    /// Whether `player` is held by Hardcore's dungeon lockout: on such a realm, below level 60 (one this node does not
    /// simulate counts as below).
    private bool hardcoreLocked(ulong player)
    {
        if (!env.settings.hardcore)
            return false;
        return levelOf is null || levelOf(player) < 60;
    }

    /// The level of a player this node simulates; 0 for another.
    private uint delegate(ulong player) levelOf;

    /// Hardcore: dungeon copy `instance` (not a raid's), bound by `player` below level 60, kept a day from now.
    private void lockForHardcore(ulong player, uint instance)
    {
        auto state = instance in instances;
        const entry = state is null ? null : env.clientData.maps.lookup(state.mapId);
        if (entry is null || !entry.isDungeon || entry.isRaid || state.resetAt || !hardcoreLocked(player))
            return;
        state.resetAt = env.unixTime + hardcoreLockout;
        env.worldDatabase.saveInstance(instance, state.mapId, state.resetAt, state.difficulty);
    }

    /// The instances saved: their rows, binds and dead, read at start-up.
    package long[uint] raidResets_;   /// each raid map's next reset (Unix time), as `instance_reset` keeps it
    package bool raidResetsRead;

    /**
     * When the raid `mapId`'s copies next reset, all together: at `instance_reset_time_hour` every
     * `raidResetDays` days, counted on from the last, kept in `instance_reset`.
     */
    long raidResetAt(uint mapId)
    {
        if (!raidResetsRead)
        {
            raidResetsRead = true;
            raidResets_ = env.worldDatabase.loadRaidResets();
        }
        const now = env.unixTime;
        auto t = raidResets_.get(mapId, 0);
        if (t > now)
            return t;
        const t2 = nextRaidReset(t, now, raidResetDays(mapId), env.settings.instanceResetTimeHour);
        raidResets_[mapId] = t2;
        env.worldDatabase.saveRaidReset(mapId, t2);
        return t2;
    }

    /// The raids' resets as the calendar shows them: each raid map's period, and where its next reset falls in it.
    CalendarRaidReset[] raidResetSchedule()
    {
        CalendarRaidReset[] resets;
        foreach (ref entry; env.clientData.maps.rows)
            if (entry.isRaid)
            {
                const period = raidResetDays(entry.mapId) * 86_400L;
                const next = raidResetAt(entry.mapId);
                resets ~= CalendarRaidReset(entry.mapId, cast(uint) period,
                    cast(uint) (((next - calendarRaidOrigin) % period + period) % period));
            }
        return resets;
    }

    /**
     * How many days apart raid `mapId`'s copies reset: Blizzard's interval (`ClientData.resetIntervalDays`), else
     * (no data/instance-resets.csv) `instance_template.reset_delay`, else a week.
     */
    uint raidResetDays(uint mapId) const
    {
        // 2.4.3's client has them: a raid's, a heroic dungeon's (one a day) (CMaNGOS-tbc `MapEntry`).
        static if (isTbc)
            if (const entry = env.clientData.maps.lookup(mapId))
                if (const seconds = entry.resetTimeRaid ? entry.resetTimeRaid : entry.resetTimeHeroic)
                    return seconds / 86_400 ? seconds / 86_400 : 1;
        bool known;
        const days = env.clientData.resetIntervalDays(mapId, known);
        return known && days ? days : env.worldData.instanceResetDays.get(mapId, 7);
    }

    /**
     * The reset after `last` (0: none yet) that is after `now`, every `days` days at `hour` (as the reference
     * counts them: the first `days` after today).
     */
    static long nextRaidReset(long last, long now, uint days, uint hour) pure nothrow @nogc @safe
    {
        enum long day = 86_400;
        const period = (days ? days : 7) * day, diff = (hour % 24) * 3600L;
        const today = now / day * day;
        if (last == 0)
            return today + period + diff;
        long t = last / day * day;
        t += ((today - t) / period + 1) * period + diff;
        while (t <= now)
            t += period;
        return t;
    }

    /**
     * A creature with `CREATURE_EXTRA_FLAG_INSTANCE_BIND` died. In 2.4.3, both a fresh raid and a heroic copy
     * lock here, with every player inside saved to the copy until its reset (CMaNGOS-tbc's PermBindAllPlayers).
     */
    package(dmangos.world) void lockDungeonCopy(uint instance, Map there)
    {
        import dmangos.log : info;

        auto state = instance in instances;
        if (state is null || state.resetAt)
            return;
        const raid = env.clientData.maps.lookup(state.mapId).isRaid;
        if (!(raid ? delayedRaidBind : state.heroic))
            return;
        state.resetAt = raidResetAt(state.mapId);
        env.worldDatabase.saveInstance(instance, state.mapId, state.resetAt, state.difficulty);
        const key = bindKey(state.mapId, state.difficulty);
        foreach (inhabitant; there.playersNow())
        {
            const player = inhabitant.state.guid;
            savePlayerBind(player, key, instance, permanent: true);
            inhabitant.deliver(instanceSaveCreated()); // "You are now saved to this instance"
        }
        info!"instance %s of map %s locked till %s"(instance, state.mapId, state.resetAt);
    }

    /// When copy `instance` resets (Unix time); 0 for none (a dungeon, or not a copy known here).
    long instanceResetAt(uint instance)
    {
        if (auto s = instance in instances)
            return s.resetAt;
        return 0;
    }

    package(dmangos.world) void loadInstances()
    {
        loadInstancesOf((uint) => true);
    }

    /// The saved instances of the maps `which` accepts, read anew (replacing what was known of them).
    package void loadInstancesOf(scope bool delegate(uint mapId) which)
    {
        import std.algorithm.comparison : max;
        import dmangos.cluster.ownership : IdKind;

        const saved = env.worldDatabase.loadInstances();
        foreach (r; saved.instances)
            if (which(r.map))
            {
                instances[r.id] = InstanceState(r.map, r.resetTime, env.unixTime);
                instances[r.id].data = r.data;
                instances[r.id].difficulty = cast(ubyte) r.difficulty;
                context.raise(IdKind.instance, r.id + 1);
                if (!env.settings.cluster.enabled) // its saved actors keep their GUIDs: the next summons count from above
                {
                    const highest = InstanceScript.highestSavedSummon(r.data);
                    if (highest >= temporaryCounterStart)
                        context.summonsMade = max(context.summonsMade, highest - temporaryCounterStart);
                }
            }
        foreach (b; saved.binds)
            if (auto state = b.instance in instances)
                if (which(state.mapId))
                {
                    if (b.group)
                        groupBinds.require(b.owner, null)[bindKey(state.mapId, state.difficulty)] = b.instance;
                    else
                        playerBinds.require(b.owner, null)[bindKey(state.mapId, state.difficulty)] = b.instance;
                }
        foreach (e; saved.extensions)
            if (const state = e.instance in instances)
                if (which(state.mapId) && (e.state == BindExtension.extended || e.state == BindExtension.expired))
                {
                    bindExtensions.require(e.guid, null)[e.instance] = cast(BindExtension) e.state;
                    const key = bindKey(state.mapId, state.difficulty);
                    if (e.state == BindExtension.expired && playerBinds.get(e.guid, null).get(key, 0) == e.instance)
                        playerBinds[e.guid].remove(key); // its row stays: it may be extended again
                }
        foreach (r; saved.respawns)
            if (auto state = r.instance in instances)
                if (which(state.mapId))
                {
                    if (r.gameObject)
                        state.usedUp[r.spawnGuid] = true;
                    else
                    {
                        state.dead[r.spawnGuid] = true;
                        if (!env.settings.cluster.enabled && r.spawnGuid >= temporaryCounterStart)
                            context.summonsMade = max(context.summonsMade, r.spawnGuid - temporaryCounterStart);
                        if (const spawn = spawnBook.creatureSpawnOf(r.spawnGuid))
                            if (deadCreatures.moltenCoreTrash(*spawn) && r.until > 0 && (!state.resetAt || r.until < state.resetAt))
                                state.trashRespawns[r.spawnGuid] = r.until;
                    }
                }
        foreach (chest; saved.chests)
            if (auto state = chest.instance in instances)
                if (which(state.mapId))
                    state.chests[chest.spawn] = chest;
        foreach (corpse; saved.corpses)
            if (auto state = corpse.instance in instances)
                if (which(state.mapId) && corpse.expiresAt > env.unixTime && corpse.spawn in state.dead)
                    state.corpses[corpse.spawn] = corpse;
        foreach (rune; saved.titanRunes)
            if (const state = rune.instance in instances)
                if (which(state.mapId))
                    titanRunes.restore(rune);
    }

    /**
     * A dungeon's copies are another node's now (its region moved): what this node knew of them goes
     * from memory (not from the database, which the new host reads). A copy with players in it stays
     * until they have moved on (`unloadEmptyInstances`).
     */
    package(dmangos.world) void dungeonLost(uint mapId)
    {
        if (battlegroundOfMap(mapId))
            context.battlegrounds.forgetMap(mapId);
        foreach (id; instances.keys)
            if (instances[id].mapId == mapId)
            {
                const m = instanceMaps.get(id, null);
                if (m is null || m.population == 0)
                    forgetInstance(id);
            }
    }

    /// This node hosts dungeon `mapId` now: its copies, binds and dead as the last host saved them.
    package(dmangos.world) void dungeonGained(uint mapId)
    {
        import dmangos.log : info;

        foreach (id; instances.keys)
            if (instances[id].mapId == mapId && instanceMaps.get(id, null) is null)
                forgetInstance(id);
        loadInstancesOf((uint m) => m == mapId);
        size_t count;
        foreach (ref state; instances)
            count += state.mapId == mapId;
        if (count)
            info!"cluster: dungeon map %s is hosted here now, with %s saved instances"(mapId, count);
    }

    /// The copies of dungeon `mapId` and their pending database actions for the next owner.
    package(dmangos.world) const(ubyte)[] dungeonCopiesOut(uint mapId, ushort next)
    {
        import dmangos.bytes : ByteWriter;
        import dmangos.log : info;
        import dmangos.world.instances.battlegroundstate : BattlegroundState;
        import dmangos.world.cluster.migration : encodeBundle;
        import std.algorithm.searching : canFind;

        ByteWriter w;
        ByteWriter deadlines;
        dbScripts.saveDungeonObjectDeadlines(mapId, deadlines); // before migrateOut removes the local objects and their timers
        uint[] ids;
        foreach (id, m; instanceMaps)
            if (instances.get(id, InstanceState.init).mapId == mapId && m.instanceId == id)
                ids ~= id;
        const bg = battlegroundOfMap(mapId);
        if (bg)
            foreach (copy; context.battlegrounds.all)
                if (copy.mapId == mapId && !ids.canFind(copy.instance))
                    ids ~= copy.instance; // its first player may still be acknowledging the world port
        w.put(cast(uint) ids.length);
        // Each script's state goes first, with its encounter's creatures still here to capture (a save held back
        // by its two-second pace would otherwise be lost): the next host makes the script from `instance.data`.
        foreach (id; ids)
            if (auto script = context.instanceScripts.get(id, null))
                script.saveNow();
        env.settleWrites();
        foreach (id; ids)
        {
            auto m = instanceMaps.get(id, null);
            const before = m is null ? 0 : m.objectCount - m.replicaCount;
            const bundle = m is null ? encodeBundle(null, null) : m.migrateOut((ulong) => true, next, &migrants.saveMigrant);
            w.put(id);
            w.put(cast(uint) bundle.length);
            w.putBytes(bundle);
            if (bg)
            {
                ByteWriter match;
                if (auto copy = context.battlegrounds.find(id))
                {
                    auto state = BattlegroundState(env.now(), writer: &match);
                    copy.transferState(state);
                    auto stored = instances.get(id, InstanceState.init);
                    state.transfer(stored.dead, stored.usedUp);
                    copy.transferPause(state);
                }
                w.put(cast(uint) match.data.length);
                w.putBytes(match.data);
            }
            info!"migration: instance %s of map %s leaves for node %s with %s objects"(id, mapId, next,
                m is null ? 0 : before - (m.objectCount - m.replicaCount));
        }
        dbScripts.saveDungeonScriptRuns(mapId, w, departing: true);
        w.putBytes(deadlines.data);
        return w.data;
    }

    /// A copy being made for `dungeonCopiesIn` (its script's `Restored` is not raised: its creatures come along).
    package(dmangos.world) bool copyArriving;

    /// The same object and match data used for a clean handoff, captured without releasing the live map.
    package(dmangos.world) const(ubyte)[] snapshotBattleground(Battleground copy)
    {
        import dmangos.world.instances.battlegroundstate : BattlegroundState;
        import dmangos.world.cluster.migration : encodeBundle;

        auto m = mapDir.existingMap(copy.mapId, copy.instance);
        const bundle = m is null ? encodeBundle(null, null) : m.snapshotObjects((MapObject object) {
            if (auto creature = cast(Creature) object)
                if (creature.meleeController || creature.totemOwner || creature.guardianOwner)
                    return Migrant.init;
            return migrants.saveMigratingObject(object, No.departing);
        });
        ByteWriter w, match;
        auto state = BattlegroundState(env.now(), writer: &match);
        copy.transferState(state, durableSnapshot: true);
        copy.transferPause(state);
        w.put(cast(uint) match.length);
        w.putBytes(match.data);
        w.put(cast(uint) bundle.length);
        w.putBytes(bundle);
        auto stored = instances.get(copy.instance, InstanceState.init);
        state.writer = &w;
        state.transfer(stored.dead, stored.usedUp);
        dbScripts.saveDungeonScriptRuns(copy.mapId, w, departing: false, copy.instance);
        dbScripts.saveDungeonObjectDeadlines(copy.mapId, w, copy.instance);
        return w.data;
    }

    package(dmangos.world) void restoreBattleground(uint mapId, uint id, const(ubyte)[] bytes, uint formatVersion = 3)
    {
        import dmangos.world.instances.battlegroundstate : BattlegroundState;

        auto r = ByteReader(bytes);
        auto match = ByteReader(r.readBytes(r.read!uint));
        const bundle = r.readBytes(r.read!uint);
        auto stored = InstanceState(mapId, 0, env.unixTime);
        auto state = BattlegroundState(env.now(), reader: &r);
        state.transfer(stored.dead, stored.usedUp);
        auto copy = context.battlegrounds.restore(id, battlegroundOfMap(mapId), match, formatVersion);
        auto matchState = BattlegroundState(env.now(), reader: &match);
        copy.transferPause(matchState);
        instances[id] = stored;
        restoreDungeonCopy(mapId, id, bundle);
        dbScripts.restoreDungeonScriptRuns(mapId, r);
        dbScripts.restoreDungeonObjectDeadlines(mapId, r);
        copy.recoveredAfterCrash();
    }

    /// What `dungeonCopiesOut` sent: each copy made here and its objects as they were.
    package(dmangos.world) void dungeonCopiesIn(uint mapId, const(ubyte)[] copies)
    {
        import dmangos.bytes : ByteReader;
        import dmangos.log : info;
        import dmangos.world.instances.battlegroundstate : BattlegroundState;

        if (copies.length < 4)
            return;
        auto r = ByteReader(copies);
        const bg = battlegroundOfMap(mapId);
        foreach (_; 0 .. r.read!uint)
        {
            const id = r.read!uint;
            const bundle = r.readBytes(r.read!uint);
            if (bg)
            {
                const match = r.readBytes(r.read!uint);
                if (!match.length)
                    continue;
                auto reader = ByteReader(match);
                auto copy = context.battlegrounds.restore(id, bg, reader);
                auto stored = InstanceState(mapId, 0, env.unixTime);
                auto state = BattlegroundState(env.now(), reader: &reader);
                state.transfer(stored.dead, stored.usedUp);
                copy.transferPause(state);
                instances[id] = stored;
            }
            if (id !in instances)
                continue; // reset meanwhile
            info!"migration: instance %s of map %s arrived with %s objects"(id, mapId,
                restoreDungeonCopy(mapId, id, bundle));
        }
        if (!r.empty) // older owners sent only the copy/object pairs
        {
            dbScripts.restoreDungeonScriptRuns(mapId, r);
            dbScripts.restoreDungeonObjectDeadlines(mapId, r);
        }
    }

    package size_t restoreDungeonCopy(uint mapId, uint id, const(ubyte)[] bundle)
    {
        import dmangos.world.objects.gameobject : GameObject;

        Map m;
        {
            copyArriving = true;
            scope (exit) copyArriving = false;
            m = mapDir.map(mapId, id);
        }
        const before = m.objectCount - m.replicaCount;
        const bg = battlegroundOfMap(mapId);
        auto copy = bg ? context.battlegrounds.find(id) : null;
        ArrivedObject[] arrived;
        m.migrateIn(bundle, (const ref Migrant migrant) {
            auto object = migrants.restoreWorldMigrant(migrant, m);
            if (auto creature = cast(Creature) object)
            {
                creature.instanceId = id;
                // A clean transfer's player can still be waiting for the old owner's writes.
                if (!bg && creature.alive)
                    recovery.waitForCombatPlayer(creature);
            }
            else if (auto go = cast(GameObject) object)
            {
                if (copy !is null && go.spawn.battlegroundPowerUp
                    && !copy.powerUpAvailable(go.spawn.guid, fromCheckpoint: true))
                    return null;
                go.instanceId = id;
            }
            if (object !is null)
                arrived ~= ArrivedObject(object.guid, migrant.kind);
            return object;
        });
        if (recovery.ownsDungeonFights(m))
            recovery.restoreDungeonFights(m, clean: true);
        const restored = m.objectCount - m.replicaCount - before;
        if (copy !is null)
            copy.reconcilePowerUps(m);
        copyObjectsArrived(id, arrived);
        return restored;
    }

    package static struct ArrivedObject
    {
        ulong guid;
        MigrantKind kind;
    }

    /**
     * A copy's objects came in from another node: its script, made afresh from `instance.data`, learns them as it
     * would from their cells loading (`CreatureLoaded`, `ObjectLoaded`), so the doors and bosses it holds by
     * reference answer again. A summon is told only if the encounter keeps it in its checkpoint, as when it comes
     * back from one (`InstanceScript.restorePendingSummons`).
     */
    package void copyObjectsArrived(uint id, const(ArrivedObject)[] arrived)
    {
        import dmangos.scripting.api : CreatureLoaded, EntityRef, ObjectLoaded;

        auto script = context.instanceScripts.get(id, null);
        if (script is null)
            return;
        foreach (object; arrived)
        {
            const entity = EntityRef(object.guid);
            final switch (object.kind)
            {
            case MigrantKind.creature:
                script.raise(CreatureLoaded(entity));
                break;
            case MigrantKind.gameObject:
                script.raise(ObjectLoaded(entity));
                break;
            case MigrantKind.summonedCreature:
                if (script.keepsCheckpoint(entity))
                    script.raise(CreatureLoaded(entity, true));
                break;
            case MigrantKind.summonedGameObject:
                if (script.keepsCheckpoint(entity))
                    script.raise(ObjectLoaded(entity));
                break;
            case MigrantKind.none, MigrantKind.creatureRespawn, MigrantKind.gameObjectRespawn, MigrantKind.scriptRun:
                break;
            }
        }
    }

    /// An instance gone from this node's memory only (another node hosts it).
    package void forgetInstance(uint id)
    {
        foreach (ref extensions; bindExtensions)
            extensions.remove(id);
        instances.remove(id);
        titanRunes.forget(id);
        dropInstanceMap(id);
        foreach (ref binds; playerBinds)
            foreach (mapId, instance; binds.dup)
                if (instance == id)
                    binds.remove(mapId);
        foreach (ref binds; groupBinds)
            foreach (mapId, instance; binds.dup)
                if (instance == id)
                    binds.remove(mapId);
    }

    /// Whether creature spawn `spawnGuid` is dead in instance `instance`.
    bool deadInInstance(uint instance, uint spawnGuid)
    {
        if (auto state = instance in instances)
            return (spawnGuid in state.dead) !is null;
        return false;
    }

    /**
     * 3.3.5a: the encounters done in copy `instance`, a bit each (`DungeonEncounter.dbc`'s): those credited by a
     * creature's death or an instance script's completion credit.
     */
    uint encountersDone(uint instance)
    {
        static if (isWotlk)
        {
            import std.algorithm.searching : canFind;
            import dmangos.world.instances.scripthost : scriptedEncountersDone;

            if (const state = instance in instances)
            {
                uint mask = scriptedEncountersDone(state.data);
                // A heroic raid without rows of its own (Icecrown, the Ruby Sanctum) has those of its size.
                uint listed = state.difficulty;
                if (!env.clientData.dungeonEncounters.rows.canFind!(r => r.mapId == state.mapId && r.difficulty == listed))
                    listed &= 1;
                if (const bosses = state.mapId in env.worldData.encounterCreatureById)
                    foreach (ref row; env.clientData.dungeonEncounters.rows)
                        if (row.mapId == state.mapId && row.difficulty == listed && row.bit < 32)
                            if (const boss = row.id in *bosses)
                                if (entryKilledInInstance(instance, *boss))
                                    mask |= 1u << row.bit;
                return mask;
            }
        }
        return 0;
    }

    /**
     * 3.3.5a: whether `player`, come into copy `instance` of `mapId`, is asked before it is saved to it: a copy with a
     * lockout (a raid's, a locked heroic dungeon's) with encounters done, to which it is not bound yet.
     */
    bool asksBeforeBinding(ulong player, uint mapId, uint instance)
    {
        const state = instance in instances;
        if (!isWotlk || state is null || !state.resetAt || bindKey(mapId, state.difficulty) in playerBinds.get(player, null))
            return false;
        return encountersDone(instance) != 0;
    }

    package(dmangos.world) bool entryKilledInInstance(uint instance, uint entry)
    {
        if (auto state = instance in instances)
            foreach (guid; state.dead.byKey)
                if (const idx = guid in spawnBook.spawnIndex)
                    if (env.worldData.creatureSpawns[*idx].entry == entry)
                        return true;
        return false;
    }

    package(dmangos.world) void respawnKilledInCopy(Map map, uint entry, uint spawnGuid)
    {
        // A named placement can also be absent after transforming or despawning alive.
        if (spawnGuid)
        {
            const spawn = spawnBook.creatureSpawnOf(spawnGuid);
            if (spawn is null || spawn.map != map.id || spawn.entry != entry
                || !(spawn.spawnMask & (1 << map.difficulty)) || !map.cellLoaded(cellKeyAt(spawn.x, spawn.y))) return;
            auto current = map.creatureAt(makeGuid(HighGuid.unit, entry, spawnGuid));
            if (current is null || !current.alive) spawnBook.respawnInCopy(map, spawn, current);
            return;
        }
        if (auto state = map.instanceId in instances)
            foreach (guid; state.dead.keys)
                if (const idx = guid in spawnBook.spawnIndex)
                {
                    const spawn = &env.worldData.creatureSpawns[*idx];
                    if (spawn.entry == entry)
                        spawnBook.respawnInCopy(map, spawn, cast(Creature) map.findObject(makeGuid(HighGuid.unit, entry, guid)));
                }
    }

    /// The instances that are made.
    @property size_t instanceCount() const
    {
        return instances.length;
    }

    package(dmangos.world) bool groupSpawnAllowed(Map where, uint type, uint guid)
    {
        if (const gate = guid in env.worldData.spawnConditions[type])
            return where !is null && context.mapConditionMet(where, gate.condition)
                && (!gate.expression || context.worldStateExpressionMet(where, gate.expression));
        return true;
    }

    /// Activate or retire conditional placements in owned, already-loaded cells.
    package(dmangos.world) void refreshConditionalSpawns()
    {
        void refresh(Map where)
        {
            const selected = where.id in env.worldData.conditionalSpawns;
            if (selected is null)
                return;
            const instance = where.instanceId;
            foreach (index; selected.creatures)
            {
                const spawn = &env.worldData.creatureSpawns[index];
                const home = cellKeyAt(spawn.x, spawn.y);
                if (!where.cellLoaded(home))
                    continue;
                const guid = makeGuid(HighGuid.unit, spawn.entry, spawn.guid);
                auto alive = where.creatureAt(guid);
                if (!groupSpawnAllowed(where, 0, spawn.guid))
                {
                    if (alive !is null && alive.alive && (alive.ai is null || !alive.ai.inCombat))
                        where.removeObject(guid);
                    continue;
                }
                if (alive !is null || (instance ? deadInInstance(instance, spawn.guid)
                        : deadCreatures.awaitingRespawn(spawn.guid) || loans.creatureOnLoan(spawn.guid))
                    || !calendar.creatureInEvents(spawn.guid) || !spawnBook.spawner.upInPool(PoolMember.Kind.creature, spawn.guid))
                    continue;
                if (auto creature = spawnBook.creatureFactory.make(spawn, 0, where.difficulty))
                {
                    creature.instanceId = instance;
                    where.addObject(creature);
                    links.queueLinked(where.id, instance, creature);
                }
            }
            foreach (index; selected.objects)
            {
                const ref spawn = env.worldData.gameObjectSpawns[index];
                if (!where.cellLoaded(cellKeyAt(spawn.x, spawn.y)))
                    continue;
                const guid = makeGuid(HighGuid.gameObject, spawn.entry, spawn.guid);
                auto present = cast(GameObject) where.findObject(guid);
                if (!groupSpawnAllowed(where, 1, spawn.guid))
                {
                    if (present !is null)
                        where.removeObject(guid);
                }
                else if (present is null)
                {
                    if (!instance)
                    {
                        if (auto object = spawnBook.spawner.gameObject(spawn))
                            where.addObject(object);
                        continue;
                    }
                    if (auto object = spawnGameObjectInCopy(where.id, instance, spawn))
                    {
                        where.addObject(object);
                        if (auto script = context.instanceScripts.get(instance, null))
                            script.raise(imported!"dmangos.scripting.api".ObjectLoaded(EntityRef(object.guid)));
                    }
                }
            }
        }
        foreach (where; context.maps)
            refresh(where);
        foreach (where; instanceMaps)
            refresh(where);
    }

    /// A cell of an instance loading: the cell's spawns but those killed or used up in it.
    package(dmangos.world) MapObject[] spawnCellIn(uint mapId, uint instance, ulong cell)
    {
        import dmangos.world.objects.gameobject : GameObject;

        auto state = instance in instances;
        auto script = context.instanceScripts.get(instance, null);
        // A battleground's copy: only the spawns of its events now.
        auto copy = battlegroundOfMap(mapId) ? context.battlegrounds.find(instance) : null;
        MapObject[] spawned;
        if (auto cells = mapId in env.worldData.creatureCells)
            foreach (index; (*cells).get(cell, null))
            {
                if (state !is null && env.worldData.creatureSpawns[index].guid in state.dead)
                    continue;
                if (const tracking = instance in recovery.dungeonFights)
                    if (const fight = env.worldData.creatureSpawns[index].guid in *tracking)
                        if (instanceMaps[instance].creatureAt(fight.guid) !is null)
                            continue;
                if (script !is null && script.restoringEntity(EntityRef(makeGuid(HighGuid.unit,
                    env.worldData.creatureSpawns[index].entry, env.worldData.creatureSpawns[index].guid))))
                    continue;
                if (!calendar.creatureInEvents(env.worldData.creatureSpawns[index].guid)
                        || !groupSpawnAllowed(mapDir.existingMap(mapId, instance), 0, env.worldData.creatureSpawns[index].guid)
                        || !spawnBook.spawner.upInPool(PoolMember.Kind.creature, env.worldData.creatureSpawns[index].guid))
                    continue;
                if (copy !is null && !copy.spawnAllowed(env.worldData.creatureSpawns[index].guid in env.worldData.creatureBattleEvents))
                    continue;
                if (spawnBook.cantSpawnWhileBossDead(env.worldData.creatureSpawns[index], state))
                    continue;
                const difficulty = state !is null ? state.difficulty : 0; // (its difficulty's spawns and templates)
                if ((env.worldData.creatureSpawns[index].spawnMask & (1 << difficulty)) == 0)
                    continue;
                if (auto creature = spawnBook.creatureFactory.make(&env.worldData.creatureSpawns[index], 0, difficulty))
                {
                    creature.instanceId = instance;
                    spawned ~= creature;
                    links.queueLinked(mapId, instance, creature);
                }
            }
        if (auto cells = mapId in env.worldData.gameObjectCells)
            foreach (index; (*cells).get(cell, null))
                if (auto go = spawnGameObjectInCopy(mapId, instance, env.worldData.gameObjectSpawns[index]))
                    spawned ~= go;
        if (script !is null)
        {
            import std.algorithm.searching : canFind;
            import dmangos.scripting.api : CreatureLoaded, EntityRef, ObjectLoaded;

            script.loading = spawned;
            foreach (object; spawned)
                if (cast(Creature) object)
                    script.raise(CreatureLoaded(EntityRef(object.guid)));
                else
                    script.raise(ObjectLoaded(EntityRef(object.guid)));
            if (script.loading.length != spawned.length)
                foreach (object; spawned)
                    if (auto go = cast(GameObject) object)
                        if (!script.loading.canFind(object))
                            context.scripts.destroy(go.behaviour);
            spawned = script.loading;
            script.loading = null;
        }
        return spawned;
    }

    /// The world states dungeon copy `instance`'s script set (`SMSG_INIT_WORLD_STATES`); none for no copy or script.
    package(dmangos.world) uint[2][] worldStatesOfCopy(uint instance)
    {
        auto script = context.instanceScripts.get(instance, null);
        return script is null ? null : script.worldStates;
    }

    package GameObject spawnGameObjectInCopy(uint mapId, uint instance, const ref GameObjectSpawn spawn)
    {
        if (auto script = context.instanceScripts.get(instance, null))
            if (script.restoringEntity(EntityRef(makeGuid(HighGuid.gameObject, spawn.entry, spawn.guid))))
                return null;
        const state = instance in instances;
        const reward = state is null ? null : spawn.guid in state.chests;
        if ((spawn.spawnMask & (1 << (state !is null ? state.difficulty : 0))) == 0) // (the copy's difficulty's)
            return null;
        if ((spawn.respawnSeconds < 0 && reward is null) || (state !is null && spawn.guid in state.usedUp)
            || !calendar.gameObjectInEvents(spawn.guid) || !groupSpawnAllowed(mapDir.existingMap(mapId, instance), 1, spawn.guid))
            return null;
        auto copy = battlegroundOfMap(mapId) ? context.battlegrounds.find(instance) : null;
        const available = copy !is null && spawn.battlegroundPowerUp ? copy.powerUpAvailable(spawn.guid)
            : spawnBook.spawner.upInPool(PoolMember.Kind.gameObject, spawn.guid);
        const event = spawn.guid in env.worldData.gameObjectBattleEvents;
        if (!available || (copy !is null && !copy.spawnAllowed(event)))
            return null;
        auto go = spawnBook.objectFactory.make(spawn);
        go.instanceId = instance;
        if (reward !is null && !objectRespawns.restoreReward(go, *reward))
        {
            context.scripts.destroy(go.behaviour);
            return null;
        }
        if (copy !is null && event !is null && (*event)[0] == 254 && copy.doorsOpen)
            go.setDoorOpen(open: true);
        return go;
    }

    /// After `Instance.UnloadDelay` empty, an instance's map is unloaded, and its binds go with it.
    package(dmangos.world) void unloadEmptyInstances(MonoTime now)
    {
        import core.time : seconds;
        import dmangos.log : info;

        uint[] gone, elsewhere;
        const time = env.unixTime;
        foreach (id, ref state; instances)
        {
            const m = instanceMaps.get(id, null);
            if (m !is null && m.population > 0)
            {
                state.emptySince = MonoTime.init;
                continue;
            }
            if (!hostsDungeon(state.mapId))
            {
                elsewhere ~= id; // another node's (or nobody's yet): it saves and resets its copies, not this one
                continue;
            }
            if (battlegroundOfMap(state.mapId))
                continue; // a battleground's copy closes when it is over and empty (`dmangos.world.instances.battleground`)
            if (state.emptySince == MonoTime.init)
                state.emptySince = now;
            if (state.resetAt && time >= state.resetAt)
                gone ~= id; // a raid's reset time: empty (its players were sent out), it goes now
            else if (now - state.emptySince >= env.settings.instanceUnloadDelay.seconds)
            {
                // A raid copy outlives its emptiness until its reset (only its map goes); a dungeon's resets.
                if (state.resetAt && time < state.resetAt)
                    dropInstanceMap(id, keep: true);
                else
                    gone ~= id;
            }
        }
        foreach (id; elsewhere)
            forgetInstance(id);
        foreach (id; gone)
        {
            if (instances[id].resetAt && carriedPastReset(id))
                continue;
            info!"instance %s of map %s reset: empty for %s seconds"(id, instances[id].mapId, env.settings.instanceUnloadDelay);
            resetInstance(id);
        }
    }

    /**
     * 3.3.5a: copy `id`, empty, has come to its reset. Patch 3.2.0: "players can now extend an instance ID on an
     * individual basis"; "existing or recently expired IDs can be extended". A player's extended bind to it goes on
     * as an ordinary one till the next reset; an ordinary one expires (it locks no more, but may still be extended
     * till then); an expired one goes, as do the groups' binds. The copy, its dead with it, goes on while anyone is
     * bound to it, expired or not: true then (as TrinityCore 3.3.5's `InstanceSaveManager::_ResetSave`).
     */
    private bool carriedPastReset(uint id)
    {
        import dmangos.log : info;

        if (!extendsLocks)
            return false;
        auto state = id in instances;
        const key = bindKey(state.mapId, state.difficulty);
        ulong[] lapsed; // expired, or bound to another copy since
        foreach (player, ref extensions; bindExtensions)
            if (id in extensions && playerBinds.get(player, null).get(key, 0) != id)
                lapsed ~= player;
        bool kept;
        foreach (player, ref binds; playerBinds)
            if (binds.get(key, 0) == id)
            {
                kept = true;
                const extended = extensionOf(player, id) == BindExtension.extended;
                if (!extended)
                    binds.remove(key);
                setExtension(player, id, extended ? BindExtension.normal : BindExtension.expired);
            }
        foreach (player; lapsed)
        {
            bindExtensions[player].remove(id);
            env.worldDatabase.deleteInstanceBind(cast(uint) player, id);
        }
        foreach (ref binds; groupBinds)
            foreach (k, instance; binds.dup)
                if (instance == id)
                    binds.remove(k);
        env.worldDatabase.deleteGroupInstanceBinds(id);
        if (!kept)
            return false;
        state.resetAt = raidResetAt(state.mapId);
        env.worldDatabase.saveInstance(id, state.mapId, state.resetAt, state.difficulty);
        dropInstanceMap(id, keep: true);
        info!"instance %s of map %s carried on past its reset by its players' binds, till %s"(id, state.mapId,
            state.resetAt);
        return true;
    }

    /// 3.3.5a: whether the player's bind to copy `instance` is extended, expired or neither.
    BindExtension extensionOf(ulong player, uint instance)
    {
        return bindExtensions.get(player, null).get(instance, BindExtension.normal);
    }

    /// 3.3.5a: the copies to which the player's binds have expired (`BindExtension.expired`).
    uint[] expiredBindsOf(ulong player)
    {
        uint[] found;
        foreach (instance, how; bindExtensions.get(player, null))
            if (how == BindExtension.expired)
                found ~= instance;
        return found;
    }

    /**
     * 3.3.5a: the player extends its saved ID of map `mapId` at `difficulty`, or takes the extension back
     * (`CMSG_SET_SAVED_INSTANCE_EXTEND`, patch 3.2.0): a bind with a lockout extended (it outlasts the next reset)
     * or ordinary again; an expired one, extended, locks again till the next reset (as TrinityCore 3.3.5's
     * `HandleSetSavedInstanceExtend`). False if it has no such bind.
     */
    bool extendLock(ulong player, uint mapId, ubyte difficulty, bool extend)
    {
        if (!extendsLocks)
            return false;
        const key = bindKey(mapId, difficulty);
        if (const id = playerBinds.get(player, null).get(key, 0))
        {
            const state = id in instances;
            if (state is null || !state.resetAt)
                return false; // no lockout to extend
            setExtension(player, id, extend ? BindExtension.extended : BindExtension.normal);
            return true;
        }
        if (extend)
            foreach (id; expiredBindsOf(player))
                if (const state = id in instances)
                    if (bindKey(state.mapId, state.difficulty) == key)
                    {
                        playerBinds.require(player, null)[key] = id;
                        setExtension(player, id, BindExtension.normal);
                        return true;
                    }
        return false;
    }

    private void setExtension(ulong player, uint instance, BindExtension how)
    {
        if (how == BindExtension.normal)
        {
            if (auto extensions = player in bindExtensions)
                (*extensions).remove(instance);
        }
        else
            bindExtensions.require(player, null)[instance] = how;
        env.worldDatabase.saveBindExtension(cast(uint) player, instance, how);
    }

    /**
     * The player (or, its group's leader, the group) resets its dungeons: each copy of a dungeon (not a
     * raid) it is bound to, hosted here, with nobody in it, is reset (`reset`); one with players inside
     * is not (`busy`). By map.
     */
    void resetDungeonsOf(ulong player, out uint[] reset, out uint[] busy)
    {
        import dmangos.log : info;

        foreach (key, id; resettable(player))
        {
            const mapId = key & ~difficultyBits;
            if (auto m = instanceMaps.get(id, null))
                if (m.population > 0)
                {
                    busy ~= mapId;
                    continue;
                }
            info!"instance %s of map %s reset by its owner"(id, mapId);
            resetInstance(id);
            reset ~= mapId;
        }
    }

    /// Whether the player has a dungeon it may reset (`resetDungeonsOf`): the client offers the reset then.
    bool ownsResettable(ulong player)
    {
        return resettable(player).length > 0;
    }

    /**
     * The copies the player may reset, by bind (its map, and `heroicBind`): alone, its own; as a group's leader, the
     * group's; each copy of a dungeon (not a raid) hosted here and without a reset time of its own (a locked heroic
     * copy has one).
     */
    private uint[uint] resettable(ulong player)
    {
        uint[uint]* binds;
        if (auto group = context.groups.of(player))
        {
            if (group.leader != player)
                return null;
            binds = group.leader in groupBinds;
        }
        else
            binds = player in playerBinds;
        if (binds is null)
            return null;
        uint[uint] found;
        foreach (key, id; *binds)
        {
            const mapId = key & ~difficultyBits;
            const entry = env.clientData.maps.lookup(mapId);
            if (entry !is null && (!entry.isRaid || delayedRaidBind) && hostsDungeon(mapId) && !instanceResetAt(id))
                found[key] = id;
        }
        return found;
    }

    /// An instance gone for good: its map, state, saved rows and binds.
    void resetInstance(uint id)
    {
        foreach (ref extensions; bindExtensions)
            extensions.remove(id);
        instances.remove(id);
        titanRunes.forget(id);
        dropInstanceMap(id);
        env.worldDatabase.deleteInstance(id);
        foreach (ref binds; playerBinds)
            foreach (mapId, instance; binds.dup)
                if (instance == id)
                    binds.remove(mapId);
        foreach (ref binds; groupBinds)
            foreach (mapId, instance; binds.dup)
                if (instance == id)
                    binds.remove(mapId);
    }

    /**
     * A copy's map goes from memory (unloaded, reset, shut down, another node's now): its scripts too. `keep`: the
     * copy goes on (unloaded or shut down, its objects still here), so its script saves its state first.
     */
    package(dmangos.world) void dropInstanceMap(uint id, bool keep = false)
    {
        if (keep)
            if (auto script = context.instanceScripts.get(id, null))
                script.saveNow();
        recovery.dungeonFights.remove(id);
        recovery.pendingDungeonFights.remove(id);
        if (auto m = instanceMaps.get(id, null))
            m.forEachObject((MapObject o) => context.objectGone(m, o));
        instanceMaps.remove(id);
        if (auto script = id in context.instanceScripts)
        {
            script.release();
            context.instanceScripts.remove(id);
        }
    }

    /// The instance's map if it is loaded, else null.
    Map instanceMap(uint id)
    {
        return instanceMaps.get(id, null);
    }

    /// The player's binds: map id -> instance.
    const(uint[uint]) bindsOf(ulong player)
    {
        return playerBinds.get(player, null);
    }

    /// Takes a player's bind to map `mapId` (a bind key: `bindKey`) away.
    void revokeBind(ulong player, uint mapId)
    {
        if (auto binds = player in playerBinds)
            if (auto instance = mapId in *binds)
            {
                env.worldDatabase.deleteInstanceBind(cast(uint) player, *instance);
                (*binds).remove(mapId);
            }
    }

    /// Shuts an instance down: its map goes (its state stays); false if it was not loaded.
    bool shutdownInstance(uint id)
    {
        auto m = instanceMaps.get(id, null);
        if (m is null)
            return false;
        dropInstanceMap(id, keep: true);
        return true;
    }
}
