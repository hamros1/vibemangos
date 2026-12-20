/**
 * A dungeon copy's script (docs/SCRIPTING.md): one per copy whose `instance_template.ScriptName` a
 * script serves. The world tells it of the copy's creatures and objects as they load and of the
 * creatures that die there; after every event its state is saved in the copy's `instance.data`, so
 * it outlives a restart and goes with the dungeon when another node comes to host it.
 */
module dmangos.world.instances.scripthost;

import dmangos.bytes : ByteReader, ByteWriter;
import dmangos.clientversion : isWotlk;
import dmangos.log : info;
import dmangos.scripting.api;
import dmangos.world.character.inventory : Item;
import dmangos.scripting.registry : KindInfo, ScriptHandle, ScriptKind, ScriptRuntime;
import std.meta : staticIndexOf;
import dmangos.world.creatures.creature : Creature, TempSpawnType;
import dmangos.world.core.context : WorldContext;
import dmangos.world.objects.movement : Position;
import dmangos.world.objects.gameobject : GameObject;
import dmangos.world.objects.instancefleet : InstanceVessel;
import dmangos.world.data.clientdata : ClientData;
import dmangos.world.data.database : InstanceChestRecord;
import dmangos.world.core.map : Map, MapObject;
import dmangos.world.spells.difficulty : hasScriptAura, removeScriptAura;
import dmangos.world.cluster.migration : Migrant, MigrantKind, decodeBundle, encodeBundle;

/// What `instance.data` starts with when a dungeon script wrote it.
enum string instanceDataPrefix = "dmangos-script:";
private enum string encounterMaskPrefix = ":encounters1:";
private enum string instanceSummonPrefix = ":summons1:";
private enum string instanceScriptRunsPrefix = ":steps1:";

/// The script bytes from a row written by a dungeon script, including older rows without summons.
package(dmangos.world) ubyte[] instanceScriptBytes(string data)
{
    import std.algorithm.searching : findSplit;

    return fromHex(data[instanceDataPrefix.length .. $].findSplit(":")[0]);
}

/// The completed encounter bits from a saved 3.3.5a instance, before the map has loaded.
package(dmangos.world) uint scriptedEncountersDone(string data)
{
    import std.algorithm.searching : findSplit;
    import std.conv : ConvException, to;

    const part = data.findSplit(encounterMaskPrefix)[2].findSplit(":")[0];
    if (!part.length || part.length > 10)
        return 0;
    try
        return to!uint(part);
    catch (ConvException e)
        return 0;
}

/// See the module documentation. It is also the core's side of the script's context.
final class InstanceScript : InstanceHost
{
    private
    {
        ScriptRuntime runtime;
        ScriptHandle handle;
        void delegate(string data, bool checkpoint, const(InstanceChestRecord)[] rewards) persist;
        string saved;
        InstanceChestRecord[] earnedRewards;
        uint id, mapId;
        bool world; // a continent's script (`@world`), kept in memory only
        EntityRef[] durableSummons;
        Migrant[] pendingSummons;
        bool summonsPending;
        int sinceSummonSave;
        const(uint)[] durableScripts;
        const(ubyte)[] pendingScriptRuns;
        uint[uint] worldStates_; // what its script set (`InstanceContext.worldState`), in memory only
        InstanceVessel[ulong] ships;
    }

    /// The copy's map, once it is made.
    Map map;

    /// Its script for a game master (`.debug script`): name, struct, fields.
    string[] inspect()
    {
        return runtime is null ? null : runtime.inspect(handle);
    }

    /// Objects of a cell being loaded, not on the map yet (a door opened now is open when it appears).
    MapObject[] loading;

    /// The world's creatures (summons); null in tests without one.
    import dmangos.world.core.worldenvironment : WorldEnvironment;
    private WorldEnvironment env; /// what it runs on: data, settings, time, database
    import dmangos.world.core.idsource : IdSource;
    private IdSource ids; /// new ids
    WorldContext context;
    private import std.typecons : Rebindable;
    private Rebindable!(const ClientData) clientData;
    private uint delegate() shipClock;
    private long delegate() calendarClock;
    uint delegate(uint) outdoorPvpState;

    /// Map services available to this script once its copy has been opened.
    void attachTo(Map opened, WorldContext world, const ClientData client, uint delegate() clock, long delegate() calendar)
    {
        map = opened;
        context = world;
        this.env = world;
        this.ids = world;
        clientData = client;
        shipClock = clock;
        calendarClock = calendar;
    }

    /// Read-only capture and cold restore of creatures that the encounter opted to checkpoint.
    Migrant delegate(EntityRef) captureSummon;
    MapObject delegate(const ref Migrant) restoreSummon;
    const(ubyte)[] delegate(const(uint)[]) captureScriptRuns;
    void delegate(const(ubyte)[]) restoreScriptRuns;
    void delegate(uint, EntityRef, EntityRef) startDatabaseEvent;

    /// A `Signal` for a game object's script (`InstanceContext.signal` to an object).
    bool delegate(GameObject go, Map map, EntityRef from, uint id, int value) signalObject;

    /// Puts the dungeon's game objects of an entry in the world (`InstanceContext.spawnObjects`).
    uint delegate(Map map, uint entry, uint despawnSeconds, Location near, float range) spawnObjects;

    /// Whether an entry is in this copy's persisted creature deaths.
    bool delegate(uint instance, uint entry) entryKilled;
    bool delegate(uint instance, ulong guid) spawnKilled;
    void delegate(Map map, uint entry, uint spawnGuid) respawnKilled;
    void delegate(uint instance, Map map) bindPlayers;


    /// Puts the game object of a spawn of `entry` on the copy's map in the world for `seconds` (0: for
    /// good); false if there is none (`WorldContext` sets it).
    bool delegate(Map map, uint entry, uint seconds) respawnObjectOf;

    /// A game object of `entry` (no spawn of the map's) put at `at` for `seconds` (0: for good); null if
    /// there is no such object (`WorldContext` sets it).
    GameObject delegate(Map map, uint entry, Location at, uint seconds) summonObjectAt;

    /**
     * The script `name` for copy `id` of `mapId`, its state read from `data` (`instance.data`);
     * `persist` writes its state back. Null if no script serves `name`.
     */
    static InstanceScript make(ScriptRuntime runtime, string name, uint id, uint mapId, string data,
        void delegate(string data, bool checkpoint, const(InstanceChestRecord)[] rewards) persist,
        scope EntityRef delegate(MigrantKind, uint) nativeSpawn,
        scope bool delegate(uint) defeated)
    {
        if (runtime is null || !runtime.serves(ScriptKind.instance, name))
            return null;
        auto script = new InstanceScript;
        script.runtime = runtime;
        script.handle = runtime.create(ScriptKind.instance, name);
        script.persist = persist;
        script.id = id;
        script.mapId = mapId;
        script.saved = data;
        script.completeMask = scriptedEncountersDone(data);
        if (data.length > instanceDataPrefix.length && data[0 .. instanceDataPrefix.length] == instanceDataPrefix)
        {
            auto bytes = instanceScriptBytes(data);
            auto r = ByteReader(bytes);
            if (runtime.load(script.handle, r))
            {
                script.fromSave = true;
                script.loadCreatures(data, nativeSpawn, defeated);
                script.loadScriptRuns(data);
            }
            else
                info!"instance %s: the saved state of script %s has another layout; it starts afresh"(id, name);
        }
        return script;
    }

    private void loadCreatures(string data, scope EntityRef delegate(MigrantKind, uint) nativeSpawn,
        scope bool delegate(uint) defeated)
    {
        import std.algorithm.searching : findSplit;
        import dmangos.world.creatures.creature : CreatureSpawn;
        import dmangos.world.objects.gameobject : GameObjectSpawn;
        import dmangos.world.objects : HighGuid, makeGuid;
        import dmangos.serialization : deserialize;
        import dmangos.log : warning;

        const section = data.findSplit(instanceSummonPrefix)[2].findSplit(":")[0];
        if (!section.length)
            return;
        try
        {
            ulong[] cells;
            Migrant[] saved;
            decodeBundle(fromHex(section), cells, saved);
            EntityRef[] refs;
            Migrant[] accepted;
            foreach (ref migrant; saved)
            {
                EntityRef object;
                if (migrant.kind == MigrantKind.creature || migrant.kind == MigrantKind.gameObject)
                    object = nativeSpawn(migrant.kind, migrant.spawn);
                else if (migrant.kind == MigrantKind.summonedCreature)
                {
                    if (defeated(migrant.spawn))
                        continue;
                    auto r = ByteReader(migrant.state);
                    const spawn = deserialize!CreatureSpawn(r);
                    object = EntityRef(makeGuid(HighGuid.unit, spawn.entry, spawn.guid));
                }
                else if (migrant.kind == MigrantKind.summonedGameObject)
                {
                    auto r = ByteReader(migrant.state);
                    const spawn = deserialize!GameObjectSpawn(r);
                    object = EntityRef(makeGuid(HighGuid.gameObject, spawn.entry, spawn.guid));
                }
                if (object)
                {
                    refs ~= object;
                    accepted ~= migrant;
                }
            }
            durableSummons = refs;
            pendingSummons = accepted;
        }
        catch (Exception error)
            warning!"instance %s: could not load its encounter creatures: %s"(id, error.msg);
    }

    /**
     * The highest temporary GUID counter among the summons a copy's saved state (`instance.data`) keeps: a standalone
     * server's next summons count from above it, or one made before a player returns to the copy could take the
     * GUID of a saved actor. 0 if it keeps none.
     */
    static uint highestSavedSummon(string data)
    {
        import std.algorithm.searching : findSplit;

        const section = data.findSplit(instanceSummonPrefix)[2].findSplit(":")[0];
        uint highest;
        if (!section.length)
            return highest;
        try
        {
            ulong[] cells;
            Migrant[] saved;
            decodeBundle(fromHex(section), cells, saved);
            foreach (ref migrant; saved)
                if ((migrant.kind == MigrantKind.summonedCreature || migrant.kind == MigrantKind.summonedGameObject)
                    && migrant.spawn > highest)
                    highest = migrant.spawn;
        }
        catch (Exception)
            return 0;
        return highest;
    }

    private void loadScriptRuns(string data)
    {
        import dmangos.log : warning;
        import std.algorithm.searching : findSplit;

        const section = data.findSplit(instanceScriptRunsPrefix)[2];
        if (!section.length)
            return;
        try
        {
            auto reader = ByteReader(fromHex(section));
            uint[] ids;
            foreach (_; 0 .. reader.read!ubyte)
                ids ~= reader.read!uint;
            durableScripts = ids;
            pendingScriptRuns = reader.readBytes(reader.remaining()).dup;
        }
        catch (Exception error)
            warning!"instance %s: could not read the saved database script steps: %s"(id, error.msg);
    }

    /// Whether its state was read from `instance.data` (and `restored` has not been called since).
    bool fromSave;

    /// The copy's map made, nothing of it loaded yet: `Restored`, if its state came from `instance.data`
    /// (the server restarted, the copy was unloaded), lets the script reconcile its saved progress.
    void restored()
    {
        if (!fromSave)
            return;
        fromSave = false;
        raise(Restored());
    }

    private void restorePendingSummons()
    {
        if (!summonsPending)
            return;
        summonsPending = false;
        const pending = pendingSummons;
        pendingSummons = null;
        size_t index;
        EntityRef[] missing;
        struct RestoredActor { EntityRef entity; bool summoned; }
        RestoredActor[] restored;
        map.migrateIn(encodeBundle(null, pending), (const ref Migrant migrant) {
            const guid = durableSummons[index++];
            auto object = restoreSummon(migrant);
            if (object is null && guid.isCreature)
                missing ~= guid;
            else if (object !is null)
                restored ~= RestoredActor(guid, migrant.kind == MigrantKind.summonedCreature);
            return object;
        });
        if (pendingScriptRuns.length && restoreScriptRuns !is null)
        {
            restoreScriptRuns(pendingScriptRuns);
            pendingScriptRuns = null;
        }
        foreach (actor; restored)
            if (actor.entity.isCreature)
                raise(CreatureLoaded(actor.entity, actor.summoned));
            else
                raise(ObjectLoaded(actor.entity));
        foreach (creature; missing)
            raise(CreatureEvaded(creature));
        // What `Restored` settled while the actors waited (no save was written meanwhile) is a checkpoint now.
        save(true);
    }

    /// The checkpoint supplies this creature or object when the first player enters the copy.
    bool restoringEntity(EntityRef entity) const
    {
        return summonsPending && keepsCheckpoint(entity);
    }

    /// Whether this object still has active encounter state to save.
    bool keepsCheckpoint(EntityRef entity) const
    {
        import std.algorithm.searching : canFind;

        return durableSummons.canFind(entity);
    }

    /// The script `name` (`world_template.ScriptName`) of continent `mapId`; null if none serves it.
    static InstanceScript makeWorld(ScriptRuntime runtime, string name, uint mapId)
    {
        if (runtime is null || !runtime.serves(ScriptKind.world, name))
            return null;
        auto script = new InstanceScript;
        script.runtime = runtime;
        script.handle = runtime.create(ScriptKind.world, name);
        script.mapId = mapId;
        script.world = true;
        return script;
    }

    private InstanceContext instanceContext()
    {
        auto result = InstanceContext(this);
        if (map !is null)
        {
            result.heroic = map.heroic;
            result.difficulty_ = map.difficulty;
        }
        return result;
    }

    /// Raises `event` with the context of its kind; whether it consumed it (a world map's never does).
    private bool dispatch(E)(const E event, out bool checkpoint)
    {
        if (world)
        {
            static if (staticIndexOf!(E, KindInfo!(ScriptKind.world).Events) >= 0)
            {
                auto script = WorldMapContext(this);
                runtime.raise(handle, script, event);
            }
            return false;
        }
        auto script = instanceContext();
        static if (is(E == Restored))
        {
            script.savedSummons = durableSummons;
            const savedActors = durableSummons.dup; // in the order of `pendingSummons`
        }
        runtime.raise(handle, script, event);
        if (script.bindRequested && bindPlayers !is null)
            bindPlayers(map.instanceId, map);
        checkpoint = script.checkpointRequested;
        updateCheckpointActors(script);
        if (script.changedDatabaseScripts)
            durableScripts = script.databaseScripts;
        static if (is(E == Restored))
        {
            // What the script let go of as it reconciled its saved progress (a ritual failed, its actors and database
            // steps released) is not brought back when a player returns for what it kept (another encounter's).
            import std.algorithm.searching : canFind;

            Migrant[] keptSummons;
            EntityRef[] keptActors;
            foreach (i, actor; savedActors)
                if (i < pendingSummons.length && keepsCheckpoint(actor))
                {
                    keptSummons ~= pendingSummons[i];
                    keptActors ~= actor;
                }
            foreach (actor; durableSummons)
                if (!savedActors.canFind(actor))
                    keptActors ~= actor; // checkpointed by the handler itself: after those the save restores
            pendingSummons = keptSummons;
            durableSummons = keptActors;
            if (script.changedDatabaseScripts && !durableScripts.length)
                pendingScriptRuns = null;
            waitForPlayer = script.waitingForPlayer;
            summonsPending = waitForPlayer && (pendingSummons.length || pendingScriptRuns.length);
            if (!summonsPending)
            {
                pendingSummons = null;
                durableSummons = null;
                pendingScriptRuns = null;
            }
        }
        return script.consumed;
    }

    /**
     * Raises `event` for the script, then saves its state if it changed; whether the script consumed
     * it. An event caused by one of the script's own actions (a creature it summoned coming into the
     * world) is raised once the handler it came from is done.
     */
    bool raise(E)(const E event)
    {
        const handled = runtime.handles!E(handle);
        // A returning player also restores saved actors for scripts without a PlayerEntered handler.
        if (!handled && !(is(E == PlayerEntered) && summonsPending))
            return false;
        if (raising)
        {
            pending ~= () { raise(event); };
            return false;
        }
        static if (is(E == PlayerEntered))
        {
            restorePendingSummons();
            if (!handled)
                return false;
        }
        raising = true;
        bool checkpoint;
        const consumed = dispatch(event, checkpoint);
        raising = false;
        saveAfterEvents(checkpoint);
        return consumed;
    }

    /**
     * As `raise`, but what the event changes is written as a checkpoint (`persist`'s `checkpoint`), however recent the
     * last save: a death, already queued for the database, must not land without what the script made of it.
     */
    bool raiseCheckpointed(E)(const E event)
    {
        if (raising)
        {
            pending ~= () { raiseCheckpointed(event); };
            return false;
        }
        const outer = checkpointChanges;
        checkpointChanges = true;
        needsCheckpoint |= drainingEvents; // its save comes once the events before it are done
        scope (exit)
            checkpointChanges = outer;
        return raise(event);
    }

    private bool checkpointChanges;    // `raiseCheckpointed`: the next save is a checkpoint
    private bool raising;              // a handler runs
    private void delegate()[] pending; // events its actions caused, for after it
    private bool waitForPlayer;
    private uint completeMask; /// DungeonEncounter.dbc bits of scripted credits.
    private uint dungeonCreditsSent;
    private bool drainingEvents, needsCheckpoint;

    /// Keep a reward spawned during an encounter handler with the state saved after that handler and its events.
    package(dmangos.world) bool stageReward(const ref InstanceChestRecord reward)
    {
        if (persist is null || !(raising || drainingEvents))
            return false;
        earnedRewards ~= reward;
        return true;
    }

    /// Its schedules, `ms` milliseconds on (nothing to do when none is pending).
    void tick(int ms)
    {
        if (ships.length)
            tickShips();
        if ((!runtime.busy(handle) && !durableSummons.length && !durableScripts.length)
            || (waitForPlayer && !map.population))
            return;
        waitForPlayer = false;
        sinceSummonSave += ms;
        raising = true;
        bool checkpoint;
        if (world)
        {
            auto context = WorldMapContext(this);
            runtime.tick(handle, context, ms);
        }
        else
        {
            auto context = instanceContext();
            runtime.tick(handle, context, ms);
            checkpoint = context.checkpointRequested;
            updateCheckpointActors(context);
            if (context.changedDatabaseScripts)
                durableScripts = context.databaseScripts;
        }
        raising = false;
        saveAfterEvents(checkpoint);
    }

    private void tickShips()
    {
        ShipArrived[] arrivals;
        foreach (guid, ship; ships)
            if (const arrival = ship.tick())
                arrivals ~= ShipArrived(EntityRef(guid), arrival);
        foreach (const ref arrival; arrivals)
            if (arrival.ship.guid in ships)
                raise(arrival);
    }

    EntityRef hostCreateShip(uint entry, uint arrival)
    {
        import dmangos.clientversion : isWotlk;
        import dmangos.world.objects : HighGuid, makeGuid;

        if (!isWotlk || clientData is null || shipClock is null || context is null || map is null)
            return EntityRef.init;
        const guid = makeGuid(HighGuid.moTransport, entry);
        if (guid in ships)
            return EntityRef(guid);
        if (auto ship = InstanceVessel.create(map, clientData, entry in env.worldData.gameObjectTemplates,
            arrival, shipClock))
        {
            ships[guid] = ship;
            return EntityRef(guid);
        }
        return EntityRef.init;
    }

    bool hostSailShip(EntityRef ship, uint arrival)
    {
        auto found = ship.guid in ships;
        return found !is null && (*found).depart(arrival);
    }

    ActionResult hostRemoveShip(EntityRef ship)
    {
        auto found = ship.guid in ships;
        if (found is null)
            return ActionResult.notHere;
        (*found).remove();
        ships.remove(ship.guid);
        return ActionResult.ok;
    }

    EntityRef[] hostDeckCrew(EntityRef ship, const(uint)[] entries)
    {
        import std.algorithm.searching : canFind;

        auto found = ship.guid in ships;
        if (found is null || context is null)
            return null;
        EntityRef[] crew;
        const data = env.worldData;
        foreach (indices; data.creatureCells.get((*found).interior, null))
            foreach (index; indices)
            {
                const ref spawn = data.creatureSpawns[index];
                if ((spawn.spawnMask & (1u << map.difficulty)) && entries.canFind(spawn.entry))
                    if (const actor = hostSummonOnDeck(ship, spawn.entry, Location(spawn.x, spawn.y, spawn.z,
                        spawn.orientation)))
                        crew ~= actor;
            }
        return crew;
    }

    EntityRef hostSummonOnDeck(EntityRef ship, uint entry, Location at)
    {
        auto found = ship.guid in ships;
        if (found is null || context is null)
            return EntityRef.init;
        const offset = Position(at.x, at.y, at.z, at.orientation);
        auto made = context.summon(map, entry, (*found).onDeck(offset), TempSpawnType.dead, 0, 0);
        if (made is null)
            return EntityRef.init;
        (*found).attach(made, offset);
        return EntityRef(made.guid);
    }

    ActionResult hostLandOnDeck(EntityRef ship, EntityRef player, Location at)
    {
        auto found = ship.guid in ships;
        if (found is null || map is null || !player.isPlayer)
            return ActionResult.notHere;
        auto unit = map.unit(player.guid);
        if (!unit || unit.session is null)
            return ActionResult.notHere;
        const offset = Position(at.x, at.y, at.z, at.orientation);
        return (*found).land(unit.session, offset) ? ActionResult.ok : ActionResult.notAllowed;
    }

    bool hostDeckPosition(EntityRef ship, Location offset, out Location at)
    {
        auto found = ship.guid in ships;
        if (found is null)
            return false;
        const p = (*found).onDeck(Position(offset.x, offset.y, offset.z, offset.orientation));
        at = Location(p.x, p.y, p.z, p.orientation);
        return true;
    }

    ActionResult hostTeleportToSpellDestination(EntityRef player, uint spell)
    {
        if (context is null || map is null || !player.isPlayer)
            return ActionResult.notHere;
        const to = spell in env.worldData.spellTargets;
        auto unit = map.unit(player.guid);
        if (to is null || to.map != map.id || !unit || unit.session is null)
            return ActionResult.notHere;
        return unit.session.travel.commandTeleport(map.id, to.at, map.instanceId)
            ? ActionResult.ok : ActionResult.notAllowed;
    }

    private void saveAfterEvents(bool checkpoint)
    {
        needsCheckpoint |= checkpoint;
        if (drainingEvents)
            return;
        drainingEvents = true;
        while (pending.length)
        {
            auto next = pending[0];
            pending = pending[1 .. $];
            next();
        }
        drainingEvents = false;
        const durable = needsCheckpoint;
        needsCheckpoint = false;
        save(durable);
        const toCredit = completeMask & ~dungeonCreditsSent;
        if (toCredit && !summonsPending && map !is null && map.world !is null)
        {
            import dmangos.world.social.dungeonfinder : dungeonFinderEncounter;

            dungeonCreditsSent |= dungeonFinderEncounter(map.world, map, toCredit);
        }
    }

    private void updateCheckpointActors(ref InstanceContext context)
    {
        import std.algorithm.mutation : remove;
        import std.algorithm.searching : countUntil;

        completeMask |= context.completedEncounters;
        foreach (actor; context.checkpointSummons)
            if (!keepsCheckpoint(actor))
                durableSummons ~= actor;
        foreach (actor; context.releasedCheckpointActors)
        {
            const index = durableSummons.countUntil(actor);
            if (index >= 0)
                durableSummons = durableSummons.remove(index);
        }
    }

    private void save(bool checkpoint)
    {
        if (persist is null || summonsPending) // wait for the saved actors before writing another checkpoint
            return;
        checkpoint |= checkpointChanges || earnedRewards.length != 0;
        string summons;
        if ((durableSummons.length || durableScripts.length) && !checkpoint && sinceSummonSave < 2_000)
            return;
        if (durableSummons.length && captureSummon !is null)
        {
            Migrant[] migrants;
            EntityRef[] living;
            foreach (creature; durableSummons)
            {
                auto made = captureSummon(creature);
                if (!made.state.length)
                    continue;
                migrants ~= made;
                living ~= creature;
            }
            durableSummons = living;
            if (migrants.length)
                summons = instanceSummonPrefix ~ toHex(encodeBundle(null, migrants));
        }
        sinceSummonSave = 0;
        ByteWriter w;
        runtime.save(handle, w);
        if (durableScripts.length && captureScriptRuns !is null)
        {
            ByteWriter runs;
            runs.put(cast(ubyte) durableScripts.length);
            foreach (id; durableScripts)
                runs.put(id);
            runs.putBytes(captureScriptRuns(durableScripts));
            summons ~= instanceScriptRunsPrefix ~ toHex(runs.data);
        }
        import std.conv : to;

        const encounters = completeMask ? encounterMaskPrefix ~ to!string(completeMask) : "";
        const data = instanceDataPrefix ~ toHex(w.data) ~ encounters ~ summons;
        if (data != saved || earnedRewards.length)
        {
            saved = data;
            persist(data, checkpoint, earnedRewards);
            earnedRewards = null;
        }
    }

    /// Asks the script question `id` (`Asked`) from `from`; its answer, 0 if it gave none.
    int ask(EntityRef from, uint id)
    {
        if (world)
        {
            auto context = WorldMapContext(this);
            runtime.raise(handle, context, Asked(from, id));
            return context.answerGiven;
        }
        auto context = instanceContext();
        runtime.raise(handle, context, Asked(from, id));
        return context.answerGiven;
    }

    bool condition(uint id)
    {
        return conditionFor(id, 0);
    }

    /// ditto, for player `player` (0: none).
    bool conditionFor(uint id, ulong player)
    {
        if (world)
        {
            auto context = WorldMapContext(this);
            runtime.raise(handle, context, InstanceCondition(id, EntityRef(player)));
            return context.answerGiven == 1;
        }
        auto context = instanceContext();
        runtime.raise(handle, context, InstanceCondition(id, EntityRef(player)));
        return context.answerGiven == 1;
    }

    bool hostAllPlacementsKilled(uint entry)
    {
        if (context is null || map is null || spawnKilled is null)
            return false;
        bool found;
        const mask = 1 << map.difficulty;
        foreach (indices; env.worldData.creatureCells.get(map.id, null))
            foreach (i; indices)
            {
                const ref spawn = env.worldData.creatureSpawns[i];
                if (spawn.entry != entry || !(spawn.spawnMask & mask))
                    continue;
                if (!spawnKilled(id, spawn.guid))
                    return false;
                found = true;
            }
        return found;
    }

    bool hostEntryKilled(uint entry)
    {
        return entryKilled !is null && entryKilled(id, entry);
    }

    bool hostKilled(EntityRef creature)
    {
        return spawnKilled !is null && creature.isCreature && spawnKilled(id, creature.guid);
    }

    void hostStartDatabaseEvent(uint event, EntityRef source, EntityRef target)
    {
        if (startDatabaseEvent !is null)
            startDatabaseEvent(event, source, target);
    }

    void hostRespawnKilled(uint entry)
    {
        if (map !is null && respawnKilled !is null)
            respawnKilled(map, entry, 0);
    }

    void hostRespawnCreature(EntityRef creature)
    {
        import dmangos.world.objects : counterOf;
        if (creature.isCreature && map !is null && respawnKilled !is null)
            respawnKilled(map, creature.entry, counterOf(creature.guid));
    }

    /**
     * Writes its state now, whatever the pace of its saves: the copy is about to leave this node or memory. Its
     * encounter's creatures must still be on the map (they are captured with it).
     */
    void saveNow()
    {
        if (!world && !raising)
            save(true);
    }

    /// The copy goes from this node: the script's state goes from memory (it is saved).
    void release()
    {
        runtime.destroy(handle);
    }

    /// The `ScriptName` it serves.
    @property string name() const
    {
        return runtime.nameOf(handle);
    }

    // `InstanceHost`

    uint hostMapId()
    {
        return mapId;
    }

    void hostLoadCell(Location at)
    {
        import dmangos.grid : cellKeyAt;

        if (map !is null && clientData !is null && clientData.isValidMapCoord(mapId, at.x, at.y, at.z))
            map.loadCell(cellKeyAt(at.x, at.y));
    }

    uint hostInstanceId()
    {
        return id;
    }

    long hostUnixTime() { return calendarClock is null ? 0 : calendarClock(); }
    uint hostOutdoorPvpState(uint id) { return outdoorPvpState is null ? 0 : outdoorPvpState(id); }

    bool hostCreatureFighting(EntityRef creature)
    {
        auto c = creatureOf(creature);
        return c !is null && c.ai.inCombat;
    }

    ActionResult hostDoor(EntityRef door, bool open)
    {
        foreach (object; loading)
            if (object.guid == door.guid)
                if (auto go = cast(GameObject) object)
                {
                    go.setDoorOpen(open);
                    return ActionResult.ok;
                }
        auto go = map is null ? null : cast(GameObject) map.findObject(door.guid);
        if (go is null)
            return ActionResult.notHere;
        go.setDoorOpen(open);
        map.flushGameObject(go);
        return ActionResult.ok;
    }

    ActionResult hostBuilding(EntityRef object, DestructionState state)
    {
        import dmangos.world.objects.buildings : BuildingState, setBuildingState;
        import dmangos.world.objects.gameobject : GameObjectType;

        if (map is null || clientData is null)
            return ActionResult.notHere;
        auto building = map.gameObjectAt(object.guid);
        if (building is null)
            foreach (candidate; loading)
                if (candidate.guid == object.guid)
                {
                    building = cast(GameObject) candidate;
                    break;
                }
        if (building is null)
            return ActionResult.notHere;
        if (building.type != GameObjectType.destructibleBuilding)
            return ActionResult.notAllowed;
        if (building.buildingState == cast(ubyte) state)
            return ActionResult.ok;
        const event = setBuildingState(building, cast(BuildingState) state, clientData, setHealth: true);
        if (map.gameObjectAt(object.guid) is building)
        {
            map.flushGameObject(building);
            if (event && startDatabaseEvent !is null)
                startDatabaseEvent(event, EntityRef.init, object);
        }
        return ActionResult.ok;
    }

    ActionResult hostPlayMovie(EntityRef player, uint movie)
    {
        import dmangos.clientversion : isWotlk;
        import dmangos.protocol.cinema : ServerTriggerMovie;
        import dmangos.protocol.packet : packet;

        static if (isWotlk)
        {
            if (map is null || clientData is null || !player.isPlayer)
                return ActionResult.notHere;
            if (clientData.movies.lookup(movie) is null)
                return ActionResult.notAllowed;
            if (auto character = map.unit(player.guid).session)
            {
                character.deliver(packet(ServerTriggerMovie(movie)));
                return ActionResult.ok;
            }
        }
        return ActionResult.notHere;
    }

    ActionResult hostStartElevator(EntityRef object)
    {
        if (map is null)
            return ActionResult.notHere;
        foreach (candidate; loading)
            if (candidate.guid == object.guid)
                if (auto go = cast(GameObject) candidate)
                    return go.startElevator(map) ? ActionResult.ok : ActionResult.failed;
        if (auto go = map.gameObjectAt(object.guid))
            return go.startElevator(map) ? ActionResult.ok : ActionResult.failed;
        return ActionResult.notHere;
    }

    ActionResult hostSignal(EntityRef to, uint signal, int value)
    {
        if (to.isGameObject)
        {
            GameObject go;
            foreach (object; loading)
                if (object.guid == to.guid)
                    go = cast(GameObject) object;
            if (go is null && map !is null)
                go = cast(GameObject) map.findObject(to.guid);
            if (go is null || signalObject is null)
                return ActionResult.notHere;
            return signalObject(go, map, EntityRef.init, signal, value) ? ActionResult.ok : ActionResult.failed;
        }
        foreach (object; loading) // loading with it: not on the map yet
            if (object.guid == to.guid)
                if (auto creature = cast(Creature) object)
                {
                    if (creature.map is null && map !is null)
                        creature.heldBy(map); // the map takes it in next
                    creature.ai.signalled(EntityRef.init, signal, value);
                    return ActionResult.ok;
                }
        auto creature = map is null ? null : cast(Creature) map.findObject(to.guid);
        if (creature is null)
            return ActionResult.notHere;
        creature.ai.signalled(EntityRef.init, signal, value);
        return ActionResult.ok;
    }

    uint hostPlayerCount()
    {
        return map is null ? 0 : cast(uint) map.population;
    }

    void hostSignalObjects(uint entry, uint id, int value)
    {
        if (map is null || signalObject is null)
            return;
        map.forEachObject((MapObject object) {
            if (auto go = cast(GameObject) object)
                if (go.spawn.entry == entry)
                    signalObject(go, map, EntityRef.init, id, value);
        });
    }

    void hostLog(string text)
    {
        info!"script %s (instance %s of map %s): %s"(name, id, mapId, text);
    }

    // Dungeon scripts:

    /// A creature of the copy, ready to act on this map; null if it is not here.
    private Creature creatureOf(EntityRef who)
    {
        Creature found;
        foreach (object; loading)
            if (object.guid == who.guid)
                found = cast(Creature) object;
        if (found is null && map !is null)
            found = cast(Creature) map.findObject(who.guid);
        if (found is null || found.ai is null || map is null)
            return null;
        if (found.map is null)
            found.heldBy(map); // loading with its cell: the map takes it in next
        return found;
    }

    EntityRef hostSummon(uint entry, Location at, uint despawnMs, EntityRef attack)
    {
        return hostSummonPhased(entry, at, 0, despawnMs, attack);
    }

    EntityRef hostSummonPhased(uint entry, Location at, uint phases, uint despawnMs, EntityRef attack)
    {
        if (context is null || map is null)
            return EntityRef.init;
        auto made = context.summon(map, entry, Position(at.x, at.y, at.z, at.orientation),
            despawnMs ? TempSpawnType.timedOutOfCombatOrDead : TempSpawnType.dead, despawnMs, 0, phases);
        if (made is null)
            return EntityRef.init;
        if (attack)
        {
            made.ai.hostAttackBy(EntityRef(made.guid), attack);
        }
        return EntityRef(made.guid);
    }

    ActionResult hostSay(EntityRef speaker, int textEntry, EntityRef target)
    {
        auto c = creatureOf(speaker);
        return c is null ? ActionResult.notHere : c.ai.hostSay(textEntry, target);
    }

    ActionResult hostSayText(EntityRef speaker, uint text, EntityRef target)
    {
        auto c = creatureOf(speaker);
        return c is null ? ActionResult.notHere : c.ai.hostSayBroadcast(speaker, text, target);
    }

    ActionResult hostCast(EntityRef caster, uint spell, EntityRef target, bool triggered)
    {
        if (caster.isPlayer && map !is null)
            if (auto unit = map.unit(caster.guid))
                return unit.session.scriptHooks.scriptCast(spell, target.guid, triggered);
        auto c = creatureOf(caster);
        if (c is null)
            return ActionResult.notHere;
        const result = c.ai.hostCast(spell, target, triggered);
        map.wake(c.guid);
        return result;
    }

    ActionResult hostSetFaction(EntityRef creature, uint faction)
    {
        auto c = creatureOf(creature);
        if (c is null)
            return ActionResult.notHere;
        c.ai.hostSetFaction(faction);
        return ActionResult.ok;
    }

    ActionResult hostMountCreature(EntityRef creature, uint display)
    {
        auto c = creatureOf(creature);
        if (c is null)
            return ActionResult.notHere;
        c.ai.hostMount(display);
        return ActionResult.ok;
    }

    EntityRef hostOwnerOf(EntityRef creature)
    {
        auto c = creatureOf(creature);
        return c is null ? EntityRef.init : c.ai.hostOwner();
    }

    EntityRef hostVehicleOf(EntityRef rider)
    {
        import dmangos.world.spells.scriptactions : vehicleOf;

        return map is null ? EntityRef.init : vehicleOf(map, rider);
    }

    int hostResistance(EntityRef who, uint school)
    {
        if (map is null)
            return 0;
        auto unit = map.unit(who.guid);
        return unit ? unit.resistance(school) : 0;
    }

    ActionResult hostDefeatCreature(EntityRef creature, EntityRef creditedPlayer)
    {
        import dmangos.world.combat.unit : Blow, dealDamage, UnitKind;

        auto target = creatureOf(creature);
        if (target is null || !target.alive || !creditedPlayer.isPlayer)
            return ActionResult.notHere;
        auto player = map.unit(creditedPlayer.guid);
        if (player.kind != UnitKind.player)
            return ActionResult.notHere;
        target.ai.hostDeathPrevention(on: false);
        auto blow = Blow.spell();
        blow.redirected = true; // Linked enemies finish dying without redirecting the final scripted blow.
        dealDamage(player, map.unitOf(target), target.values.health, blow);
        return target.alive ? ActionResult.failed : ActionResult.ok;
    }

    ActionResult hostKeepLoaded(EntityRef creature, bool on)
    {
        auto c = creatureOf(creature);
        if (c is null)
            return ActionResult.notHere;
        c.keepSpawnLoaded = on;
        return ActionResult.ok;
    }

    uint hostMinuteOfDay()
    {
        import std.datetime.systime : Clock;

        const now = Clock.currTime();
        return now.hour * 60 + now.minute;
    }

    ActionResult hostEmote(EntityRef creature, uint emote)
    {
        auto c = creatureOf(creature);
        if (c is null || !c.alive)
            return ActionResult.notHere;
        c.ai.hostEmote(emote);
        return ActionResult.ok;
    }

    ActionResult hostSetFacing(EntityRef creature, float orientation)
    {
        auto c = creatureOf(creature);
        if (c is null || !c.alive)
            return ActionResult.notHere;
        c.ai.scriptFaceTo(orientation);
        return ActionResult.ok;
    }

    void hostBossFrame(EntityRef creature, bool shown, ubyte order)
    {
        if (auto c = creatureOf(creature))
            c.ai.hostBossFrame(shown, order);
    }

    ActionResult hostUnitFlags(EntityRef creature, uint flags, bool set)
    {
        auto c = creatureOf(creature);
        if (c is null)
            return ActionResult.notHere;
        c.ai.hostUnitFlags(flags, set);
        return ActionResult.ok;
    }

    ActionResult hostCreaturePhase(EntityRef creature, uint phases)
    {
        auto c = creatureOf(creature);
        if (c is null)
            return ActionResult.notHere;
        if (!isWotlk || !phases)
            return ActionResult.notAllowed;
        map.setCreaturePhase(c, phases);
        return ActionResult.ok;
    }

    ActionResult hostAttack(EntityRef creature, EntityRef target)
    {
        auto c = creatureOf(creature);
        return c is null ? ActionResult.notHere : c.ai.hostAttackBy(creature, target);
    }

    ActionResult hostMoveTo(EntityRef creature, Location at, uint point, bool run)
    {
        auto c = creatureOf(creature);
        if (c is null || !c.alive)
            return ActionResult.notHere;
        c.ai.hostMoveTo(at, point, run);
        return ActionResult.ok;
    }

    ActionResult hostDespawn(EntityRef creature, uint delayMs)
    {
        auto c = creatureOf(creature);
        if (c is null)
            return ActionResult.notHere;
        c.ai.despawnFor(delayMs);
        return ActionResult.ok;
    }

    bool hostAlive(EntityRef creature)
    {
        if (auto c = creatureOf(creature))
            return c.alive;
        if (map !is null && creature.isPlayer)
            if (auto player = map.unit(creature.guid))
                return player.alive;
        return false;
    }

    uint hostSpawnObjects(uint entry, uint despawnSeconds, Location near, float range)
    {
        return spawnObjects is null || map is null ? 0 : spawnObjects(map, entry, despawnSeconds, near, range);
    }

    ActionResult hostObjectFlags(EntityRef object, uint set, uint clear)
    {
        import dmangos.protocol.updatefields : GAMEOBJECT_FLAGS;

        GameObject go;
        foreach (o; loading)
            if (o.guid == object.guid)
                go = cast(GameObject) o;
        if (go is null && map !is null)
            go = cast(GameObject) map.findObject(object.guid);
        if (go is null)
            return ActionResult.notHere;
        go.values.set!GAMEOBJECT_FLAGS((go.values.get!GAMEOBJECT_FLAGS | set) & ~clear);
        if (map !is null)
            map.flushGameObject(go);
        return ActionResult.ok;
    }

    ActionResult hostRemoveAura(EntityRef creature, uint spell)
    {
        if (creature.isPlayer && map !is null) // a player's (Kalecgos's realm emptied)
        {
            auto unit = map.unit(creature.guid);
            if (!unit)
                return ActionResult.notHere;
            unit.removeScriptAura(spell);
            return ActionResult.ok;
        }
        auto c = creatureOf(creature);
        if (c is null)
            return ActionResult.notHere;
        c.ai.hostRemoveAura(creature, spell);
        return ActionResult.ok;
    }

    EntityRef hostVictimOf(EntityRef creature)
    {
        auto c = creatureOf(creature);
        return c is null ? EntityRef.init : c.ai.hostVictim();
    }

    uint hostUnitFlagsOf(EntityRef creature)
    {
        import dmangos.protocol.updatefields : UNIT_FIELD_FLAGS;

        auto c = creatureOf(creature);
        return c is null ? 0 : c.values.unitFlags;
    }

    bool hostLocationOf(EntityRef who, out Location at)
    {
        Position there;
        bool found;
        foreach (object; loading) // loading: not on the map yet
            if (object.guid == who.guid)
            {
                there = object.position;
                found = true;
            }
        if (!found && (map is null || !map.positionOf(who.guid, there)))
            return false;
        at = Location(there.x, there.y, there.z, there.orientation);
        return true;
    }

    EntityRef hostAnyPlayer()
    {
        if (map is null)
            return EntityRef.init;
        foreach (who; map.playersNow())
            if (who.state !is null)
                if (auto unit = map.unit(who.state.guid))
                    if (unit.alive && !unit.untouchable)
                        return EntityRef(unit.combatGuid);
        return EntityRef.init;
    }

    void hostWorldState(uint state, uint value)
    {
        import dmangos.protocol.worldstate : updateWorldState;

        worldStates_[state] = value;
        if (map !is null)
            foreach (who; map.playersNow())
                who.deliver(updateWorldState(state, value));
    }

    /// The world states its script set (`SMSG_INIT_WORLD_STATES`), by state. A script sets them again when
    /// restored: they are not saved.
    uint[2][] worldStates() const
    {
        import std.algorithm.sorting : sort;

        auto ids = worldStates_.keys;
        ids.sort();
        uint[2][] states;
        foreach (id; ids)
            states ~= [id, worldStates_[id]];
        return states;
    }

    void hostKillCreditAll(uint entry)
    {
        if (map is null)
            return;
        foreach (who; map.playersNow())
            if (who.state !is null)
                if (auto unit = map.unit(who.state.guid))
                    unit.killCreditFrom(entry, 0);
    }

    void hostCreditSpell(uint spell, EntityRef from)
    {
        static if (isWotlk)
        {
            import dmangos.world.character.achievements : CountedOn, CriteriaType;
            import dmangos.world.social.dungeonfinder : dungeonFinderSpell;

            if (map is null)
                return;
            auto caster = CountedOn(map.unit(from.guid));
            ulong grouped; // (the Dungeon Finder's group is told once: it picks the spells that end a dungeon)
            foreach (who; map.playersNow())
            {
                auto unit = who.state is null ? map.unit(0) : map.unit(who.state.guid);
                if (!unit || unit.session is null)
                    continue;
                foreach (kind; [CriteriaType.beSpellTarget, CriteriaType.gainAura]) // (a criterion may be of either)
                    unit.session.state.countAchievement(kind, spell, 1, caster);
                if (!grouped && map.world !is null && map.world.groups.of(unit.session.state.guid) !is null)
                    grouped = unit.session.state.guid;
            }
            if (grouped)
                dungeonFinderSpell(map.world, map, spell, grouped);
        }
    }

    void hostStartTimedAchievements(uint event)
    {
        static if (isWotlk)
        {
            import dmangos.world.character.achievements : AchievementMark;

            if (map !is null)
                foreach (who; map.playersNow())
                    if (who.state !is null)
                        if (auto unit = map.unit(who.state.guid))
                            unit.session.state.markAchievement(AchievementMark.event, event);
        }
    }

    bool hostChangeEntry(EntityRef creature, uint entry)
    {
        auto c = creatureOf(creature);
        return c !is null && c.ai.hostChangeEntry(entry);
    }

    uint hostRandom(uint below)
    {
        import std.random : uniform;

        return below == 0 ? 0 : uniform(0, below);
    }


    ActionResult hostDespawnObject(EntityRef object)
    {
        foreach (i, o; loading)
            if (o.guid == object.guid)
            {
                loading = loading[0 .. i] ~ loading[i + 1 .. $]; // not added at all
                return ActionResult.ok;
            }
        if (map is null || cast(GameObject) map.findObject(object.guid) is null)
            return ActionResult.notHere;
        map.removeObject(object.guid);
        return ActionResult.ok;
    }

    bool hostRespawnObject(uint entry, uint seconds)
    {
        return map !is null && respawnObjectOf !is null && respawnObjectOf(map, entry, seconds);
    }

    ActionResult hostUseObject(EntityRef object)
    {
        auto go = map is null ? null : cast(GameObject) map.findObject(object.guid);
        if (go is null)
            return ActionResult.notHere;
        go.useDoorOrButton(map);
        map.flushGameObject(go);
        return ActionResult.ok;
    }

    void hostChannelRitual(EntityRef player, EntityRef object)
    {
        import dmangos.world.objects.gameobject : GameObjectType;
        import std.typecons : Yes;

        if (map is null || !player.isPlayer)
            return;
        auto go = cast(GameObject) map.findObject(object.guid);
        auto participant = map.unit(player.guid).session;
        if (go !is null && go.type == GameObjectType.summoningRitual && !go.owner && participant !is null)
            participant.rituals.joinRitual(go, Yes.activeParticipants);
    }

    size_t hostPlayers(EntityRef[] into)
    {
        if (map is null)
            return 0;
        size_t n;
        foreach (who; map.playersNow())
            if (who.state !is null && n < into.length)
                into[n++] = EntityRef(who.state.guid);
        return n;
    }

    EquippedItemLevels hostEquippedItemLevels()
    {
        import std.algorithm.comparison : max;
        import dmangos.world.core.defines : equipmentSlotBody, equipmentSlotMainhand, equipmentSlotRanged,
            equipmentSlotTabard, equipmentSlotEnd;

        EquippedItemLevels levels;
        if (map is null)
            return levels;
        foreach (player; map.playersNow())
        {
            if (player.state is null)
                continue;
            foreach (ubyte slot; 0 .. equipmentSlotEnd)
            {
                if (slot == equipmentSlotBody || slot == equipmentSlotTabard)
                    continue;
                auto item = player.state.inventory.equipped(slot);
                if (item is null)
                    continue;
                const level = item.proto.details.itemLevel;
                if (slot >= equipmentSlotMainhand && slot <= equipmentSlotRanged)
                    levels.weapons = max(levels.weapons, level);
                else
                    levels.armor = max(levels.armor, level);
            }
        }
        return levels;
    }

    bool hostAnyWornItem(scope bool delegate(WornItem) predicate)
    {
        import dmangos.world.core.defines : equipmentSlotEnd;

        if (map is null)
            return false;
        foreach (player; map.playersNow())
            if (player.state !is null)
                foreach (ubyte slot; 0 .. equipmentSlotEnd)
                    if (auto item = player.state.inventory.equipped(slot))
                        if (predicate(wornItem(item)))
                            return true;
        return false;
    }

    package(dmangos.world) void equipped(ulong player, const Item item)
    {
        import dmangos.world.core.defines : equipmentSlotEnd;

        if (item.container is null && item.slot < equipmentSlotEnd)
            raise(PlayerEquipped(EntityRef(player), wornItem(item)));
    }

    private static WornItem wornItem(const Item item)
    {
        import dmangos.world.character.inventory : bindWhenEquipped;

        return WornItem(item.entry, item.proto.details.itemLevel, item.proto.bonding == bindWhenEquipped);
    }

    EntityRef hostSummonObject(uint entry, Location at, uint seconds)
    {
        if (map is null || summonObjectAt is null)
            return EntityRef.init;
        auto go = summonObjectAt(map, entry, at, seconds);
        return go is null ? EntityRef.init : EntityRef(go.guid);
    }

    size_t hostCreaturesNear(Location at, uint entry, float range, EntityRef[] into)
    {
        if (map is null)
            return 0;
        size_t n;
        foreach (c; map.creaturesNear(Position(at.x, at.y, at.z), range))
            if (c.alive && (entry == 0 || c.spawn.entry == entry) && n < into.length)
                into[n++] = EntityRef(c.guid);
        return n;
    }

    ActionResult hostZoneYell(uint entry, int text)
    {
        import dmangos.protocol.chat : monsterChatPacket;
        import dmangos.protocol.worldstate : playSound;
        import dmangos.protocol.opcodes : ChatType;

        if (map is null || context is null)
            return ActionResult.notHere;
        const data = env.worldData;
        const said = text < 0 ? text in data.scriptTexts : cast(uint) text in data.npcs.broadcastTexts;
        const speaker = entry in data.creatureTemplates;
        if (said is null || speaker is null)
            return ActionResult.failed;
        const sound = text < 0 ? data.scriptTextSounds.get(text, 0) : said.sound;
        const packet = monsterChatPacket(ChatType.CHAT_MSG_MONSTER_YELL, 0, speaker.name, said.text(female: false));
        foreach (who; map.playersNow())
        {
            who.deliver(packet);
            if (sound)
                who.deliver(playSound(sound));
        }
        return ActionResult.ok;
    }

    bool hostGameEventActive(uint event)
    {
        const conditions = env.worldData.npcs is null ? null : env.worldData.npcs.conditions;
        return conditions !is null && conditions.eventActive !is null && conditions.eventActive(event);
    }

    bool hostHorde(EntityRef player)
    {
        if (map is null)
            return false;
        foreach (who; map.playersNow())
            if (who.state !is null && who.state.guid == player.guid)
            {
                switch (who.state.race) // the races of the Horde: orc, undead, tauren, troll, blood elf
                {
                case 2, 5, 6, 8, 10: return true;
                default: return false;
                }
            }
        return false;
    }

    void hostWeather(uint type, float grade)
    {
        import dmangos.protocol.worldstate : weather;

        if (map !is null)
            foreach (who; map.playersNow())
                who.deliver(weather(type, grade, 0));
    }

    ActionResult hostWalkPath(EntityRef creature, uint pathId, bool run)
    {
        auto c = creatureOf(creature);
        if (c is null || !c.alive)
            return ActionResult.notHere;
        c.ai.hostWalkPath(pathId, run);
        return ActionResult.ok;
    }

    EntityRef hostSummonOnPath(uint entry, uint pathId, uint despawnMs, bool run)
    {
        const store = env.worldData.waypoints;
        if (store is null)
            return EntityRef.init;
        const path = store.pathFor(entry, 0, pathId, fromTable: false);
        if (!path.length)
            return EntityRef.init;
        const first = path[0];
        auto entity = hostSummon(entry, Location(first.x, first.y, first.z, first.orientation), despawnMs, EntityRef.init);
        if (entity)
            hostWalkPath(entity, pathId, run);
        return entity;
    }

    bool hostHasAura(EntityRef creature, uint spell)
    {
        if (creature.isPlayer && map !is null)
            if (auto unit = map.unit(creature.guid))
                return unit.alive && unit.hasScriptAura(spell);
        auto c = creatureOf(creature);
        return c !is null && c.alive && c.ai.hostHasAura(creature, spell);
    }

    ActionResult hostZoneCombat(EntityRef creature)
    {
        auto c = creatureOf(creature);
        if (c is null || !c.alive)
            return ActionResult.notHere;
        c.ai.scriptZoneCombatPulse();
        map.wake(c.guid);
        return ActionResult.ok;
    }
}

package(dmangos.world) string toHex(const(ubyte)[] bytes)
{
    static immutable digits = "0123456789abcdef";
    auto text = new char[bytes.length * 2];
    foreach (i, b; bytes)
    {
        text[2 * i] = digits[b >> 4];
        text[2 * i + 1] = digits[b & 15];
    }
    return cast(string) text;
}

package(dmangos.world) ubyte[] fromHex(const(char)[] text)
{
    static int value(char c)
    {
        return c >= '0' && c <= '9' ? c - '0' : c >= 'a' && c <= 'f' ? c - 'a' + 10 : c >= 'A' && c <= 'F' ? c - 'A' + 10 : -1;
    }

    auto bytes = new ubyte[text.length / 2];
    foreach (i, ref b; bytes)
    {
        const hi = value(text[2 * i]), lo = value(text[2 * i + 1]);
        if (hi < 0 || lo < 0)
            return null;
        b = cast(ubyte)(hi << 4 | lo);
    }
    return bytes;
}

unittest
{
    assert(fromHex(toHex([0, 1, 0xAB, 0xFF])) == [0, 1, 0xAB, 0xFF]);
    assert(fromHex("zz") is null);
}
