/**
 * Database scripts: the steps of `dbscripts_on_*`, each with its delay from the script's start, run by the map the
 * script began on with a source and a target (the quest giver and the player, the creature and the
 * one who chose its gossip option, the player and the game object used).
 *
 * A step may name a buddy instead (`buddy_entry` within `search_radius`, or a spawn by its guid),
 * to act as its source or, with `ScriptFlag.buddyAsTarget`, its target; the flags may turn them
 * about or make the source its own target. Its condition must hold.
 *
 * Scripts start from quests (taken, rewarded), gossip options, game objects used, relays, waypoints
 * reached (`dbscripts_on_creature_movement`, the creature its own source and target), creatures
 * killed (`dbscripts_on_creature_death`, the killer the target) and spells' events
 * (`SPELL_EFFECT_SEND_EVENT`: `dbscripts_on_event`). Doors open and close.
 *
 * Commands: talking (`broadcast_text`, one of several, or one of a `dbscript_random_templates`
 * group), emotes, a quest's place explored (or failed when too far), kill credit, spawning a game
 * object, summoning a creature, taking an aura off, casting a spell, despawning, a faction, models
 * and mounts, stand states, NPC flags, unit and other flags, facing someone, stopping the script
 * when a buddy is (or is not) near, and starting a relay script (or one of a group). The others
 * (AI events, paths by id) are skipped; `dmangos.log` says which when it traces. Moving: walking
 * to a point (or back to the spawn point, or running), turning, teleporting, a movement type
 * (standing, wandering, its path), pausing and resuming its path.
 */
module dmangos.world.creatures.dbscripts;

import std.typecons : Flag, No, Yes;
import dmangos.world.spells.ids;
import dmangos.mysql : MySqlConnection;
import dmangos.world.character : Character;
import dmangos.world.creatures.creature : Creature;
import dmangos.world.data.database : OutdoorQuestUpdate, OutdoorScriptCheckpoint, OutdoorSummonRequest, OutdoorWorldState,
    QuestActorCheckpoint;
import dmangos.world.core.grid : noCell;
import dmangos.world.objects.movement : Position;
import dmangos.world.character.quests : QuestStatus;

/// Which table a script comes from.
enum DbScriptType : ubyte
{
    questStart,
    questEnd,
    gossip,
    relay,
    creatureDeath,
    goUse,
    goTemplateUse,
    event,
    spell,
    creatureMovement,
}

/// `db_script`'s kinds, by `DbScriptType` (one per member: the array's length is the enum's).
immutable string[DbScriptType.max + 1] dbScriptKinds = ["quest_start", "quest_end", "gossip", "relay", "creature_death", "gameobject_use",
    "gameobject_def_use", "event", "spell", "creature_movement"];

/// `ScriptCommand`: the commands this server runs.
enum ScriptCommand : uint
{
    talk = 0,
    emote = 1,
    fieldSet = 2,
    moveTo = 3,
    flagSet = 4,
    flagRemove = 5,
    questExplored = 7,
    killCredit = 8,
    respawnGameObject = 9,
    teleportTo = 6,       /// the player to map `datalong2` at x, y, z, o
    removeAura = 14,
    castSpell = 15,
    playSound = 16,       /// sound `datalong`; `datalong2` bit 1: to the player only, else to those near
    createItem = 17,      /// the player gets `datalong2` (at least one) of item `datalong`
    despawnSelf = 18,
    setFaction = 22,
    morphToEntryOrModel = 23,
    mountToEntryOrModel = 24,
    movement = 20,
    setActiveObject = 21, /// the creature keeps its cell loaded (`datalong` 1) or no longer (0): an event walks on
    setRun = 25,          /// the creature runs (`datalong` 1) or walks
    attackStart = 26,     /// the creature attacks the target
    standState = 28,
    modifyNpcFlags = 29,
    sendTaxiPath = 30,    /// the player flies taxi path `datalong`, free
    tempSpawnCreature = 10,
    openDoor = 11,
    closeDoor = 12,
    terminateScript = 31,
    terminateCondition = 34, /// stops if condition `datalong` holds (`commandAdditional`: if not), failing quest
                             /// `datalong2` for the player (CMaNGOS's group members too)
    sendAiEvent = 35,
    stopExperience = 33,   /// the player gains no more experience (`datalong` 1), or does again (0)
    pauseWaypoints = 32,
    setFacing = 36,
    despawnGameObject = 40,
    startRelayScript = 45,
    sendMail = 38,          /// mail template `datalong` to the player, from `datalong2` (else the source creature),
                            /// with `datalong3` copper
    setEquipmentSlots = 42, /// `datalong` 1: the template's back first; then each of `dataint` 0..2 (-1: kept)
    modifyUnitFlags = 48,   /// unit flags `datalong`: `datalong2` 0 removed, 1 added, 2 toggled
    setWorldState = 53,
    setSheathe = 54,        /// the sheath state `datalong`
    activateObject = 13,    /// the game object used by the source: a door or button opened, a trap sprung; with
                            /// `commandAdditional` its custom animation `datalong` instead
    resetGameObject = 43,   /// a door or button back as it starts (closed, or open for a door that starts open)
    goLockState = 27,       /// the game object locked (`datalong` 0x1) or not (0x2), not interactable (0x4) or so (0x8)
    respawn = 41,           /// the creature (a dead buddy, with `buddyIsDespawned`) back now
    interruptSpell = 47,    /// the creature's cast stops
    moveDynamic = 37,       /// the source walks to the target, or (`datalong`) to a random point `datalong2` to
                            /// `datalong` away from it (`o`: in that direction; with `commandAdditional`, from its facing)
    setHover = 39,          /// the creature hovers (`datalong` 1) or not
    setGossipMenu = 52,     /// the creature's top gossip menu is `datalong`
    updateTemplate = 44,    /// the creature becomes one of template `datalong` (keeping its guid, place and fight)
    setEventPhase = 100, /// dMaNGOS: the source creature's EventAI phase (datalong).
    incrementEventPhase = 101, /// ditto, signed delta in datalong.

}

/// A step's `data_flags`.
enum ScriptFlag : uint
{
    buddyAsTarget = 0x001,
    reverseDirection = 0x002,
    sourceTargetsSelf = 0x004,
    commandAdditional = 0x008,
    buddyByGuid = 0x010,
    buddyIsPet = 0x020,
    buddyIsDespawned = 0x040,
    buddyByPool = 0x080,
    buddyBySpawnGroup = 0x100,
    allEligibleBuddies = 0x200,
    buddyByGo = 0x400,
    buddyByStringId = 0x800,
}

/// A `dbscripts_on_*` row.
struct DbScriptStep
{
    uint id;
    uint delay;          /// milliseconds from the script's start
    uint priority;
    uint command;
    uint datalong, datalong2, datalong3;
    uint buddyEntry;
    uint searchRadius;   /// or the buddy's spawn guid (`ScriptFlag.buddyByGuid`)
    uint dataFlags;
    int[4] dataint;      /// `textId`: texts, emotes or spells to choose from
    float x, y, z, o;
    uint conditionId;

    /// Whether its buddy is a creature (else a game object).
    @property bool creatureBuddy() const pure nothrow @nogc @safe
    {
        switch (command)
        {
        case ScriptCommand.terminateScript, ScriptCommand.setFacing:
            return !(dataFlags & ScriptFlag.buddyByGo);
        case ScriptCommand.respawnGameObject, ScriptCommand.despawnGameObject, 11, 12, 13, 27, 43:
            return false;
        default:
            return true;
        }
    }

    /// Steps whose effect can be applied by the node simulating one selected creature.
    bool runsAtCreature() const pure nothrow @nogc @safe
    {
        switch (command)
        {
        case ScriptCommand.talk, ScriptCommand.emote, ScriptCommand.moveTo, ScriptCommand.flagSet,
            ScriptCommand.flagRemove, ScriptCommand.removeAura, ScriptCommand.castSpell, ScriptCommand.despawnSelf,
            ScriptCommand.setFaction, ScriptCommand.morphToEntryOrModel, ScriptCommand.mountToEntryOrModel,
            ScriptCommand.movement, ScriptCommand.standState, ScriptCommand.modifyNpcFlags, ScriptCommand.pauseWaypoints,
            ScriptCommand.setFacing, ScriptCommand.startRelayScript, ScriptCommand.setEventPhase, ScriptCommand.incrementEventPhase,
            ScriptCommand.setRun, ScriptCommand.attackStart, ScriptCommand.fieldSet, ScriptCommand.setActiveObject, ScriptCommand.setEquipmentSlots,
            ScriptCommand.modifyUnitFlags, ScriptCommand.setSheathe, ScriptCommand.moveDynamic, ScriptCommand.setHover,
            ScriptCommand.setGossipMenu, ScriptCommand.updateTemplate:
            return true;
        default:
            return false;
        }
    }

    /// Identifies the exact row on a peer regardless of ordering of tied delay and priority.
    uint fingerprint() const
    {
        import dmangos.bytes : ByteReader, ByteWriter;
        import dmangos.serialization : serialize;
        import std.digest.crc : crc32Of;

        ByteWriter bytes;
        serialize(bytes, this);
        const checksum = crc32Of(bytes.data);
        auto reader = ByteReader(checksum[]);
        return reader.read!uint;
    }

    /// Whether any kind of buddy is asked for.
    @property bool wantsBuddy() const pure nothrow @nogc @safe
    {
        return buddyEntry || (dataFlags & (ScriptFlag.buddyByGuid | ScriptFlag.buddyByPool)) != 0;
    }
}

/// The scripts of every table, and the relay groups.
final class DbScriptData
{
    const(DbScriptStep)[][uint][DbScriptType.max + 1] scripts; /// by table, by script id: steps in order
    uint[][uint] relayGroups;                                  /// `dbscript_random_templates` of type 1

    uint[uint] summonRelays; /// spawn-data template ID -> relay started by a temporary summon

    /// The steps of script `id` of `type`, in the order they run.
    const(DbScriptStep)[] steps(DbScriptType type, uint id) const
    {
        return scripts[type].get(id, null);
    }

    /// Every step can run immediately on the selected creature without resolving another actor.
    package(dmangos.world) bool targetsOnly(uint spell) const
    {
        const plan = steps(DbScriptType.spell, spell);
        foreach (ref step; plan)
        {
            if (step.delay || step.conditionId || step.wantsBuddy)
                return false;
            if (step.command == ScriptCommand.despawnSelf && !step.dataFlags)
                continue;
            if (step.command != ScriptCommand.castSpell
                || step.dataFlags != (ScriptFlag.reverseDirection | ScriptFlag.sourceTargetsSelf))
                return false;
        }
        return plan.length != 0;
    }

    /// One of the relay scripts of group `templateId`, chosen at random; 0 if none.
    uint randomRelay(uint templateId) const
    {
        import std.random : uniform;

        const group = relayGroups.get(templateId, null);
        return group.length ? group[uniform(0, group.length)] : 0;
    }

    /// Adds a step (in delay and priority order).
    void add(DbScriptType type, DbScriptStep step)
    {
        import std.algorithm.sorting : sort;

        auto list = scripts[type].get(step.id, null).dup;
        list ~= step;
        list.sort!((a, b) => a.delay != b.delay ? a.delay < b.delay : a.priority < b.priority);
        scripts[type][step.id] = list;
    }

    /// Reads the `dbscripts_on_*` tables, relay groups and creature spawn relays.
    static DbScriptData load(MySqlConnection world)
    {
        import dmangos.log : info;

        auto data = new DbScriptData;
        size_t count;
        static foreach (type; 0 .. DbScriptType.max + 1)
        {{
            DbScriptStep[][uint] byId;
            enum query = "SELECT id, delay, priority, command, data_long_1, data_long_2, data_long_3, "
                ~ "buddy_creature_def_id, search_radius, data_flags, data_int_1, data_int_2, data_int_3, data_int_4, x, y, z, "
                ~ "orientation, condition_id FROM db_script WHERE kind = '" ~ dbScriptKinds[type] ~ "' ORDER BY id, delay, step";
            foreach (row; world.query!query())
            {
                DbScriptStep s;
                s.id = row.get!uint(0);
                s.delay = row.get!uint(1); // milliseconds
                s.priority = row.get!uint(2);
                s.command = row.get!uint(3);
                s.datalong = row.get!uint(4);
                s.datalong2 = row.get!uint(5);
                s.datalong3 = row.get!uint(6);
                s.buddyEntry = row.get!uint(7);
                s.searchRadius = row.get!uint(8);
                s.dataFlags = row.get!uint(9);
                foreach (i; 0 .. 4)
                    s.dataint[i] = row.get!int(10 + i);
                s.x = row.get!float(14);
                s.y = row.get!float(15);
                s.z = row.get!float(16);
                s.o = row.get!float(17);
                s.conditionId = row.get!uint(18);
                enum uint doriusShotScript = 8338, marksmanHit = 12198, dorius = 8284; // the marksman shoots Dorius, the buddy
                if (type == DbScriptType.relay && s.id == doriusShotScript && s.command == ScriptCommand.castSpell
                    && s.datalong == marksmanHit && s.buddyEntry == dorius && s.dataFlags == 0)
                    s.dataFlags = ScriptFlag.buddyAsTarget;
                byId[s.id] ~= s;
                ++count;
            }
            foreach (id, steps; byId)
                data.scripts[type][id] = steps;
        }}
        foreach (row; world.query!"SELECT id, target_id FROM db_script_random WHERE type = 1"())
            data.relayGroups[row.get!uint(0)] ~= row.get!uint(1);
        foreach (row; world.query!"SELECT id, relay_id FROM creature_spawn_data_def WHERE relay_id <> 0"())
            data.summonRelays[row.get!uint(0)] = row.get!uint(1);
        info!"%s database script steps"(count);
        return data;
    }
}

/// One of a step's sources or targets: a player, a creature or a game object on the map.
struct ScriptThing
{
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.objects.gameobject : GameObject;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.cluster.replication : Replica;
    import dmangos.world.objects.updatefields : TypeId;

    ulong guid;
    Position position;
    Creature creature;   /// if it is one
    GameObject go;       /// ditto
    Replica mirror;      /// observed location, with authority on its own node

    /// Whether there is one.
    @property bool exists() const pure nothrow @nogc @safe
    {
        return guid != 0;
    }

    /// Whether it is a creature or a game object .
    @property bool creatureOrGo() const
    {
        return creature !is null || go !is null || (mirror !is null && mirror.fieldsOf.type != TypeId.player);
    }

    @property bool isCreature() const
    {
        return creature !is null || (mirror !is null && mirror.fieldsOf.type == TypeId.unit);
    }
}

/// Whether a script starts again while the same one runs (`Map::ScriptExecutionParam`).
enum ScriptUnique
{
    no,       /// it always starts
    bySource, /// not while it runs with the same source (`SCRIPT_EXEC_PARAM_UNIQUE_BY_SOURCE`)
    byTarget, /// not while it runs with the same target (`SCRIPT_EXEC_PARAM_UNIQUE_BY_TARGET`)
}

/// A script under way on a map: its steps, from one start.
final class ScriptRun
{
    DbScriptType type;
    uint id;
    const(DbScriptStep)[] steps;
    size_t next;            /// the step to run next
    uint elapsed;           /// milliseconds since it began
    uint mapId;
    uint instanceId;        /// the map's dungeon instance (0: none)
    ulong source, target;   /// the objects it began with (0: none)
    ulong anchor;           /// outdoor world object whose region carries this run
    ulong home = noCell;    /// also retained if the anchor despawns during the run
    bool waitForSource, waitForTarget; /// players present when the old owner released the copy
    long waitForPlayersUntil;
    ushort outdoorOrigin;
    ulong outdoorSequence;
    long outdoorStartedAt;
    long outdoorRetryAt;
    bool outdoorSaved;
    bool waitingForSummons;
    /// The claim of step `next` failed without an answer, and may have committed (`claimOutdoorStep`).
    bool claimInDoubt;
    /// What that step staged: published as it was if the claim did commit (its summons' rows name their guids).
    OutdoorScriptStep* stagedInDoubt;

    this(DbScriptType type, uint id, uint mapId, uint instanceId, ulong source, ulong target,
        const(DbScriptStep)[] steps)
    {
        this.type = type;
        this.id = id;
        this.mapId = mapId;
        this.instanceId = instanceId;
        this.source = source;
        this.target = target;
        this.steps = steps;
    }
}

package(dmangos.world) struct ScriptQuestEffect
{
    enum Kind { explored, failed, kill }

    Character player;
    Kind kind;
    uint id;
    ulong rewarder;

    void apply(QuestStatus[uint]* proposed = null)
    {
        final switch (kind)
        {
        case Kind.explored: player.quests.areaExploredOrEventHappens(id, proposed); break;
        case Kind.failed: player.quests.failQuest(id, proposed); break;
        case Kind.kill: player.quests.scriptKillCredit(id, rewarder, proposed); break;
        }
    }
}

package(dmangos.world) struct ScriptCreatureSpawn
{
    Creature creature;
    uint relay;
    ulong target;
    QuestActorCheckpoint checkpoint;
    ScriptRun relayRun;
}

package(dmangos.world) struct ScriptSummonPayload
{
    uint entry, duration, relay;
    Position at;
    ulong source, target;
}

package(dmangos.world) struct OutdoorObjectPayload
{
    uint entry;
    long expiresAt;
    Position at;
}

package(dmangos.world) struct OutdoorOpenableAction
{
    ulong guid;
    uint seconds;
    bool open;
}

package(dmangos.world) struct OutdoorScriptedObject
{
    ulong guid;
    uint seconds;
}

package(dmangos.world) struct OutdoorOpenableState
{
    long resetAt;
    bool open;
    long expiresAt;
}

package(dmangos.world) struct OutdoorScriptStep
{
    imported!"dmangos.cluster.protocol".ScriptQuestCredit[] credits;
    private QuestStatus[uint][Character] rows;
    ScriptQuestEffect[] effects;
    ScriptCreatureSpawn[] summons;
    QuestActorCheckpoint[] changedActors;
    ScriptRun[] relays;
    OutdoorScriptCheckpoint[] relayCheckpoints;
    OutdoorSummonRequest[] forwards;
    OutdoorWorldState[] worldStates;
    ulong parentHome;
    void delegate()[] afterCommit;

    void add(ScriptQuestEffect effect)
    {
        effect.apply(&rows.require(effect.player, null));
        effects ~= effect;
    }

    OutdoorQuestUpdate[] updates()
    {
        OutdoorQuestUpdate[] result;
        foreach (player, quests; rows)
            if (quests.length)
                result ~= OutdoorQuestUpdate(player.state.lowGuid, quests.values);
        return result;
    }

    QuestActorCheckpoint[] actorCheckpoints()
    {
        auto result = changedActors;
        foreach (ref summon; summons)
            if (summon.checkpoint.actor)
                result ~= summon.checkpoint;
        return result;
    }

    void discardUnpublishedSummons()
    {
        foreach (ref summon; summons)
            if (summon.creature !is null)
                summon.creature.ai.releaseBehaviour();
    }
}

/**
 * The database scripts under way on this node (`WorldContext.dbScripts`): starting a script, the steps due each
 * tick, the commands, and their checkpoints across the cluster.
 */
final class DbScripts
{
    import dmangos.bytes : ByteReader, ByteWriter;
    import dmangos.world.objects : temporaryCounterStart;
    import dmangos.world.core.context : WorldContext;

    private WorldContext context;

    ///
    this(WorldContext context)
    {
        this.context = context;
    }

    import dmangos.cluster.protocol : ScriptCreatureStep, ScriptGameObject, ScriptQuestCredit;
    import dmangos.world.spells.ids;
    import std.random : uniform;
    import dmangos.log : trace;
    import dmangos.world.creatures.dbscripts;
    import dmangos.world.creatures.dbscripts : OutdoorObjectPayload, OutdoorOpenableAction, OutdoorOpenableState, OutdoorScriptedObject,
        OutdoorScriptStep, ScriptCreatureSpawn, ScriptQuestEffect, ScriptSummonPayload;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.data.database : OutdoorScriptCheckpoint, OutdoorSummonKind, OutdoorSummonRequest, OutdoorWorldState, QuestActorCheckpoint;
    import dmangos.world.objects.gameobject : GameObject;
    import dmangos.world.core.grid : noCell;
    import dmangos.world.core.map : GameObjectOnMap, Map;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.cluster.replication : Replica;

    private ScriptRun[] scriptRuns;
    private bool retryOutdoorScriptRecovery;
    private long nextOutdoorScriptRecovery;
    private long nextOutdoorSummonPoll;

    bool delegate(ushort, const ref ScriptGameObject) sendScriptGameObject;
    private ulong[ushort] lastScriptGameObject;
    bool delegate(ushort, const ref ScriptCreatureStep) sendScriptCreatureStep;
    private ulong[ushort] lastCreatureStep;

    void scriptCreatureStepArrived(ushort peer, const ref ScriptCreatureStep message)
    {
        enum maxTransitMs = 2_000;
        if (!peer || message.sequence <= lastCreatureStep.get(peer, 0) || !context.canWrite()
            || message.table > DbScriptType.max || cast(int) (context.fleet.transportNow() - message.sentAt) > maxTransitMs)
            return;
        if (context.clientData.maps.lookup(message.map) is null || context.dungeons.instanceable(message.map))
            return;
        lastCreatureStep[peer] = message.sequence;
        const type = cast(DbScriptType) message.table;
        foreach (ref step; context.worldData.dbScripts.steps(type, message.script))
        {
            if (step.fingerprint != message.fingerprint)
                continue;
            if (step.command == ScriptCommand.tempSpawnCreature)
            {
                const at = Position(message.x, message.y, message.z, message.orientation);
                if (message.source && message.actor == message.source
                    && ((step.x == 0 && step.y == 0 && step.z == 0) || at == Position(step.x, step.y, step.z, step.o)))
                    placeScriptCreature(context.map(message.map), step, at, message.source, message.target, type, peer,
                        message.forwarded);
                return;
            }
            auto region = context.existingMap(message.map, 0);
            if (!step.runsAtCreature || region is null)
                return;
            auto source = scriptObject(region, message.source), target = scriptObject(region, message.target);
            const actor = scriptActor(step, source, target);
            if (actor.guid != message.actor || !actor.isCreature)
                return;
            if (actor.creature !is null)
                executeScriptCommand(type, step, region, source, target, conditionChecked: true);
            else if (!message.forwarded && actor.mirror.owner && actor.mirror.owner != peer
                && actor.mirror.owner != context.nodeId && sendScriptCreatureStep !is null)
            {
                ScriptCreatureStep next = message;
                next.sequence = context.nextGameplaySequence();
                next.forwarded = true;
                sendScriptCreatureStep(actor.mirror.owner, next);
            }
            return;
        }
    }

    void scriptGameObjectArrived(ushort peer, const ref ScriptGameObject command)
    {
        if (!peer || command.sequence <= lastScriptGameObject.get(peer, 0) || !context.canWrite()
            || command.action > ScriptGameObject.Action.max
            || context.clientData.maps.lookup(command.map) is null || context.dungeons.instanceable(command.map))
            return;
        lastScriptGameObject[peer] = command.sequence;
        final switch (command.action)
        {
        case ScriptGameObject.Action.summon:
            placeWildGameObject(context.map(command.map), command.entry,
                Position(command.x, command.y, command.z, command.orientation), command.delay, peer, command.forwarded);
            break;
        case ScriptGameObject.Action.respawn, ScriptGameObject.Action.despawn,
            ScriptGameObject.Action.open, ScriptGameObject.Action.close:
            scriptGameObjectAction(context.map(command.map), command.target, command.delay, command.action, peer, command.forwarded);
            break;
        }
    }

    /// The scripts under way.
    @property size_t runningScripts() const
    {
        return scriptRuns.length;
    }

    /**
     * Script `id` of `type` begins on `map` with `source` and `target` (either
     * may be 0); false if there is no such script. With `unique`, not while it runs already for the same source
     * or target (true: it is under way).
     */
    bool startScript(DbScriptType type, uint id, Map map, ulong source, ulong target,
        ScriptUnique unique = ScriptUnique.no)
    {
        if (map is null || id == 0)
            return false;
        const steps = context.worldData.dbScripts.steps(type, id);
        if (steps.length == 0)
            return false;
        if (unique != ScriptUnique.no)
            foreach (run; scriptRuns)
                if (run.type == type && run.id == id && run.next < run.steps.length && run.mapId == map.id
                        && run.instanceId == map.instanceId
                        && (unique == ScriptUnique.bySource ? run.source == source : run.target == target))
                    return true;
        auto run = prepareScriptRun(type, id, map, source, target, steps);
        trackOutdoorScript(run);
        scriptRuns ~= run;
        return true;
    }

    private static ScriptRun prepareScriptRun(DbScriptType type, uint id, Map map, ulong source, ulong target,
        const(DbScriptStep)[] steps)
    {
        auto run = new ScriptRun(type, id, map.id, map.instanceId, source, target, steps);
        if (!run.instanceId)
        {
            run.home = map.migrantHome(source);
            run.anchor = source;
            if (run.home == noCell)
            {
                run.home = map.migrantHome(target);
                run.anchor = target;
            }
        }
        return run;
    }

    private long scriptClock()
    {
        return context.startUnixMillis + (context.clock() - context.startClock).total!"msecs";
    }

    private void trackOutdoorScript(ScriptRun run, bool force = false)
    {
        if (context.config.cluster.enabled && !run.instanceId && run.home != noCell && (force || run.steps[$ - 1].delay))
        {
            run.outdoorOrigin = context.config.cluster.nodeId;
            run.outdoorSequence = context.nextGameplaySequence();
            run.outdoorStartedAt = scriptClock() - run.elapsed;
        }
    }

    private static uint outdoorScriptFingerprint(const(DbScriptStep)[] steps)
    {
        import dmangos.serialization : serialize;
        import std.digest.crc : crc32Of;

        ByteWriter rows;
        foreach (ref step; steps)
            serialize(rows, step);
        const checksum = crc32Of(rows.data);
        auto reader = ByteReader(checksum[]);
        return reader.read!uint;
    }

    private OutdoorScriptCheckpoint outdoorScriptState(ScriptRun run, Map map, bool localPlayers = true)
    {
        import dmangos.world.instances.scripthost : toHex;

        ByteWriter state;
        state.put(cast(ubyte) run.type);
        state.put(run.id);
        state.put(outdoorScriptFingerprint(run.steps));
        state.put(run.outdoorStartedAt);
        state.put(run.source);
        state.put(run.target);
        state.put(run.anchor);
        state.put(localPlayers && map.find(run.source) !is null);
        state.put(localPlayers && map.find(run.target) !is null);
        return OutdoorScriptCheckpoint(run.outdoorOrigin, run.outdoorSequence, run.mapId, cast(uint) run.next,
            run.home, toHex(state.data));
    }

    private bool beginOutdoorRun(ScriptRun run, Map map)
    {
        import dmangos.log : warning;
        import dmangos.mysql : DatabaseException;

        const row = outdoorScriptState(run, map);
        try
        {
            foreach (guid; [run.source, run.target])
                if (auto session = context.onlinePlayer(guid))
                    if (session.state !is null && session.currentMap is map && !session.transferring)
                    {
                        session.quests.save();
                        const progress = session.state.progress(session.secondsInWorld());
                        context.database.saveProgress(progress);
                    }
            if (!context.database.beginOutdoorScript(context.config.realmId, row))
            {
                // A rejected write can also mean that an earlier attempt committed before its connection broke.
                run.next = run.steps.length;
                retryOutdoorScriptRecovery = true;
                return false;
            }
            run.outdoorSaved = true;
            return true;
        }
        catch (DatabaseException error)
        {
            warning!"outdoor script %s: could not save its start: %s"(run.id, error.msg);
            run.outdoorRetryAt = context.unixTime + 1;
            return false;
        }
    }

    private bool claimOutdoorStep(ScriptRun run, Map map, const ref DbScriptStep step, bool finished,
        OutdoorScriptStep* planned)
    {
        import dmangos.log : warning;
        import dmangos.mysql : DatabaseException;

        try
        {
            if (run.claimInDoubt)
                final switch (earlierClaim(run, finished))
                {
                case EarlierClaim.committed:
                    run.claimInDoubt = false;
                    if (planned !is null && run.stagedInDoubt !is null)
                        *planned = *run.stagedInDoubt;
                    run.stagedInDoubt = null;
                    run.waitingForSummons = planned !is null && planned.forwards.length != 0;
                    return true;
                case EarlierClaim.notCommitted:
                    run.claimInDoubt = false;
                    if (run.stagedInDoubt !is null)
                        run.stagedInDoubt.discardUnpublishedSummons();
                    run.stagedInDoubt = null;
                    break; // claimed again below, staged afresh
                case EarlierClaim.elsewhere:
                    run.claimInDoubt = false;
                    if (run.stagedInDoubt !is null)
                        run.stagedInDoubt.discardUnpublishedSummons();
                    run.stagedInDoubt = null;
                    run.next = run.steps.length;
                    retryOutdoorScriptRecovery = true;
                    return false;
                }
            if (planned !is null)
            {
                planned.parentHome = run.home;
                runScriptStep(run.type, step, map, run.source, run.target, planned);
                foreach (i, ref request; planned.forwards)
                {
                    request.origin = run.outdoorOrigin;
                    request.sequence = run.outdoorSequence;
                    request.cursor = cast(uint) run.next;
                    request.ordinal = cast(uint) i;
                }
            }
            if (context.database.advanceOutdoorScript(context.config.realmId, run.outdoorOrigin, run.outdoorSequence,
                    cast(uint) run.next, finished, planned is null ? null : planned.updates(),
                    planned is null ? null : planned.actorCheckpoints(),
                    planned is null ? null : planned.relayCheckpoints, planned is null ? null : planned.forwards,
                    planned is null ? null : planned.worldStates, planned is null ? null : planned.credits))
            {
                run.waitingForSummons = planned !is null && planned.forwards.length != 0;
                return true;
            }
            run.next = run.steps.length;
            retryOutdoorScriptRecovery = true;
        }
        catch (DatabaseException error)
        {
            // The COMMIT may have gone through with its answer lost and the retry unable to reconnect: whether the
            // step is ours is read back before it is claimed again (`earlierClaim`), and what it staged is kept.
            warning!"outdoor script %s: could not claim step %s: %s"(run.id, run.next, error.msg);
            if (!run.claimInDoubt && planned !is null)
            {
                run.stagedInDoubt = new OutdoorScriptStep;
                *run.stagedInDoubt = *planned;
                *planned = OutdoorScriptStep.init; // kept, not discarded with the caller's copy
            }
            run.claimInDoubt = true;
            run.outdoorRetryAt = context.unixTime + 1;
        }
        return false;
    }

    private enum EarlierClaim
    {
        committed,    /// the cursor moved past the step (or the finished run's row is gone): the step is this run's
        notCommitted, /// the cursor still waits at the step
        elsewhere,    /// anything else: another owner has taken the run on
    }

    /// Reads back whether a claim of `run.next` whose answer was lost committed. Throws if it cannot read.
    private EarlierClaim earlierClaim(ScriptRun run, bool finished)
    {
        foreach (ref row; context.database.loadOutdoorScripts(context.config.realmId))
            if (row.origin == run.outdoorOrigin && row.sequence == run.outdoorSequence)
            {
                if (row.cursor == run.next)
                    return EarlierClaim.notCommitted;
                return !finished && row.cursor == run.next + 1 ? EarlierClaim.committed : EarlierClaim.elsewhere;
            }
        return finished ? EarlierClaim.committed : EarlierClaim.elsewhere;
    }

    package(dmangos.world) void restoreOutdoorScripts(const(imported!"dmangos.cluster.regions".Region)[] gained = null)
    {
        import dmangos.log : warning;
        import dmangos.mysql : DatabaseException;
        import dmangos.world.data.database : OutdoorScriptCheckpoint;
        import dmangos.world.instances.scripthost : fromHex;
        import std.algorithm.comparison : clamp;
        import std.algorithm.searching : any;

        if (!context.config.cluster.enabled)
            return;
        const allOwned = retryOutdoorScriptRecovery && context.cluster.sharesCells;
        if (!allOwned && !gained.any!(r => context.recovery.physicalWorldRegion(r)))
            return;
        if (!context.canWrite())
        {
            retryOutdoorScriptRecovery = true;
            return;
        }
        OutdoorScriptCheckpoint[] saved;
        try
        {
            saved = context.database.loadOutdoorScripts(context.config.realmId);
            retryOutdoorScriptRecovery = false;
        }
        catch (DatabaseException error)
        {
            warning!"outdoor scripts: could not read pending work: %s"(error.msg);
            retryOutdoorScriptRecovery = true;
            nextOutdoorScriptRecovery = context.unixTime + 1;
            return;
        }
        foreach (ref row; saved)
        {
            if (allOwned ? !context.cluster.ownsCell(row.map, row.home)
                : !gained.any!(r => context.recovery.physicalWorldRegion(r) && r.map == row.map && r.rect.containsKey(row.home)))
                continue;
            if (scriptRuns.any!(run => run.outdoorOrigin == row.origin && run.outdoorSequence == row.sequence))
                continue;
            try
            {
                auto reader = ByteReader(fromHex(row.state));
                const type = cast(DbScriptType) reader.read!ubyte;
                const id = reader.read!uint, fingerprint = reader.read!uint, started = reader.read!long;
                const source = reader.read!ulong, target = reader.read!ulong, anchor = reader.read!ulong;
                const waitForSource = reader.read!bool, waitForTarget = reader.read!bool;
                const steps = type <= DbScriptType.max ? context.worldData.dbScripts.steps(type, id) : null;
                if (row.cursor >= steps.length || fingerprint != outdoorScriptFingerprint(steps))
                {
                    warning!"outdoor script %s changed while pending; discarding checkpoint"(id);
                    context.database.advanceOutdoorScript(context.config.realmId, row.origin, row.sequence, row.cursor, finished: true);
                    continue;
                }
                context.map(row.map).loadCell(row.home);
                auto run = new ScriptRun(type, id, row.map, 0, source, target, steps);
                run.next = row.cursor;
                run.elapsed = cast(uint) clamp(scriptClock() - started, 0L, cast(long) uint.max);
                run.anchor = anchor;
                run.home = row.home;
                run.outdoorOrigin = row.origin;
                run.outdoorSequence = row.sequence;
                run.outdoorStartedAt = started;
                run.outdoorSaved = true;
                run.waitingForSummons = row.waitingForSummons;
                run.waitForSource = waitForSource;
                run.waitForTarget = waitForTarget;
                if (waitForSource || waitForTarget)
                    run.waitForPlayersUntil = context.unixTime + (long(context.config.cluster.leaseMs) + context.config.cluster.failureTimeoutMs
                        + 6_999) / 1000;
                scriptRuns ~= run;
            }
            catch (Exception error)
                warning!"outdoor script %s/%s could not be restored: %s"(row.origin, row.sequence, error.msg);
        }
    }

    /// Move outdoor scripts with their first local world object and keep their completed steps consumed.
    package(dmangos.world) imported!"dmangos.world.cluster.migration".Migrant[] takeRegionScriptRuns(Map map,
        const ref imported!"dmangos.cluster.regions".Region region)
    {
        import std.algorithm.mutation : remove;
        import dmangos.world.cluster.migration : Migrant, MigrantKind;

        Migrant[] runs;
        const now = context.fleet.transportNow();
        foreach (run; scriptRuns)
        {
            if (run.mapId != map.id || run.instanceId || run.home == noCell || run.next >= run.steps.length)
                continue;
            const knownHome = map.migrantHome(run.anchor);
            const home = run.outdoorSaved || knownHome == noCell ? run.home : knownHome;
            if (!region.rect.containsKey(home))
                continue;
            if (region.next && !run.outdoorSaved)
            {
                ByteWriter w;
                w.put(cast(ubyte) run.type);
                w.put(cast(uint) run.next);
                w.put(run.elapsed);
                w.put(now);
                w.put(run.source);
                w.put(run.target);
                w.put(run.anchor);
                runs ~= Migrant(MigrantKind.scriptRun, run.id, home, w.data);
            }
            run.next = run.steps.length;
        }
        scriptRuns = scriptRuns.remove!(run => run.next >= run.steps.length);
        return runs;
    }

    package(dmangos.world) void restoreRegionScriptRun(uint mapId, const ref imported!"dmangos.world.cluster.migration".Migrant migrant)
    {
        import std.algorithm.comparison : max, min;

        auto r = ByteReader(migrant.state);
        const type = cast(DbScriptType) r.read!ubyte;
        const next = r.read!uint, elapsed = r.read!uint;
        const transit = max(0, cast(int)(context.fleet.transportNow() - r.read!uint));
        const source = r.read!ulong, target = r.read!ulong, anchor = r.read!ulong;
        if (type > DbScriptType.max || (anchor != source && anchor != target))
            return;
        const steps = context.worldData.dbScripts.steps(type, migrant.spawn);
        if (next >= steps.length)
            return;
        auto run = new ScriptRun(type, migrant.spawn, mapId, 0, source, target, steps);
        run.next = next;
        run.elapsed = cast(uint) min(uint.max, cast(ulong) elapsed + transit);
        run.anchor = anchor;
        run.home = migrant.home;
        trackOutdoorScript(run);
        scriptRuns ~= run;
    }

    /// Saves pending database script steps. A transfer detaches them from the old map.
    package(dmangos.world) void saveDungeonScriptRuns(uint mapId, ref ByteWriter w, bool departing, uint onlyInstance = 0,
        const(uint)[] selected = null)
    {
        import std.algorithm.mutation : remove;
        import std.algorithm.searching : canFind;

        const countAt = w.length;
        w.put(0u);
        uint count;
        const now = context.unixTime;
        foreach (run; scriptRuns)
        {
            if (run.mapId != mapId || run.instanceId == 0 || (onlyInstance && run.instanceId != onlyInstance)
                || run.next >= run.steps.length || (selected.length && !selected.canFind(run.id)))
                continue;
            auto copy = context.dungeons.instanceMap(run.instanceId);
            if (copy is null)
                continue;
            ++count;
            const sourcePresent = run.source && copy.find(run.source) !is null;
            const targetPresent = run.target && copy.find(run.target) !is null;
            const awaitingPlayers = run.waitForPlayersUntil > now;
            enum playerHandoffGraceSeconds = 10;
            w.put(run.instanceId);
            w.put(cast(ubyte) run.type);
            w.put(run.id);
            w.put(cast(uint) run.next);
            w.put(run.elapsed);
            w.put(run.source);
            w.put(run.target);
            w.put(sourcePresent || (awaitingPlayers && run.waitForSource));
            w.put(targetPresent || (awaitingPlayers && run.waitForTarget));
            w.put(sourcePresent || targetPresent ? now + playerHandoffGraceSeconds : run.waitForPlayersUntil);
        }
        w.patch(countAt, count);
        if (departing)
            scriptRuns = scriptRuns.remove!(run => run.mapId == mapId && run.instanceId != 0);
    }

    /// Rebuilds transferred runs from the receiver's database without replaying their completed steps.
    package(dmangos.world) void restoreDungeonScriptRuns(uint mapId, ref ByteReader r, bool cold = false)
    {
        foreach (_; 0 .. r.read!uint)
        {
            const instance = r.read!uint;
            const type = cast(DbScriptType) r.read!ubyte;
            const id = r.read!uint;
            const next = r.read!uint;
            const elapsed = r.read!uint;
            const source = r.read!ulong, target = r.read!ulong;
            const waitForSource = r.read!bool, waitForTarget = r.read!bool;
            const waitUntil = r.read!long;
            auto copy = context.dungeons.instanceMap(instance);
            if (copy is null || copy.id != mapId || type > DbScriptType.max)
                continue;
            const steps = context.worldData.dbScripts.steps(type, id);
            if (next >= steps.length)
                continue;
            auto run = new ScriptRun(type, id, mapId, instance, source, target, steps);
            run.next = next;
            run.elapsed = elapsed;
            run.waitForSource = waitForSource;
            run.waitForTarget = waitForTarget;
            run.waitForPlayersUntil = cold && (waitForSource || waitForTarget) ? context.unixTime + 10 : waitUntil;
            scriptRuns ~= run;
        }
    }

    /// Runs the steps whose time has come, `diff` milliseconds on.
    package(dmangos.world) void updateScripts(uint diff)
    {
        pollOutdoorSummons();
        if (retryOutdoorScriptRecovery && context.unixTime >= nextOutdoorScriptRecovery)
            restoreOutdoorScripts();
        // A copy: a step may start a relay script.
        foreach (run; scriptRuns.dup)
        {
            run.elapsed += diff > uint.max - run.elapsed ? uint.max - run.elapsed : diff;
            auto map = context.existingMap(run.mapId, run.instanceId);
            if (map !is null && run.outdoorSequence && (context.unixTime < run.outdoorRetryAt || !context.canWrite()
                    || !context.cluster.ownsCell(run.mapId, run.home)
                    || (!run.outdoorSaved && !beginOutdoorRun(run, map))))
                continue;
            if (run.waitingForSummons && !outdoorSummonsDone(run))
                continue;
            if (map !is null && run.waitForPlayersUntil)
            {
                if (context.unixTime < run.waitForPlayersUntil
                    && ((run.waitForSource && map.find(run.source) is null)
                        || (run.waitForTarget && map.find(run.target) is null)))
                    continue;
                run.waitForPlayersUntil = 0;
            }
            while (map !is null && run.next < run.steps.length && run.steps[run.next].delay <= run.elapsed)
            {
                const step = &run.steps[run.next];
                if (run.outdoorSaved)
                {
                    // A termination check has no side effects. Decide it before committing the cursor.
                    const terminator = step.command == ScriptCommand.terminateScript
                        || step.command == ScriptCommand.terminateCondition;
                    const stops = terminator && runScriptStep(run.type, *step, map, run.source, run.target);
                    import std.algorithm.comparison : among;

                    const stagesEffects = step.command.among(ScriptCommand.questExplored, ScriptCommand.killCredit,
                        ScriptCommand.tempSpawnCreature, ScriptCommand.openDoor, ScriptCommand.closeDoor,
                        ScriptCommand.respawnGameObject, ScriptCommand.despawnGameObject, ScriptCommand.startRelayScript,
                        ScriptCommand.setFaction, ScriptCommand.setWorldState);
                    OutdoorScriptStep planned;
                    scope (exit) planned.discardUnpublishedSummons();
                    if (!claimOutdoorStep(run, map, *step, stops || run.next + 1 == run.steps.length,
                            stagesEffects ? &planned : null))
                        break;
                    run.next = stops ? run.steps.length : run.next + 1;
                    if (!terminator && context.canWrite())
                    {
                        if (stagesEffects)
                            publishOutdoorStep(map, planned);
                        else
                            runScriptStep(run.type, *step, map, run.source, run.target);
                    }
                    if (run.waitingForSummons)
                    {
                        run.outdoorRetryAt = context.unixTime + 1;
                        break;
                    }
                }
                else
                {
                    ++run.next;
                    if (runScriptStep(run.type, *step, map, run.source, run.target))
                    {
                        run.next = run.steps.length;
                        break;
                    }
                }
            }
            if (map is null)
                run.next = run.steps.length;
        }
        import std.algorithm.mutation : remove;

        scriptRuns = scriptRuns.remove!(r => r.next >= r.steps.length);
    }

    private bool outdoorSummonsDone(ScriptRun run)
    {
        import dmangos.log : warning;
        import dmangos.mysql : DatabaseException;

        try
        {
            run.waitingForSummons = context.database.outdoorSummonsPending(context.config.realmId, run.outdoorOrigin, run.outdoorSequence);
            if (!run.waitingForSummons)
                return true;
        }
        catch (DatabaseException error)
            warning!"outdoor script %s: could not read pending summons: %s"(run.id, error.msg);
        run.outdoorRetryAt = context.unixTime + 1;
        return false;
    }

    private void pollOutdoorSummons()
    {
        import dmangos.log : warning;
        import dmangos.mysql : DatabaseException;

        if (!context.config.cluster.enabled || context.config.cluster.gateway || !context.cluster.sharesCells || !context.canWrite()
            || context.unixTime < nextOutdoorSummonPoll)
            return;
        nextOutdoorSummonPoll = context.unixTime + 1;
        try
        {
            foreach (ref request; context.database.loadOutdoorSummons(context.config.realmId))
                if (context.canWrite() && context.cluster.ownsCell(request.map, request.home))
                    deliverOutdoorSummon(request);
        }
        catch (DatabaseException error)
            warning!"outdoor scripts: could not process pending summons: %s"(error.msg);
    }

    private void deliverOutdoorSummon(ref OutdoorSummonRequest request)
    {
        import dmangos.log : warning;
        import dmangos.world.core.grid : cellKeyAt;
        import dmangos.world.instances.scripthost : fromHex;
        import dmangos.serialization : deserialize;

        if (request.kind == OutdoorSummonKind.relay)
        {
            // The sender committed the child with its own cursor. Its new owner only needs to load it.
            retryOutdoorScriptRecovery = true;
            context.database.retireOutdoorSummon(context.config.realmId, request);
            return;
        }
        auto where = context.map(request.map);
        if (request.actor)
        {
            if (request.kind == OutdoorSummonKind.scriptedDespawn)
                publishOutdoorDespawn(where, request.actor);
            else if (request.kind == OutdoorSummonKind.staticDespawn)
            {
                import dmangos.world.objects : counterOf;

                const at = context.database.loadGameObjectRespawns().get(counterOf(request.actor), 0L);
                if (at > context.unixTime && context.canWrite() && context.cluster.ownsCell(request.map, request.home))
                    publishOutdoorDespawn(where, request.actor, at);
            }
            else if (request.kind == OutdoorSummonKind.openable)
            {
                if (request.checkpoint.actor)
                {
                    const installed = request.actor in context.recovery.outdoorQuestActors;
                    if (installed is null || installed.state != request.checkpoint.state)
                    {
                        if (savedOpenableToggle(request.checkpoint.state))
                            restoreOutdoorOpenable(where, request.checkpoint);
                        else if (where.gameObjectAt(request.actor) is null && !context.recovery.restoreQueuedSummon(where, request.checkpoint))
                            return;
                    }
                }
            }
            else if (request.checkpoint.actor && where.creatureAt(request.actor) is null && where.gameObjectAt(request.actor) is null)
            {
                if (!context.recovery.restoreQueuedSummon(where, request.checkpoint))
                    return;
                // A former owner may have committed after this worker loaded the region.
                retryOutdoorScriptRecovery = true;
            }
            if (context.canWrite() && context.cluster.ownsCell(request.map, request.home))
                context.database.retireOutdoorSummon(context.config.realmId, request);
            return;
        }

        if (request.kind == OutdoorSummonKind.gameObject)
            return deliverOutdoorObject(where, request);
        if (request.kind == OutdoorSummonKind.openable)
            return deliverOutdoorOpenable(where, request);
        if (request.kind == OutdoorSummonKind.scriptedObject || request.kind == OutdoorSummonKind.scriptedDespawn
            || request.kind == OutdoorSummonKind.staticDespawn)
            return deliverOutdoorScriptedObject(where, request);

        ScriptSummonPayload payload;
        try
        {
            auto bytes = ByteReader(fromHex(request.state));
            payload = deserialize!ScriptSummonPayload(bytes);
        }
        catch (Exception error)
        {
            warning!"map %s: could not decode an outdoor summon: %s"(request.map, error.msg);
            context.database.retireOutdoorSummon(context.config.realmId, request);
            return;
        }
        if (cellKeyAt(payload.at.x, payload.at.y) != request.home
            || !context.clientData.isValidMapCoord(request.map, payload.at.x, payload.at.y, payload.at.z, payload.at.orientation))
        {
            warning!"map %s: discarded an outdoor summon with an invalid destination"(request.map);
            context.database.retireOutdoorSummon(context.config.realmId, request);
            return;
        }
        auto spawn = prepareScriptCreature(where, payload);
        if (spawn.creature is null)
        {
            warning!"map %s: discarded an outdoor summon for unavailable creature %s"(request.map, payload.entry);
            context.database.retireOutdoorSummon(context.config.realmId, request);
            return;
        }
        OutdoorScriptStep planned;
        scope (exit) planned.discardUnpublishedSummons();
        stageScriptCreature(where, spawn, planned);
        if (!planned.summons[0].checkpoint.actor || !context.database.commitOutdoorSummon(context.config.realmId, request,
                planned.summons[0].checkpoint, planned.relayCheckpoints))
            return;
        request.actor = spawn.creature.guid;
        if (context.canWrite() && context.cluster.ownsCell(request.map, request.home))
        {
            publishOutdoorStep(where, planned);
            context.database.retireOutdoorSummon(context.config.realmId, request);
        }
    }

    private void deliverOutdoorObject(Map where, ref OutdoorSummonRequest request)
    {
        import dmangos.log : warning;
        import dmangos.scripting.api : Location;
        import dmangos.serialization : deserialize;
        import dmangos.world.core.grid : cellKeyAt;
        import dmangos.world.instances.scripthost : fromHex;

        OutdoorObjectPayload payload;
        try
        {
            auto bytes = ByteReader(fromHex(request.state));
            payload = deserialize!OutdoorObjectPayload(bytes);
        }
        catch (Exception error)
        {
            warning!"map %s: could not decode an outdoor object summon: %s"(request.map, error.msg);
            context.database.retireOutdoorSummon(context.config.realmId, request);
            return;
        }
        const proto = payload.entry in context.worldData.gameObjectTemplates;
        const at = payload.at;
        if (payload.expiresAt <= context.unixTime || proto is null || !context.recovery.durableOutdoorObject(where, proto.type)
            || cellKeyAt(at.x, at.y) != request.home || !context.clientData.isValidMapCoord(where.id, at.x, at.y, at.z, at.orientation))
        {
            context.database.retireOutdoorSummon(context.config.realmId, request);
            return;
        }
        auto object = context.summons.prepareGameObjectSummon(where, payload.entry, Location(at.x, at.y, at.z, at.orientation));
        commitOutdoorGameObject(where, request, object, payload.expiresAt);
    }

    private void deliverOutdoorScriptedObject(Map where, ref OutdoorSummonRequest request)
    {
        import dmangos.log : warning;
        import dmangos.serialization : deserialize;
        import dmangos.world.objects.gameobject : GameObjectType;
        import dmangos.world.core.grid : cellKeyAt;
        import dmangos.world.instances.scripthost : fromHex;
        import dmangos.world.objects : counterOf;

        OutdoorScriptedObject action;
        try
        {
            auto bytes = ByteReader(fromHex(request.state));
            action = deserialize!OutdoorScriptedObject(bytes);
        }
        catch (Exception error)
        {
            warning!"map %s: could not decode an outdoor scripted object: %s"(request.map, error.msg);
            context.database.retireOutdoorSummon(context.config.realmId, request);
            return;
        }
        const counter = counterOf(action.guid);
        if (action.guid && scriptGameObjectGuid(counter, where.id) == action.guid)
        {
            const spawn = &context.worldData.gameObjectSpawns[context.gameObjectSpawnIndex[counter]];
            const proto = spawn.entry in context.worldData.gameObjectTemplates;
            const staticDespawn = request.kind == OutdoorSummonKind.staticDespawn;
            if (proto !is null && cellKeyAt(spawn.x, spawn.y) == request.home
                && (staticDespawn ? context.recovery.durableStaticDespawn(*spawn, *proto) : context.recovery.durableScriptedSpawn(*spawn, *proto)))
            {
                if (staticDespawn || request.kind == OutdoorSummonKind.scriptedDespawn)
                {
                    long respawnAt;
                    if (staticDespawn)
                    {
                        where.loadCell(request.home);
                        const object = where.gameObjectAt(action.guid);
                        if (object is null)
                        {
                            context.database.retireOutdoorSummon(context.config.realmId, request);
                            return;
                        }
                        respawnAt = context.objectRespawns.outdoorObjectRespawnDeadline(object);
                    }
                    const chest = proto.type == GameObjectType.chest ? spawn.guid : 0u;
                    if (context.database.commitOutdoorDespawn(context.config.realmId, request, action.guid, chest, respawnAt)
                        && context.canWrite() && context.cluster.ownsCell(request.map, request.home))
                    {
                        request.actor = action.guid;
                        publishOutdoorDespawn(where, action.guid, respawnAt);
                        context.database.retireOutdoorSummon(context.config.realmId, request);
                    }
                    return;
                }
                if (action.seconds && where.findObject(action.guid) is null)
                    return commitOutdoorGameObject(where, request, context.objectFactory.make(*spawn), context.unixTime + action.seconds);
            }
        }
        context.database.retireOutdoorSummon(context.config.realmId, request);
    }

    private void publishOutdoorDespawn(Map where, ulong guid, long respawnAt = 0)
    {
        import dmangos.world.objects : counterOf;

        // The checkpoint is already gone. A clean bundle can still have the former owner's visible copy.
        const counter = counterOf(guid);
        context.recovery.outdoorQuestActors.remove(guid);
        context.objectRespawns.outdoorChests.remove(counter);
        if (respawnAt)
            context.objectRespawns.gameObjectRespawnAt[counter] = respawnAt;
        if (where.gameObjectAt(guid) !is null)
            where.removeObject(guid);
    }

    private void commitOutdoorGameObject(Map where, ref OutdoorSummonRequest request, GameObject object, long expires)
    {
        import dmangos.world.objects.gameobject : GameObjectType;

        bool published;
        scope (exit)
            if (!published)
                context.scripts.destroy(object.behaviour);
        const state = context.recovery.outdoorObjectCheckpoint(where, object, expires);
        const chest = object.type == GameObjectType.chest ? object.spawn.guid : 0u;
        if (!state.actor || !context.database.commitOutdoorSummon(context.config.realmId, request, state, null, chest))
            return;
        request.actor = state.actor;
        if (context.canWrite() && context.cluster.ownsCell(request.map, request.home))
        {
            context.recovery.outdoorQuestActors[state.actor] = state;
            if (chest)
                context.objectRespawns.outdoorChests.remove(chest);
            published = true;
            context.summons.publishGameObjectSummon(where, object, expires);
            context.database.retireOutdoorSummon(context.config.realmId, request);
        }
    }

    private void deliverOutdoorOpenable(Map where, ref OutdoorSummonRequest request)
    {
        import dmangos.log : warning;
        import dmangos.serialization : deserialize, serialize;
        import dmangos.world.objects.gameobject : goStateReady;
        import dmangos.world.instances.scripthost : fromHex, toHex;

        OutdoorOpenableAction action;
        try
        {
            auto bytes = ByteReader(fromHex(request.state));
            action = deserialize!OutdoorOpenableAction(bytes);
        }
        catch (Exception error)
        {
            warning!"map %s: could not decode an outdoor door action: %s"(request.map, error.msg);
            context.database.retireOutdoorSummon(context.config.realmId, request);
            return;
        }
        where.loadCell(request.home);
        auto door = where.gameObjectAt(action.guid);
        if (door is null || where.migrantHome(action.guid) != request.home || !door.canScriptToggleOpenable(action.open))
        {
            context.database.retireOutdoorSummon(context.config.realmId, request);
            return;
        }
        // Opening and closing both use the same toggle as a live door.
        ByteWriter bytes;
        const expires = scriptedGameObjects.get(GameObjectOnMap(where, door.guid), 0L);
        serialize(bytes, OutdoorOpenableState(context.unixTime + action.seconds, door.goState == goStateReady, expires));
        const checkpoint = QuestActorCheckpoint(request.map, action.guid, request.home, 0, context.unixTime, toHex(bytes.data));
        if (!context.database.commitOutdoorSummon(context.config.realmId, request, checkpoint, null))
            return;
        request.actor = action.guid;
        if (context.canWrite() && context.cluster.ownsCell(request.map, request.home))
        {
            restoreOutdoorOpenable(where, checkpoint);
            context.database.retireOutdoorSummon(context.config.realmId, request);
        }
    }

    package(dmangos.world) static bool savedOpenableToggle(string state)
    {
        // The compact toggle has a deadline and a bool, with the visibility deadline appended in newer rows.
        enum toggleSize = (long.sizeof + bool.sizeof) * 2;
        return state.length == toggleSize || state.length == toggleSize + long.sizeof * 2;
    }

    package(dmangos.world) void restoreOutdoorOpenable(Map where, const ref QuestActorCheckpoint checkpoint)
    {
        import dmangos.log : warning;
        import dmangos.world.objects.gameobject : GameObjectType;
        import dmangos.world.core.grid : cellKeyAt;
        import dmangos.world.instances.scripthost : fromHex;
        import dmangos.world.objects : counterOf;
        import std.algorithm.comparison : clamp;

        OutdoorOpenableState state;
        try
        {
            auto bytes = ByteReader(fromHex(checkpoint.state));
            state.resetAt = bytes.read!long;
            state.open = bytes.read!bool;
            if (bytes.remaining)
                state.expiresAt = bytes.read!long;
        }
        catch (Exception error)
        {
            warning!"map %s: could not restore outdoor door %s: %s"(where.id, checkpoint.actor, error.msg);
            context.database.deleteQuestActor(context.config.realmId, checkpoint.actor);
            return;
        }
        where.loadCell(checkpoint.home);
        auto door = where.gameObjectAt(checkpoint.actor);
        bool publish;
        if (door is null && state.expiresAt > context.unixTime)
            if (const spawn = context.gameObjectSpawnOf(counterOf(checkpoint.actor)))
                if (const proto = spawn.entry in context.worldData.gameObjectTemplates)
                    if (proto.type == GameObjectType.button && context.recovery.durableScriptedSpawn(*spawn, *proto) && spawn.map == where.id
                        && cellKeyAt(spawn.x, spawn.y) == checkpoint.home
                        && scriptGameObjectGuid(spawn.guid, where.id) == checkpoint.actor)
                    {
                        door = context.objectFactory.make(*spawn);
                        publish = true;
                    }
        if ((!state.expiresAt || state.expiresAt > context.unixTime) && door !is null && door.doorOrButton
            && (publish || where.migrantHome(door.guid) == checkpoint.home))
        {
            const remaining = cast(int)(clamp(state.resetAt - context.unixTime, 0L, int.max / 1000L) * 1000);
            door.installOpenableState(state.open, remaining);
            if (publish)
                context.summons.publishGameObjectSummon(where, door, state.expiresAt);
            else
                where.flushGameObject(door);
            if (remaining)
            {
                context.recovery.outdoorQuestActors[door.guid] = checkpoint;
                where.wake(door.guid);
                return;
            }
            if (state.expiresAt)
            {
                context.recovery.checkpointOutdoorScriptObject(where, door);
                return;
            }
        }
        context.recovery.outdoorQuestActors.remove(checkpoint.actor);
        context.database.deleteQuestActor(context.config.realmId, checkpoint.actor);
    }

    private void publishOutdoorStep(Map map, ref OutdoorScriptStep planned)
    {
        foreach (ref state; planned.worldStates)
            context.conditions.outdoorWorldStates[state.map][state.id] = state.value;
        foreach (ref effect; planned.effects)
            effect.apply();
        foreach (ref effect; planned.summons)
        {
            auto summon = effect;
            effect.creature = null;
            publishScriptCreature(map, summon);
        }
        scriptRuns ~= planned.relays;
        foreach (action; planned.afterCommit)
            action();
    }

    /// Run the immediate, target-only spell steps on the map that owns the target.
    package(dmangos.world) void applyTargetSpellScript(uint spell, Map map, ulong caster, ulong target)
    {
        foreach (ref step; context.worldData.dbScripts.steps(DbScriptType.spell, spell))
            runScriptStep(DbScriptType.spell, step, map, caster, target);
    }

    /// The object `guid` on `map`: a player there, or a creature or game object; none if it is not there.
    private ScriptThing scriptObject(Map map, ulong guid)
    {
        if (guid == 0)
            return ScriptThing.init;
        if (auto who = map.find(guid))
            return ScriptThing(guid, who.state.position);
        if (auto o = map.findObject(guid))
            return ScriptThing(guid, o.position, cast(Creature) o, cast(GameObject) o, cast(Replica) o);
        return ScriptThing.init;
    }

    private static ScriptThing thing(Creature c)
    {
        return ScriptThing(c.guid, c.position, c, null);
    }

    private static ScriptThing thing(GameObject go)
    {
        return ScriptThing(go.guid, go.position, null, go);
    }

    /// The buddies a step asks for; false if one was asked for but is not there.
    private bool scriptBuddies(const ref DbScriptStep step, Map map, ScriptThing source, ScriptThing target,
        out ScriptThing[] buddies)
    {
        if (!step.wantsBuddy)
            return true;
        import std.algorithm.comparison : among;

        if (step.command.among(ScriptCommand.respawnGameObject, ScriptCommand.despawnGameObject,
            ScriptCommand.openDoor, ScriptCommand.closeDoor))
            return scriptGameObjectBuddies(step, map, source, target, buddies);
        import dmangos.world.objects : counterOf;
        import dmangos.world.objects.updatefields : OBJECT_FIELD_ENTRY, UNIT_FIELD_HEALTH;

        const deadOk = (step.dataFlags & ScriptFlag.buddyIsDespawned) != 0;
        const observeOtherNodes = !map.instanceId && sendScriptCreatureStep !is null
            && (step.runsAtCreature || step.command == ScriptCommand.terminateScript)
            && !(step.dataFlags & (ScriptFlag.buddyIsPet | ScriptFlag.buddyByPool | ScriptFlag.buddyBySpawnGroup
                | ScriptFlag.buddyByStringId));
        if (step.dataFlags & ScriptFlag.buddyByGuid)
        {
            // By its spawn: its guid is made of the entry and the spawn, so look for it by the spawn.
            const spawn = step.searchRadius;
            const at = (source.exists ? source : target).position;
            if (step.creatureBuddy)
            {
                foreach (creature; map.creaturesNear(at, 1000))
                    if (creature.spawn.guid == spawn && creature.alive != deadOk)
                        buddies ~= thing(creature);
                if (observeOtherNodes)
                    foreach (mirror; map.creatureReplicasNear(at, 1000))
                        if (counterOf(mirror.guid) == spawn && (mirror.fields[UNIT_FIELD_HEALTH] != 0) != deadOk)
                            buddies ~= ScriptThing(mirror.guid, mirror.position, null, null, mirror);
            }
            else
                foreach (o; map.objectsNear(at, 1000))
                    if (auto go = cast(GameObject) o)
                        if (go.spawn.guid == spawn)
                            buddies ~= thing(go);
        }
        else if (step.buddyEntry && (step.dataFlags & ScriptFlag.buddyByPool) == 0)
        {
            // Searched for from the source, unless the source is a player and the target is not.
            auto origin = source.exists ? source : target;
            if (!origin.exists)
                return false;
            if (origin.guid == source.guid && !source.creatureOrGo && target.exists)
                origin = target;
            const at = origin.position;
            const range = float(step.searchRadius);
            ScriptThing nearest;
            float best = float.max;
            void consider(ScriptThing candidate)
            {
                if (step.dataFlags & ScriptFlag.allEligibleBuddies)
                {
                    buddies ~= candidate;
                    return;
                }
                const distance = distanceSq(at, candidate.position);
                if (distance < best)
                {
                    best = distance;
                    nearest = candidate;
                }
            }
            if (step.creatureBuddy)
            {
                foreach (creature; map.creaturesNear(at, range))
                {
                    if (creature.template_.entry != step.buddyEntry || creature.alive == deadOk)
                        continue;
                    consider(thing(creature));
                }
                if (observeOtherNodes)
                    foreach (mirror; map.creatureReplicasNear(at, range))
                        if (mirror.fields[OBJECT_FIELD_ENTRY] == step.buddyEntry
                            && (mirror.fields[UNIT_FIELD_HEALTH] != 0) != deadOk)
                            consider(ScriptThing(mirror.guid, mirror.position, null, null, mirror));
            }
            else
                foreach (o; map.objectsNear(at, range))
                    if (auto go = cast(GameObject) o)
                    {
                        if (go.spawn.entry != step.buddyEntry)
                            continue;
                        consider(thing(go));
                    }
            if (nearest.exists)
                buddies ~= nearest;
        }
        else
            return false; // pools and spawn groups: not yet
        return buddies.length > 0 || step.command == ScriptCommand.terminateScript;
    }

    private bool scriptGameObjectBuddies(const ref DbScriptStep step, Map map, ScriptThing source, ScriptThing target,
        ref ScriptThing[] buddies)
    {
        import dmangos.cluster.regions : cellMin, cellMax;
        import dmangos.world.core.grid : cellCoordinate, cellKey;
        import dmangos.world.objects : makeGuid, HighGuid;
        import std.algorithm.comparison : max, min;

        void found(const ref imported!"dmangos.world.objects.gameobject".GameObjectSpawn spawn)
        {
            const guid = makeGuid(HighGuid.gameObject, spawn.entry, spawn.guid);
            // An inactive spawn has no map object. Its position and GUID still select it as a buddy.
            buddies ~= ScriptThing(guid, Position(spawn.x, spawn.y, spawn.z, spawn.orientation), null,
                map.gameObjectAt(guid));
        }

        if (step.dataFlags & ScriptFlag.buddyByGuid)
        {
            context.indexSpawns();
            if (const index = step.searchRadius in context.gameObjectSpawnIndex)
                if (context.worldData.gameObjectSpawns[*index].map == map.id)
                    found(context.worldData.gameObjectSpawns[*index]);
            return buddies.length != 0;
        }
        if (!step.buddyEntry || (step.dataFlags & (ScriptFlag.buddyByPool | ScriptFlag.buddyBySpawnGroup)))
            return false;
        const origin = source.creatureOrGo || !target.exists ? source : target;
        if (!origin.exists)
            return false;
        const cells = map.id in context.worldData.gameObjectCells;
        if (cells is null)
            return false;
        const at = origin.position, radius = cast(float) step.searchRadius;
        const all = (step.dataFlags & ScriptFlag.allEligibleBuddies) != 0;
        float nearest = radius * radius;
        size_t best = size_t.max;
        foreach (x; max(cellMin, cellCoordinate(at.x - radius)) .. min(cellMax, cellCoordinate(at.x + radius) + 1))
            foreach (y; max(cellMin, cellCoordinate(at.y - radius)) .. min(cellMax, cellCoordinate(at.y + radius) + 1))
                foreach (index; cells.get(cellKey(x, y), null))
                {
                    const spawn = &context.worldData.gameObjectSpawns[index];
                    if (spawn.entry != step.buddyEntry)
                        continue;
                    const distance = distanceSq(at, Position(spawn.x, spawn.y, spawn.z));
                    if (distance > nearest)
                        continue;
                    if (all)
                        found(*spawn);
                    else if (best == size_t.max || distance < nearest
                        || (distance == nearest && spawn.guid < context.worldData.gameObjectSpawns[best].guid))
                    {
                        best = index;
                        nearest = distance;
                    }
                }
        if (best != size_t.max)
            found(context.worldData.gameObjectSpawns[best]);
        return buddies.length != 0;
    }

    private static float distanceSq(Position a, Position b)
    {
        return a.distanceSq(b);
    }

    /// Runs the step for each source and target it comes to; true if the script stops here.
    private bool runScriptStep(DbScriptType type, const ref DbScriptStep step, Map map, ulong sourceGuid, ulong targetGuid,
        OutdoorScriptStep* planned = null)
    {
        auto source = scriptObject(map, sourceGuid), target = scriptObject(map, targetGuid);
        stepObjects = [targetGuid, sourceGuid]; // a player not on this map is not in `source` or `target`
        scope (exit)
            stepObjects = null;
        ScriptThing[] buddies;
        if (!scriptBuddies(step, map, source, target, buddies))
            return false;
        ScriptThing[] sources = source.exists ? [source] : null, targets = target.exists ? [target] : null;
        if (step.dataFlags & ScriptFlag.buddyAsTarget)
            targets = buddies;
        else if (buddies.length)
            sources = buddies;
        if (step.dataFlags & ScriptFlag.reverseDirection)
        {
            auto swap = sources;
            sources = targets;
            targets = swap;
        }
        if (step.dataFlags & ScriptFlag.sourceTargetsSelf)
            targets = sources;
        if (step.command == ScriptCommand.terminateScript)
            return terminates(step, map, sources.length ? sources[0] : ScriptThing.init,
                targets.length ? targets[0] : ScriptThing.init, buddies.length > 0);
        bool dispatch(ScriptThing source, ScriptThing target)
        {
            if (planned is null)
                return dispatchScriptCommand(type, step, map, source, target);
            return executeScriptCommand(type, step, map, source, target, conditionChecked: false, planned);
        }
        bool stop;
        if (targets.length)
        {
            foreach (s; sources)
                foreach (t; targets)
                    stop |= dispatch(s, t);
        }
        else
            foreach (s; sources)
                stop |= dispatch(s, ScriptThing.init);
        // A step with no source at all may still act on its target (kill credit, quest explored).
        if (sources.length == 0 && targets.length)
            foreach (t; targets)
                stop |= dispatch(ScriptThing.init, t);
        return stop;
    }

    private static ScriptThing scriptActor(const ref DbScriptStep step, ScriptThing source, ScriptThing target)
    {
        return step.command == ScriptCommand.despawnSelf && target.isCreature ? target : source;
    }

    private bool dispatchScriptCommand(DbScriptType type, const ref DbScriptStep step, Map map,
        ScriptThing source, ScriptThing target)
    {
        const actor = scriptActor(step, source, target);
        if (!step.runsAtCreature || !actor.isCreature || actor.mirror is null)
            return executeScriptCommand(type, step, map, source, target);
        if (map.instanceId || sendScriptCreatureStep is null || !context.canWrite() || actor.mirror.owner == context.nodeId)
            return false;
        if (step.conditionId)
        {
            auto player = scriptPlayer(source, target);
            if (!scriptConditionMet(map, step.conditionId, player))
                return false;
        }
        const message = ScriptCreatureStep(context.nextGameplaySequence(), actor.guid, source.guid, target.guid,
            map.id, step.id, step.fingerprint, context.fleet.transportNow(), cast(ubyte) type);
        sendScriptCreatureStep(actor.mirror.owner, message);
        return false;
    }

    /// A known static buddy's relay follows its spawn cell, even if the destination changes workers.
    private ulong forwardedRelayHome(Map map, const ref ScriptThing source)
    {
        import dmangos.world.core.grid : cellKeyAt;
        import dmangos.world.objects : counterOf, highGuidOf, HighGuid, isCreatureGuid;

        const counter = counterOf(source.guid);
        if (!isCreatureGuid(source.guid) || counter >= temporaryCounterStart || context.cluster.regionOwnerAround is null)
            return noCell;
        const spawn = context.creatureSpawnOf(counter);
        if (spawn is null || spawn.map != map.id || context.loans.creatureOnLoan(counter)
            || context.cluster.regionOwnerAround(map.id, Position(spawn.x, spawn.y, spawn.z), 0) != source.mirror.owner)
            return noCell;
        return cellKeyAt(spawn.x, spawn.y);
    }

    /// `SCRIPT_COMMAND_TERMINATE_SCRIPT`: stops when its buddy is not near (or, with the additional flag, when it is).
    private bool terminates(const ref DbScriptStep step, Map map, ScriptThing source, ScriptThing target, bool buddyFound)
    {
        if (!source.exists && !target.exists)
            return true;
        bool found = buddyFound;
        if (step.datalong)
        {
            auto searcher = source.exists ? source : target;
            if (!searcher.creatureOrGo && target.exists)
                searcher = target;
            found = false;
            const at = searcher.position;
            if (step.creatureBuddy)
            {
                foreach (creature; map.creaturesNear(at, step.datalong2))
                    if (creature.template_.entry == step.datalong && creature.alive && creature.guid != searcher.guid)
                        found = true;
                if (!found && !map.instanceId)
                {
                    import dmangos.world.objects.updatefields : OBJECT_FIELD_ENTRY, UNIT_FIELD_HEALTH;

                    foreach (mirror; map.creatureReplicasNear(at, step.datalong2))
                        if (mirror.guid != searcher.guid && mirror.fields[OBJECT_FIELD_ENTRY] == step.datalong
                            && mirror.fields[UNIT_FIELD_HEALTH])
                            found = true;
                }
            }
            else
                foreach (o; map.objectsNear(at, step.datalong2))
                    if (auto go = cast(GameObject) o)
                        if (go.spawn.entry == step.datalong)
                            found = true;
        }
        return (step.dataFlags & ScriptFlag.commandAdditional) ? found : !found;
    }

    /// The player among a step's source and target; null if neither.
    private auto scriptPlayer(ScriptThing source, ScriptThing target)
    {
        import dmangos.world.character : Character;

        foreach (o; [target, source])
            if (o.exists && !o.creatureOrGo)
                if (auto session = context.onlinePlayer(o.guid))
                    return session;
        return null;
    }

    private ulong[] stepObjects; // the guids the running step began with (`runScriptStep`)

    /**
     * The player a step began with that this node does not simulate (its guid 0 if none), and where its copy
     * here is, if one is (`mirror`). After a crash the player's region and the script's can go to two different
     * survivors: the script runs on here, its player there.
     */
    private ScriptThing remoteScriptPlayer(ScriptThing source, ScriptThing target)
    {
        import dmangos.world.objects : highGuidOf, HighGuid;

        foreach (guid; stepObjects)
        {
            if (!guid || highGuidOf(guid) != HighGuid.player || context.onlinePlayer(guid) !is null)
                continue;
            foreach (o; [target, source])
                if (o.guid == guid && o.mirror !is null)
                    return o;
            return ScriptThing(guid);
        }
        return ScriptThing.init;
    }

    /**
     * A quest-credit step whose player another node simulates: the credit goes to that node
     * (`ScriptQuestCredit`), after the step's claim when it has one.
     */
    private void creditRemoteScriptPlayer(Map map, ulong player, ScriptQuestCredit.Kind kind, uint id,
        ulong rewarder, OutdoorScriptStep* planned)
    {
        if (context.cluster.scriptQuestCreditElsewhere is null)
            return;
        const credit = ScriptQuestCredit(player, kind, id, rewarder, context.config.cluster.nodeId, context.nextGameplaySequence());
        if (planned !is null)
            planned.credits ~= credit;
        else if (!context.database.enqueueScriptQuestCredit(context.config.realmId, credit))
            return;
        // The owner's poll also finds the row if the player moves or either worker loses its link.
        const node = context.remoteKillRecipient(player, map).node;
        if (!node || node == context.config.cluster.nodeId)
            return;
        auto notifyOwner = () { context.cluster.scriptQuestCreditElsewhere(node, credit); };
        if (planned !is null)
            planned.afterCommit ~= notifyOwner;
        else
            notifyOwner();
    }

    /**
     * `SCRIPT_COMMAND_MOVE_DYNAMIC` (CMaNGOS-tbc's 37: the cores' rule): walks to the target, or to a random point
     * `datalong2` to `datalong` from it, at a random angle, or at `o` (from the target's facing with the additional
     * flag), as `scriptMoveTo` walks to a point.
     */
    private void scriptMoveDynamic(const ref DbScriptStep step, Map map, Creature creature, ScriptThing target)
    {
        import std.math : cos, PI, sin;
        import std.random : uniform;

        const at = target.position;
        DbScriptStep to = step;
        to.dataint[0] = 0;
        to.datalong = 0;
        to.datalong2 = 0;
        to.datalong3 = 0;
        to.dataFlags &= ~ScriptFlag.commandAdditional;
        to.o = 0;
        float x = at.x, y = at.y;
        if (step.datalong)
        {
            const most = cast(float) step.datalong, least = step.datalong2 < step.datalong ? step.datalong2 : 0f;
            const distance = least < most ? uniform(least, most, map.random) : most;
            float angle = step.o != 0 ? step.o : uniform(0f, 2 * PI, map.random);
            if (step.o != 0 && (step.dataFlags & ScriptFlag.commandAdditional))
                angle += at.orientation;
            x += distance * cos(angle);
            y += distance * sin(angle);
        }
        to.x = x;
        to.y = y;
        to.z = at.z;
        scriptMoveTo(to, map, creature, ScriptThing.init);
    }

    /**
     * `SCRIPT_COMMAND_MOVE_TO`: walks to the step's point (its relay script once there), or back to
     * its spawn point; turns where it stands when the point is none; with the additional flag, is
     * there at once.
     */
    private void scriptMoveTo(const ref DbScriptStep step, Map map, Creature creature, ScriptThing target)
    {
        import dmangos.vmap.math : Vector3;
        import dmangos.world.creatures.motion : launch, PointMovement, stopMoving;
        import dmangos.protocol.movement : monsterStop;
        import dmangos.world.objects.spline : MoveSpline;
        import dmangos.world.session.opcodes : Opcode;

        const here = creature.spline.finalized ? creature.position : creature.spline.position;
        Vector3 to = Vector3(step.x, step.y, step.z);
        float facing = step.o;
        if (step.dataint[0] == 1 || step.dataint[0] == 2)
        {
            const s = creature.spawn;
            to = Vector3(s.x, s.y, s.z);
            facing = s.orientation;
        }
        else if ((to.x == 0 && to.y == 0 && to.z == 0)
            || distanceSq(here, Position(to.x, to.y, to.z)) < 0.01f * 0.01f)
        {
            // Just turn round.
            if (creature.spline.finalized)
                launch(creature, map, [Vector3(here.x, here.y, here.z), Vector3(here.x, here.y, here.z)], Yes.walk, step.o);
            return;
        }
        if (step.dataFlags & ScriptFlag.commandAdditional)
        {
            // Teleported there, on the same map
            stopMoving(creature, map);
            creature.movement.position = Position(to.x, to.y, to.z, step.o != 0 ? step.o : here.orientation);
            map.objectRelocated(creature);
            map.sendToObservers(creature.guid, monsterStop(creature.guid, creature.position, creature.spline.id));
            return;
        }
        // Walking, unless told to run (`FORCED_MOVEMENT_RUN`, or a travel speed: a charge).
        const walk = step.datalong3 != 2 && step.datalong2 == 0;
        auto previous = creature.generator;
        if (auto point = cast(PointMovement) previous)
            previous = point.after;
        auto move = new PointMovement(to, facing == 0 ? float.nan : facing, walk, previous);
        move.relay = step.datalong;
        move.relayTarget = target.guid;
        creature.generator = move;
        move.initialize(creature, map);
        map.wake(creature.guid);
    }

    package(dmangos.world) long[GameObjectOnMap] scriptedGameObjects; // spawned by a script: when it goes (Unix time)

    package(dmangos.world) void saveDungeonObjectDeadlines(uint mapId, ref ByteWriter w, uint onlyInstance = 0)
    {
        const countAt = w.length;
        w.put(0u);
        uint count;
        foreach (key, deadline; scriptedGameObjects)
            if (key.map.id == mapId && key.map.instanceId && (!onlyInstance || key.map.instanceId == onlyInstance)
                && context.dungeons.instanceMap(key.map.instanceId) is key.map)
            {
                ++count;
                w.put(key.map.instanceId);
                w.put(key.guid);
                w.put(deadline);
            }
        w.patch(countAt, count);
    }

    package(dmangos.world) void restoreDungeonObjectDeadlines(uint mapId, ref ByteReader r)
    {
        const now = context.unixTime;
        foreach (_; 0 .. r.read!uint)
        {
            const instance = r.read!uint;
            const guid = r.read!ulong;
            const deadline = r.read!long;
            auto copy = context.dungeons.instanceMap(instance);
            if (copy is null || copy.id != mapId || cast(GameObject) copy.findObject(guid) is null)
                continue;
            if (deadline <= now)
                copy.removeObject(guid);
            else
                scriptedGameObjects[GameObjectOnMap(copy, guid)] = deadline;
        }
    }

    /**
     * `SCRIPT_COMMAND_RESPAWN_GAMEOBJECT`: the game object of spawn `spawnGuid` (or `go`) put in
     * the world if it is not; one not spawned by default goes again after `despawnSeconds`.
     */
    package(dmangos.world) void scriptSpawnGameObject(Map map, uint spawnGuid, GameObject go, uint despawnSeconds)
    {
        import dmangos.world.objects.gameobject : GameObjectType;
        import dmangos.world.objects : makeGuid, HighGuid;

        if (go !is null)
            return; // already in the world
        if (spawnGuid == 0)
            return;
        if (context.gameObjectSpawnIndex is null)
            foreach (i, ref spawn; context.worldData.gameObjectSpawns)
                context.gameObjectSpawnIndex[spawn.guid] = i;
        const index = spawnGuid in context.gameObjectSpawnIndex;
        if (index is null)
            return;
        const spawn = &context.worldData.gameObjectSpawns[*index];
        if (spawn.map != map.id || map.findObject(makeGuid(HighGuid.gameObject, spawn.entry, spawn.guid)) !is null)
            return;
        const template_ = spawn.entry in context.worldData.gameObjectTemplates;
        if (template_ is null || template_.type == GameObjectType.door || template_.type == GameObjectType.fishingNode)
            return;
        if (template_.type == GameObjectType.chest)
            if (const state = map.instanceId in context.dungeons.instances)
                if (spawn.guid in state.usedUp || spawn.guid in state.chests)
                    return;
        auto made = context.objectFactory.make(*spawn);
        made.instanceId = map.instanceId;
        // A static spawn just comes back; one that is not there by default goes again after a while.
        if (spawn.respawnSeconds < 0)
        {
            const deadline = context.unixTime + despawnSeconds;
            scriptedGameObjects[GameObjectOnMap(map, made.guid)] = deadline;
            context.objectRespawns.rememberUnopenedReward(made, deadline);
        }
        if (!map.instanceId && context.objectRespawns.gameObjectRespawnAt.remove(spawn.guid))
            context.database.saveGameObjectRespawn(spawn.guid, 0);
        map.addObject(made);
        // The dungeon's script hears of it as of any object of the copy (a ritual's bell, a trap).
        if (map.instanceId)
            if (auto script = map.instanceId in context.instanceScripts)
            {
                import dmangos.scripting.api : EntityRef, ObjectLoaded;

                script.raise(ObjectLoaded(EntityRef(made.guid)));
            }
    }

    private ulong scriptGameObjectGuid(uint spawnGuid, uint mapId)
    {
        import dmangos.world.objects : makeGuid, HighGuid;

        context.indexSpawns();
        if (const index = spawnGuid in context.gameObjectSpawnIndex)
        {
            const spawn = &context.worldData.gameObjectSpawns[*index];
            if (spawn.map == mapId)
                return makeGuid(HighGuid.gameObject, spawn.entry, spawn.guid);
        }
        return 0;
    }

    private void scriptOpenable(Map map, ulong guid, uint delay, bool open, OutdoorScriptStep* planned)
    {
        import dmangos.serialization : serialize;
        import dmangos.world.objects.gameobject : GameObjectType;
        import dmangos.world.core.grid : cellKeyAt;
        import dmangos.world.instances.scripthost : toHex;
        import dmangos.world.objects : counterOf;
        import std.algorithm.comparison : among, max;

        const action = open ? ScriptGameObject.Action.open : ScriptGameObject.Action.close;
        const counter = counterOf(guid);
        if (context.config.cluster.enabled && !map.instanceId && context.cluster.sharesCells && context.canWrite() && guid
            && scriptGameObjectGuid(counter, map.id) == guid)
        {
            const spawn = &context.worldData.gameObjectSpawns[context.gameObjectSpawnIndex[counter]];
            if (const proto = spawn.entry in context.worldData.gameObjectTemplates)
                if (proto.type.among(GameObjectType.door, GameObjectType.button))
                {
                    ByteWriter bytes;
                    serialize(bytes, OutdoorOpenableAction(guid, max(delay, 15u), open));
                    auto request = OutdoorSummonRequest(map: map.id, home: cellKeyAt(spawn.x, spawn.y),
                        state: toHex(bytes.data), kind: OutdoorSummonKind.openable);
                    if (planned !is null)
                        planned.forwards ~= request;
                    else
                        enqueueOutdoorPlacement(request, spawn.entry);
                    return;
                }
        }
        if (planned is null)
            scriptGameObjectAction(map, guid, delay, action);
        else
            planned.afterCommit ~= () => scriptGameObjectAction(map, guid, delay, action);
    }

    private void scriptObjectPlacement(Map map, ulong guid, uint delay, ScriptGameObject.Action action,
        OutdoorScriptStep* planned)
    {
        import dmangos.serialization : serialize;
        import dmangos.world.core.grid : cellKeyAt;
        import dmangos.world.instances.scripthost : toHex;
        import dmangos.world.objects : counterOf;

        const counter = counterOf(guid);
        const respawn = action == ScriptGameObject.Action.respawn;
        if (context.config.cluster.enabled && !map.instanceId && context.cluster.sharesCells && context.canWrite() && guid && (delay > 0) == respawn
            && scriptGameObjectGuid(counter, map.id) == guid)
        {
            const spawn = &context.worldData.gameObjectSpawns[context.gameObjectSpawnIndex[counter]];
            if (const proto = spawn.entry in context.worldData.gameObjectTemplates)
            {
                const staticDespawn = !respawn && context.recovery.durableStaticDespawn(*spawn, *proto);
                if (staticDespawn || context.recovery.durableScriptedSpawn(*spawn, *proto))
                {
                    ByteWriter bytes;
                    serialize(bytes, OutdoorScriptedObject(guid, delay));
                    auto request = OutdoorSummonRequest(map: map.id, home: cellKeyAt(spawn.x, spawn.y),
                        state: toHex(bytes.data), kind: respawn ? OutdoorSummonKind.scriptedObject
                            : staticDespawn ? OutdoorSummonKind.staticDespawn : OutdoorSummonKind.scriptedDespawn);
                    if (planned !is null)
                        planned.forwards ~= request;
                    else
                        enqueueOutdoorPlacement(request, spawn.entry);
                    return;
                }
            }
        }
        if (planned is null)
            scriptGameObjectAction(map, guid, delay, action);
        else
            planned.afterCommit ~= () => scriptGameObjectAction(map, guid, delay, action);
    }

    private void scriptGameObjectAction(Map map, ulong guid, uint delay, ScriptGameObject.Action action,
        ushort from = 0, bool forwarded = false)
    {
        import dmangos.world.objects : counterOf, highGuidOf, HighGuid;
        import dmangos.world.cluster.replication : Replica;

        if (highGuidOf(guid) != HighGuid.gameObject || !context.canWrite())
            return;
        const spawnGuid = counterOf(guid);
        auto go = map.gameObjectAt(guid);
        if (!map.instanceId && context.cluster.regionOwnerAround !is null)
        {
            ushort owner;
            if (scriptGameObjectGuid(spawnGuid, map.id) == guid)
            {
                const spawn = &context.worldData.gameObjectSpawns[context.gameObjectSpawnIndex[spawnGuid]];
                owner = context.cluster.regionOwnerAround(map.id, Position(spawn.x, spawn.y, spawn.z), 0);
            }
            else if (go !is null)
                owner = context.cluster.regionOwnerAround(map.id, go.position, 0);
            else if (auto copy = cast(Replica) map.findObject(guid))
                owner = copy.owner;
            if (owner != context.nodeId)
            {
                if (owner && owner != from && !forwarded && sendScriptGameObject !is null)
                {
                    const command = ScriptGameObject(context.nextGameplaySequence(), guid, map.id, delay, action, from != 0);
                    sendScriptGameObject(owner, command);
                }
                return;
            }
        }
        final switch (action)
        {
        case ScriptGameObject.Action.respawn:
            scriptSpawnGameObject(map, spawnGuid, go, delay);
            break;
        case ScriptGameObject.Action.despawn:
            if (go !is null)
            {
                go.forceDespawn(map, delay);
                if (delay)
                    map.wake(guid);
            }
            break;
        case ScriptGameObject.Action.open, ScriptGameObject.Action.close:
            import dmangos.world.objects.gameobject : GameObjectType;

            if (go !is null && (go.type == GameObjectType.door || go.type == GameObjectType.button))
            {
                const reset = delay < 15 ? 15 : delay;
                go.useOpenable(map, action == ScriptGameObject.Action.open, reset * 1000);
                map.wake(guid);
            }
            break;
        case ScriptGameObject.Action.summon:
            break; // handled by placeWildGameObject
        }
    }

    /// A spell's destination may be on a different worker even when its caster is simulated here.
    void placeWildGameObject(Map map, uint entry, Position at, uint duration, ushort from = 0,
        bool forwarded = false)
    {
        const proto = entry in context.worldData.gameObjectTemplates;
        if (proto is null || !context.canWrite()
            || !context.clientData.isValidMapCoord(map.id, at.x, at.y, at.z, at.orientation))
            return;
        if (usesOutdoorObjectQueue(map, entry, duration))
        {
            queueOutdoorObject(map, entry, at, duration);
            return;
        }
        if (!map.instanceId && context.cluster.regionOwnerAround !is null)
        {
            const owner = context.cluster.regionOwnerAround(map.id, at, 0);
            if (owner != context.nodeId)
            {
                if (owner && owner != from && !forwarded && sendScriptGameObject !is null)
                {
                    const command = ScriptGameObject(context.nextGameplaySequence(), 0, map.id, duration,
                        ScriptGameObject.Action.summon, from != 0, entry, at.x, at.y, at.z, at.orientation);
                    sendScriptGameObject(owner, command);
                }
                return;
            }
        }
        if (auto object = context.summonWildGameObject(map, entry, at, duration))
            context.recovery.checkpointOutdoorScriptObject(map, object, immediate: true);
    }

    bool usesOutdoorObjectQueue(Map map, uint entry, uint duration)
    {
        const proto = entry in context.worldData.gameObjectTemplates;
        return duration && context.cluster.sharesCells && proto !is null && context.recovery.durableOutdoorObject(map, proto.type);
    }

    bool queueOutdoorObject(Map map, uint entry, Position at, uint duration)
    {
        import dmangos.serialization : serialize;
        import dmangos.world.core.grid : cellKeyAt;
        import dmangos.world.instances.scripthost : toHex;

        if (!context.canWrite() || !context.clientData.isValidMapCoord(map.id, at.x, at.y, at.z, at.orientation))
            return false;
        ByteWriter state;
        serialize(state, OutdoorObjectPayload(entry, context.unixTime + duration, at));
        auto request = OutdoorSummonRequest(map: map.id,
            home: cellKeyAt(at.x, at.y), state: toHex(state.data), kind: OutdoorSummonKind.gameObject);
        return enqueueOutdoorPlacement(request, entry);
    }

    private bool enqueueOutdoorPlacement(ref OutdoorSummonRequest request, uint entry)
    {
        import dmangos.log : warning;
        import dmangos.mysql : DatabaseException;

        request.origin = context.nodeId;
        request.sequence = context.nextGameplaySequence();
        bool stored;
        try
        {
            stored = context.database.enqueueOutdoorSummon(context.config.realmId, request);
            if (stored && context.canWrite() && context.cluster.ownsCell(request.map, request.home))
                deliverOutdoorSummon(request);
        }
        catch (DatabaseException error)
            warning!"map %s: could not save outdoor object work for %s: %s"(request.map, entry, error.msg);
        return stored;
    }

    private void placeScriptCreature(Map map, const ref DbScriptStep step, Position at, ulong source, ulong target,
        DbScriptType type, ushort from = 0, bool forwarded = false, OutdoorScriptStep* planned = null)
    {
        import dmangos.serialization : serialize;
        import dmangos.world.core.grid : cellKeyAt;
        import dmangos.world.instances.scripthost : toHex;

        if (!context.canWrite() || step.datalong !in context.worldData.creatureTemplates
            || !context.clientData.isValidMapCoord(map.id, at.x, at.y, at.z, at.orientation))
            return;
        const relay = step.dataint[3] > 0 ? context.worldData.dbScripts.summonRelays.get(cast(uint) step.dataint[3], 0) : 0;
        const payload = ScriptSummonPayload(step.datalong, step.datalong2, relay, at, source, target);
        if (!map.instanceId && context.cluster.regionOwnerAround !is null)
        {
            const owner = context.cluster.regionOwnerAround(map.id, at, 0);
            if (owner != context.nodeId)
            {
                if (planned !is null)
                {
                    ByteWriter state;
                    serialize(state, payload);
                    planned.forwards ~= OutdoorSummonRequest(map: map.id, home: cellKeyAt(at.x, at.y),
                        state: toHex(state.data));
                }
                else if (owner && owner != from && !forwarded && sendScriptCreatureStep !is null)
                {
                    const message = ScriptCreatureStep(context.nextGameplaySequence(), source, source, target, map.id, step.id,
                        step.fingerprint, context.fleet.transportNow(), cast(ubyte) type, from != 0, at.x, at.y, at.z, at.orientation);
                    sendScriptCreatureStep(owner, message);
                }
                return;
            }
        }
        auto spawn = prepareScriptCreature(map, payload);
        if (spawn.creature is null)
            return;
        if (planned is null)
            publishScriptCreature(map, spawn);
        else
            stageScriptCreature(map, spawn, *planned);
    }

    private ScriptCreatureSpawn prepareScriptCreature(Map map, const ref ScriptSummonPayload payload)
    {
        import dmangos.world.creatures.creature : TempSpawnType;

        const lifetime = payload.duration ? TempSpawnType.timedOutOfCombatOrDead : TempSpawnType.dead;
        auto creature = context.summons.prepareCreatureSummon(map, payload.entry, payload.at, lifetime, payload.duration,
            payload.source);
        return ScriptCreatureSpawn(creature, payload.relay, payload.target);
    }

    private void stageScriptCreature(Map map, ScriptCreatureSpawn spawn, ref OutdoorScriptStep planned)
    {
        scope (failure) spawn.creature.ai.releaseBehaviour();
        spawn.checkpoint = context.recovery.outdoorCreatureCheckpoint(spawn.creature);
        if (spawn.checkpoint.actor && spawn.relay)
            if (auto steps = context.worldData.dbScripts.steps(DbScriptType.relay, spawn.relay))
            {
                auto run = new ScriptRun(DbScriptType.relay, spawn.relay, map.id, 0, spawn.creature.guid, spawn.target, steps);
                run.home = spawn.checkpoint.home;
                run.anchor = spawn.creature.guid;
                trackOutdoorScript(run, force: true);
                run.outdoorSaved = true;
                spawn.relayRun = run;
                planned.relayCheckpoints ~= outdoorScriptState(run, map);
            }
        planned.summons ~= spawn;
    }

    private void publishScriptCreature(Map map, ScriptCreatureSpawn summon)
    {
        if (summon.checkpoint.actor)
            context.recovery.outdoorQuestActors[summon.creature.guid] = summon.checkpoint;
        context.summons.publishCreatureSummon(map, summon.creature);
        if (!summon.checkpoint.actor)
            context.recovery.checkpointOutdoorCreature(summon.creature, immediate: true);
        if (summon.relayRun !is null)
            scriptRuns ~= summon.relayRun;
        else if (summon.relay)
            startScript(DbScriptType.relay, summon.relay, map, summon.creature.guid, summon.target);
    }

    /// The game objects a script spawned whose time is up, gone again.
    package(dmangos.world) void scriptedGameObjectsDue()
    {
        const now = context.unixTime;
        GameObjectOnMap[] due;
        foreach (key, at; scriptedGameObjects)
            if (at <= now)
                due ~= key;
        foreach (key; due)
        {
            scriptedGameObjects.remove(key);
            if (key.map.findObject(key.guid) !is null)
                key.map.removeObject(key.guid);
        }
    }

    private bool scriptConditionMet(Map map, uint id, Character player)
    {
        return player is null ? context.mapConditionMet(map, id) : player.npcs.conditionMet(id);
    }

    /// Carries out a step's command; true if the script should stop.
    private bool executeScriptCommand(DbScriptType type, const ref DbScriptStep step, Map map, ScriptThing source,
        ScriptThing target, bool conditionChecked = false, OutdoorScriptStep* planned = null)
    {
        auto player = scriptPlayer(source, target);
        if (!conditionChecked && step.conditionId && !scriptConditionMet(map, step.conditionId, player))
            return false;
        auto creature = source.creature;
        auto call = ScriptCall(type, &step, map, source, target, player, creature, planned);
        switch (step.command)
        {
        case ScriptCommand.talk:
            talkCommand(call);
            break;
        case ScriptCommand.emote:
            emoteCommand(call);
            break;
        case ScriptCommand.flagSet, ScriptCommand.flagRemove:
            flagSetCommand(call);
            break;
        case ScriptCommand.questExplored:
            questExploredCommand(call);
            break;
        case ScriptCommand.killCredit:
            killCreditCommand(call);
            break;
        case ScriptCommand.respawnGameObject:
            scriptObjectPlacement(map, step.datalong ? scriptGameObjectGuid(step.datalong, map.id) : source.guid,
                step.datalong2, ScriptGameObject.Action.respawn, planned);
            break;
        case ScriptCommand.despawnGameObject:
            scriptObjectPlacement(map, target.guid, step.datalong, ScriptGameObject.Action.despawn, planned);
            break;
        case ScriptCommand.tempSpawnCreature:
        {
            auto at = Position(step.x, step.y, step.z, step.o);
            if (source.exists && context.summons.resolveCreatureSummonPosition(map, source.guid, at))
                placeScriptCreature(map, step, at, source.guid, target.guid, type, 0, forwarded: false, planned);
            break;
        }
        case ScriptCommand.openDoor, ScriptCommand.closeDoor:
            openDoorCommand(call);
            break;
        case ScriptCommand.removeAura:
            if (creature !is null && creature.ai !is null)
                creature.ai.scriptRemoveAura(creature.guid, step.datalong);
            else if (auto session = cast(typeof(player)) context.onlinePlayer(source.guid))
                session.auraRemovedBy(step.datalong);
            break;
        case ScriptCommand.castSpell:
            castSpellCommand(call);
            break;
        case ScriptCommand.despawnSelf:
            despawnSelfCommand(call);
            break;
        case ScriptCommand.setFaction:
            setFactionCommand(call);
            break;
        case ScriptCommand.morphToEntryOrModel, ScriptCommand.mountToEntryOrModel:
            morphToEntryOrModelCommand(call);
            break;
        case ScriptCommand.moveTo:
            if (creature !is null)
                scriptMoveTo(step, map, creature, target);
            break;
        case ScriptCommand.movement, ScriptCommand.moveDynamic:
            movementCommand(call);
            break;
        case ScriptCommand.pauseWaypoints:
            import dmangos.world.creatures.motion : WaypointMovement;

            if (creature !is null)
                if (auto path = cast(WaypointMovement) creature.generator)
                {
                    path.paused = step.datalong != 0;
                    map.wake(creature.guid);
                }
            break;
        case ScriptCommand.setEventPhase, ScriptCommand.incrementEventPhase:
            if (creature !is null && creature.ai !is null)
                creature.ai.changeEventPhase(cast(int) step.datalong, step.command == ScriptCommand.incrementEventPhase);
            break;
        case ScriptCommand.sendAiEvent:
            sendAiEventCommand(call);
            break;
        case ScriptCommand.standState:
            if (creature !is null && creature.ai !is null)
                creature.ai.scriptStandState(step.datalong);
            break;
        case ScriptCommand.modifyNpcFlags:
            modifyNpcFlagsCommand(call);
            break;
        case ScriptCommand.setFacing:
            setFacingCommand(call);
            break;
        case ScriptCommand.setWorldState:
            setWorldStateCommand(call);
            break;
        case ScriptCommand.startRelayScript:
            startRelayScriptCommand(call);
            break;
        case ScriptCommand.setRun, ScriptCommand.attackStart, ScriptCommand.playSound, ScriptCommand.setActiveObject:
            unitCommand(call);
            break;
        case ScriptCommand.terminateCondition:
            return terminatesOnCondition(call);
        case ScriptCommand.fieldSet, ScriptCommand.setEquipmentSlots, ScriptCommand.modifyUnitFlags,
            ScriptCommand.setSheathe, ScriptCommand.setHover, ScriptCommand.setGossipMenu, ScriptCommand.updateTemplate:
            creatureLookCommand(call);
            break;
        case ScriptCommand.teleportTo, ScriptCommand.createItem, ScriptCommand.sendTaxiPath, ScriptCommand.sendMail,
            ScriptCommand.stopExperience:
            playerCommand(call);
            break;
        case ScriptCommand.goLockState, ScriptCommand.respawn, ScriptCommand.interruptSpell, ScriptCommand.activateObject,
            ScriptCommand.resetGameObject:
            stateCommand(call);
            break;
        default:
            trace!"database script %s: command %s not handled"(step.id, step.command);
            break;
        }
        return false;
    }

    /**
     * What a step's command runs with (`executeScriptCommand`). Each command's function takes it by value: what
     * a staged step does after the commit (`planned.afterCommit`) keeps its own copy.
     */
    private static struct ScriptCall
    {
        import dmangos.world.character : Character;

        DbScriptType type;
        const(DbScriptStep)* step; /// only while the command runs
        Map map;
        ScriptThing source;
        ScriptThing target;
        Character player; /// the player it began with, if one
        Creature creature; /// the source, if a creature
        OutdoorScriptStep* planned; /// a step outdoors on a node in a cluster: what it does, staged
    }

    /// `executeScriptCommand`'s `talk`.
    private void talkCommand(ScriptCall call)
    {
        with (call)
        {
            auto speaker = creature is null || creature.ai is null ? context.onlinePlayer(source.guid) : null;
            if (speaker is null && (creature is null || creature.ai is null))
                return;
            int text = step.dataint[0];
            const group = step.datalong ? context.worldData.eventAi.textGroups.get(step.datalong, null) : null;
            if (step.datalong && group.length == 0)
                return;
            if (group.length)
                text = group[uniform(0, group.length)];
            else if (step.dataint[1]) // one of its filled lines at random
            {
                size_t filled = 2;
                for (; filled < 4 && step.dataint[filled]; ++filled) {}
                text = step.dataint[uniform(0, filled)];
            }
            if (text > 0 && speaker !is null) // a player's (its script reversed: Call the Headless Horseman's rhyme)
                speaker.scriptHooks.sayAsPlayer(text, target.guid);
            else if (text > 0)
                creature.ai.scriptText(text, target.guid);
        }
    }

    /// `executeScriptCommand`'s `emote`.
    private void emoteCommand(ScriptCall call)
    {
        with (call)
        {
            if (creature is null || creature.ai is null)
                return; // a player's emote: not yet
            uint[] emotes = [step.datalong];
            foreach (e; step.dataint)
            {
                if (!e)
                    break;
                emotes ~= cast(uint) e;
            }
            creature.ai.scriptEmote(emotes[uniform(0, emotes.length)]);
            return;
        }
    }

    /// `executeScriptCommand`'s `setRun`, `attackStart` and `playSound` (CMaNGOS's `SCRIPT_COMMAND_*` 25, 26, 16).
    private void unitCommand(ScriptCall call)
    {
        with (call)
            switch (step.command)
            {
            case ScriptCommand.setRun:
                if (creature !is null && creature.ai !is null)
                    creature.ai.scriptWalk(step.datalong ? 1 : 0);
                return;
            case ScriptCommand.setActiveObject: // (a game object's: not yet)
                if (creature !is null)
                    creature.keepSpawnLoaded = step.datalong != 0;
                return;
            case ScriptCommand.attackStart:
                if (creature !is null && creature.ai !is null && target.exists && target.guid != creature.guid)
                    creature.ai.scriptAttack(target.guid);
                return;
            default: // playSound: to the player alone, or to all near the source
            {
                enum uint toTargetPlayer = 1;
                enum float hearing = 100;
                const sound = imported!"dmangos.protocol.worldstate".playSound(step.datalong);
                if (step.datalong2 & toTargetPlayer)
                {
                    if (player !is null)
                        afterCommitOrNow(planned, () => player.deliver(sound));
                }
                else if (source.exists)
                {
                    const at = source.position;
                    afterCommitOrNow(planned, () => map.sendInRange(at, hearing, sound));
                }
                return;
            }
            }
    }

    /// `executeScriptCommand`'s `teleportTo`, `createItem` and `sendTaxiPath`, the player's (source's or target's):
    /// carried out once the step is committed (CMaNGOS's `SCRIPT_COMMAND_*` 6, 17, 30).
    private void playerCommand(ScriptCall call)
    {
        import dmangos.world.objects.movement : Position;

        auto who = call.player;
        if (who is null || who.state is null)
            return;
        const step = *call.step;
        switch (step.command)
        {
        case ScriptCommand.teleportTo:
            afterCommitOrNow(call.planned, () {
                who.travel.teleportTo(step.datalong2, Position(step.x, step.y, step.z, step.o));
            });
            return;
        case ScriptCommand.sendMail: // (`dataint[0]`'s delay: at once)
        {
            const sender = step.datalong2 ? step.datalong2
                : call.source.creature !is null ? call.source.creature.template_.entry : 0;
            const receiver = who.state.lowGuid;
            if (step.datalong)
                afterCommitOrNow(call.planned, () { context.templateLetter(step.datalong, sender, receiver, step.datalong3); });
            return;
        }
        case ScriptCommand.createItem:
            if (step.datalong)
                afterCommitOrNow(call.planned, () {
                    who.gmActions.giveItem(step.datalong, step.datalong2 ? step.datalong2 : 1, Yes.received);
                });
            return;
        case ScriptCommand.stopExperience:
            import dmangos.world.character.player : PlayerFlags;

            afterCommitOrNow(call.planned, () {
                who.state.setFlag(PlayerFlags.noExperience, step.datalong != 0);
            });
            return;
        default: // sendTaxiPath
            if (step.datalong)
                afterCommitOrNow(call.planned, () { who.taxi.flyTaxiPath(step.datalong); });
            return;
        }
    }

    /// `executeScriptCommand`'s `fieldSet`, `setEquipmentSlots`, `modifyUnitFlags` and `setSheathe`, the source
    /// creature's (CMaNGOS's `SCRIPT_COMMAND_*` 2, 42, 48, 54).
    private void creatureLookCommand(ScriptCall call)
    {
        import dmangos.world.creatures.creature : virtualItemOf;
        import dmangos.world.objects.updatefields;

        auto creature = call.creature;
        if (creature is null || creature.ai is null)
            return;
        const step = call.step;
        switch (step.command)
        {
        case ScriptCommand.fieldSet:
            if (step.datalong <= 3 || step.datalong >= UNIT_END)
                return;
            creature.values.setSlot(step.datalong, step.datalong2);
            break;
        case ScriptCommand.setEquipmentSlots:
            if (step.datalong)
                foreach (slot; 0 .. 3)
                    creature.setVirtualItem(slot, creature.templateEquipment[slot]);
            foreach (slot; 0 .. 3)
                if (step.dataint[slot] >= 0)
                    creature.setVirtualItem(slot, virtualItemOf(cast(uint) step.dataint[slot], context.worldData.items, context.clientData));
            break;
        case ScriptCommand.modifyUnitFlags:
        {
            enum uint remove = 0, add = 1;
            const set = step.datalong2 == add ? true : step.datalong2 == remove ? false
                : (creature.values.unitFlags & step.datalong) != step.datalong;
            creature.ai.scriptUnitFlags(creature.guid, step.datalong, set);
            return;
        }
        case ScriptCommand.setGossipMenu:
            creature.scriptGossipMenu = step.datalong;
            return;
        case ScriptCommand.updateTemplate: // (`datalong2`'s team picks a faction where a template has two: ours one)
            creature.ai.scriptUpdateTemplate(step.datalong);
            return;
        case ScriptCommand.setHover: // (as its spawn's hover flag; the flying animation's byte flag is not set)
            creature.spawnHover = step.datalong != 0;
            creature.refreshAuraMovement(call.map);
            return;
        default: // setSheathe
            creature.ai.scriptSheath(step.datalong);
            return;
        }
        call.map.flushCreature(creature);
    }

    /// `executeScriptCommand`'s `terminateCondition`: whether the script stops (its quest failed for the player; not
    /// yet for its group).
    private bool terminatesOnCondition(ScriptCall call)
    {
        const met = scriptConditionMet(call.map, call.step.datalong, call.player);
        if ((call.step.dataFlags & ScriptFlag.commandAdditional) ? met : !met)
            return false;
        if (call.step.datalong2 && call.player !is null)
            call.player.questFailedBy(call.step.datalong2);
        return true;
    }

    /// `what`, now, or once a staged step is committed.
    private static void afterCommitOrNow(OutdoorScriptStep* planned, void delegate() what)
    {
        if (planned !is null)
            planned.afterCommit ~= what;
        else
            what();
    }

    /// `executeScriptCommand`'s `flagSet` and `flagRemove`.
    private void flagSetCommand(ScriptCall call)
    {
        import dmangos.world.objects.updatefields;

        with (call)
        {
            if (creature is null || step.datalong <= 3 || step.datalong >= UNIT_END)
                return;
            const now = creature.values[step.datalong];
            creature.values.setSlot(step.datalong, step.command == ScriptCommand.flagSet ? now | step.datalong2
                : now & ~step.datalong2);
            map.flushCreature(creature);
            return;
        }
    }

    /// `executeScriptCommand`'s `questExplored`.
    private void questExploredCommand(ScriptCall call)
    {
        with (call)
        {
            const place = source.creatureOrGo ? source : (target.creatureOrGo ? target : ScriptThing.init);
            if (step.datalong2 && !place.exists)
                return;
            if (player is null)
            {
                // Another node may simulate the player: from its copy here, the distance can be checked.
                const elsewhere = remoteScriptPlayer(source, target);
                if (!elsewhere.guid || (step.datalong2 && elsewhere.mirror is null))
                    return;
                bool far = place.creature !is null && !place.creature.alive;
                if (!far && step.datalong2)
                    far = distanceSq(place.position, elsewhere.position) > float(step.datalong2) ^^ 2;
                creditRemoteScriptPlayer(map, elsewhere.guid,
                    far ? ScriptQuestCredit.Kind.failed : ScriptQuestCredit.Kind.explored, step.datalong, 0, planned);
                return;
            }
            bool fail = place.creature !is null && !place.creature.alive;
            if (!fail && step.datalong2)
                fail = distanceSq(place.position, player.state.position) > float(step.datalong2) ^^ 2;
            alias Kind = ScriptQuestEffect.Kind;
            auto effect = ScriptQuestEffect(player, fail ? Kind.failed : Kind.explored, step.datalong);
            if (planned !is null)
                planned.add(effect);
            else
                effect.apply();
            return;
        }
    }

    /// `executeScriptCommand`'s `killCredit`.
    private void killCreditCommand(ScriptCall call)
    {
        with (call)
        {
            auto rewarder = source.creature !is null ? source.creature : target.creature;
            const entry = step.datalong ? step.datalong : (rewarder !is null ? rewarder.template_.entry : 0);
            if (entry == 0)
                return;
            if (player is null)
            {
                const elsewhere = remoteScriptPlayer(source, target);
                if (elsewhere.guid)
                    creditRemoteScriptPlayer(map, elsewhere.guid, ScriptQuestCredit.Kind.kill, entry,
                        rewarder !is null ? rewarder.guid : 0, planned);
                return;
            }
            auto effect = ScriptQuestEffect(player, ScriptQuestEffect.Kind.kill, entry, rewarder !is null ? rewarder.guid : 0);
            if (planned !is null)
                planned.add(effect);
            else
                effect.apply();
            return;
        }
    }

    /// `executeScriptCommand`'s `openDoor` and `closeDoor`.
    private void openDoorCommand(ScriptCall call)
    {
        with (call)
        {
            import dmangos.world.objects : highGuidOf, HighGuid;

            const guid = step.datalong ? scriptGameObjectGuid(step.datalong, map.id)
                : highGuidOf(source.guid) == HighGuid.gameObject ? source.guid : target.guid;
            scriptOpenable(map, guid, step.datalong2, step.command == ScriptCommand.openDoor, planned);
            return;
        }
    }

    /**
     * `executeScriptCommand`'s `activateObject`, `resetGameObject`, `goLockState` (`GAMEOBJECT_FLAGS` 0x2 locked, 0x10 not interactable), `respawn` (as a
     * pack's dead member comes back: `respawnLinked`) and `interruptSpell` (the command list: CMaNGOS-tbc
     * doc/script_commands.txt, whose database this is).
     */
    private void stateCommand(ScriptCall call)
    {
        with (call)
        {
            import dmangos.world.objects.updatefields : GAMEOBJECT_FLAGS;

            enum uint goFlagLocked = 0x2, goFlagNoInteract = 0x10;
            switch (step.command)
            {
            case ScriptCommand.activateObject:
            {
                import dmangos.world.objects.gameobject : GameObjectType;

                auto go = target.go !is null ? target.go : source.go;
                if (go is null)
                    return;
                if (step.dataFlags & ScriptFlag.commandAdditional)
                    return map.sendToObservers(go.guid,
                        imported!"dmangos.protocol.gameobject".gameObjectAnimation(go.guid, step.datalong));
                if (go.type == GameObjectType.door || go.type == GameObjectType.button)
                    return scriptOpenable(map, go.guid, 0, open: true, planned);
                if (go.type == GameObjectType.trap)
                    return map.triggerTimedTrap(go);
                trace!"database script %s: activating game object type %s not handled"(step.id, go.type);
                return;
            }
            case ScriptCommand.resetGameObject:
            {
                import dmangos.world.objects.gameobject : GameObjectType;

                auto go = target.go !is null ? target.go : source.go;
                if (go !is null && (go.type == GameObjectType.door || go.type == GameObjectType.button))
                    scriptOpenable(map, go.guid, 0, go.type == GameObjectType.door && go.template_.door.startOpen,
                        planned);
                return;
            }
            case ScriptCommand.goLockState:
            {
                auto go = source.go !is null ? source.go : target.go;
                if (go is null)
                    return;
                uint flags = go.values.get!GAMEOBJECT_FLAGS;
                if (step.datalong & 0x1)
                    flags |= goFlagLocked;
                else if (step.datalong & 0x2)
                    flags &= ~goFlagLocked;
                if (step.datalong & 0x4)
                    flags |= goFlagNoInteract;
                else if (step.datalong & 0x8)
                    flags &= ~goFlagNoInteract;
                go.values.set!GAMEOBJECT_FLAGS(flags);
                map.flushGameObject(go);
                return;
            }
            case ScriptCommand.respawn:
                import dmangos.world.creatures.creature : TempSpawnType;

                if (creature is null || creature.alive || creature.summon.type != TempSpawnType.none
                        || creature.petOwner)
                    return;
                if (creature.instanceId)
                    return context.respawnInCopy(map, &creature.spawn, creature);
                if (map.findObject(creature.guid) is creature)
                    map.corpseExpired(creature);
                context.respawnSpawnNow(creature.spawn.guid);
                return;
            default: // interruptSpell
                if (creature !is null && creature.ai !is null)
                    creature.ai.interruptCast();
                return;
            }
        }
    }

    /// `executeScriptCommand`'s `castSpell`.
    private void castSpellCommand(ScriptCall call)
    {
        with (call)
        {
            uint spell = step.datalong;
            size_t filled;
            while (filled < 4 && step.dataint[filled])
                ++filled;
            if (filled)
                if (const pick = uniform(0, filled + 1))
                    spell = step.dataint[pick - 1];
            const at = (step.dataFlags & ScriptFlag.commandAdditional) || !target.exists ? source : target;
            if (creature !is null && creature.ai !is null)
                creature.ai.scriptCast(spell, at.guid, 2 /* triggered */);
            else if (source.go !is null && target.exists)
            {
                // A game object casts through its target, at itself.
                if (auto session = cast(typeof(player)) context.onlinePlayer(target.guid))
                    session.spells.castTriggeredAt(spell, target.guid);
            }
            else if (auto session = cast(typeof(player)) context.onlinePlayer(source.guid))
                session.spells.castTriggeredAt(spell, at.guid);
            return;
        }
    }

    /// `executeScriptCommand`'s `despawnSelf`.
    private void despawnSelfCommand(ScriptCall call)
    {
        with (call)
        {
            auto who = target.creature !is null ? target.creature : creature;
            if (who !is null && who.ai !is null)
            {
                who.ai.scriptDespawn(step.datalong);
                map.wake(who.guid);
            }
            return;
        }
    }

    /// `executeScriptCommand`'s `setFaction`.
    private void setFactionCommand(ScriptCall call)
    {
        import dmangos.world.objects.updatefields;

        with (call)
        {
            if (planned !is null && source.mirror !is null)
            {
                const row = *step;
                planned.afterCommit ~= () { dispatchScriptCommand(type, row, map, source, target); };
                return;
            }
            if (creature is null)
                return;
            const faction = step.datalong ? step.datalong : creature.template_.faction;
            void apply()
            {
                creature.factionTemplate = context.clientData.factionTemplates.lookup(faction);
                creature.values.setFactionTemplate(faction);
                map.flushCreature(creature);
            }
            if (planned is null)
                apply();
            else
            {
                QuestActorCheckpoint saved;
                const current = creature.guid in context.recovery.outdoorQuestActors;
                if (creature.ai !is null && (current is null || !current.player)
                    && faction != creature.values.factionTemplate)
                    saved = context.recovery.outdoorCreatureCheckpoint(creature, &faction);
                if (saved.actor)
                    planned.changedActors ~= saved;
                planned.afterCommit ~= () {
                    if (saved.actor)
                    {
                        if (!context.recovery.ownsQuestActor(creature))
                            return;
                        context.recovery.outdoorQuestActors[saved.actor] = saved;
                    }
                    apply();
                };
            }
            return;
        }
    }

    /// `executeScriptCommand`'s `morphToEntryOrModel` and `mountToEntryOrModel`.
    private void morphToEntryOrModelCommand(ScriptCall call)
    {
        import dmangos.world.objects.updatefields;

        with (call)
        {
            // A model (with the additional flag), or the model of a creature entry; 0 puts its own back (or dismounts).
            if (creature is null)
                return;
            import dmangos.world.creatures.creature : chooseDisplay;

            uint display = step.datalong;
            if (display && !(step.dataFlags & ScriptFlag.commandAdditional))
            {
                const t = step.datalong in context.worldData.creatureTemplates;
                display = t is null ? 0 : chooseDisplay(*t, context.spawnRandom);
                if (display == 0)
                    return;
            }
            if (step.command == ScriptCommand.mountToEntryOrModel)
                creature.values.set!UNIT_FIELD_MOUNTDISPLAYID(display);
            else
                creature.values.set!UNIT_FIELD_DISPLAYID(display ? display
                    : creature.values.get!UNIT_FIELD_NATIVEDISPLAYID);
            map.flushCreature(creature);
            return;
        }
    }

    /// `executeScriptCommand`'s `movement`.
    private void movementCommand(ScriptCall call)
    {
        if (call.step.command == ScriptCommand.moveDynamic)
        {
            if (call.creature !is null && call.target.exists)
                scriptMoveDynamic(*call.step, call.map, call.creature, call.target);
            return;
        }
        with (call)
        {
            // `MovementType`: 0 standing, 1 wandering (so far, or as its spawn says), 2 a path round and round,
            // 4 a path there and back: path `datalong2` (0: its own), of `waypoint_path` if `datalong3` has 2.
            import dmangos.world.creatures.motion : idleMovement, MotionType, WanderMovement, WaypointMovement;
            import dmangos.vmap.math : Vector3;

            if (creature is null)
                return;
            const s = creature.spawn;
            switch (step.datalong)
            {
            case MotionType.idle:
                creature.generator = idleMovement();
                break;
            case MotionType.random:
                creature.generator = new WanderMovement(Vector3(s.x, s.y, s.z),
                    step.datalong2 ? float(step.datalong2) : s.wanderDistance, randomRun: false);
                break;
            case MotionType.waypoint, MotionType.linearWaypoint:
                const fromTable = (step.datalong3 & 2) != 0;
                const path = context.worldData.waypoints.pathFor(s.entry, s.guid, step.datalong2, fromTable);
                if (path.length == 0)
                    return;
                creature.generator = new WaypointMovement(path, step.datalong == MotionType.linearWaypoint,
                    step.datalong2, fromTable);
                break;
            default:
                return;
            }
            creature.generator.initialize(creature, map);
            map.wake(creature.guid);
            return;
        }
    }

    /// `executeScriptCommand`'s `sendAiEvent`.
    private void sendAiEventCommand(ScriptCall call)
    {
        with (call)
        {
            // An AI event of its type from the source: to the creatures around (within datalong2), or to the target.
            if (creature is null || creature.ai is null)
                return;
            if (step.datalong2)
                creature.ai.scriptThrowAiEvent(step.datalong, step.datalong2, target.guid);
            else if (target.creature !is null && target.creature.ai !is null)
                target.creature.ai.aiEventFrom(step.datalong, creature, target.guid);
            return;
        }
    }

    /// `executeScriptCommand`'s `modifyNpcFlags`.
    private void modifyNpcFlagsCommand(ScriptCall call)
    {
        import dmangos.world.objects.updatefields;

        with (call)
        {
            if (creature is null)
                return;
            const flags = creature.values.get!UNIT_NPC_FLAGS;
            uint changed = flags;
            if (step.datalong2 == 0)
                changed &= ~step.datalong;
            else if (step.datalong2 == 1)
                changed |= step.datalong;
            else if (step.datalong2 == 2)
                changed ^= step.datalong;
            creature.values.set!UNIT_NPC_FLAGS(changed);
            map.flushCreature(creature);
            return;
        }
    }

    /// `executeScriptCommand`'s `setFacing`.
    private void setFacingCommand(ScriptCall call)
    {
        with (call)
        {
            if (creature is null || !target.exists)
                return;
            import std.math : atan2;
            import dmangos.vmap.math : Vector3;
            import dmangos.world.creatures.motion : launch;

            const from = creature.position, to = target.position;
            const facing = step.datalong ? creature.spawn.orientation : atan2(to.y - from.y, to.x - from.x);
            if (creature.spline.finalized
                && launch(creature, map, [Vector3(from.x, from.y, from.z), Vector3(from.x, from.y, from.z)], Yes.walk, facing))
                map.wake(creature.guid);
            return;
        }
    }

    /// `executeScriptCommand`'s `setWorldState`.
    private void setWorldStateCommand(ScriptCall call)
    {
        with (call)
        {
            if (step.dataint[0] <= 0)
                return;
            const state = OutdoorWorldState(map.id, cast(uint) step.dataint[0], step.dataint[1]);
            if (planned !is null)
                planned.worldStates ~= state;
            else if (map.instanceId || !context.config.cluster.enabled)
                map.scriptedWorldStates[state.id] = state.value;
            else if (context.canWrite())
            {
                context.database.saveOutdoorWorldState(context.config.realmId, state);
                context.conditions.outdoorWorldStates[map.id][state.id] = state.value;
            }
            return;
        }
    }

    /// `executeScriptCommand`'s `startRelayScript`.
    private void startRelayScriptCommand(ScriptCall call)
    {
        with (call)
        {
            ulong remoteHome = noCell;
            if (planned !is null && source.mirror !is null)
            {
                remoteHome = forwardedRelayHome(map, source);
                if (remoteHome == noCell)
                {
                    const row = *step;
                    planned.afterCommit ~= () { dispatchScriptCommand(type, row, map, source, target); };
                    return;
                }
            }
            const relay = step.datalong2 ? context.worldData.dbScripts.randomRelay(step.datalong2) : step.datalong;
            if (!relay)
                return;
            if (planned is null)
                startScript(DbScriptType.relay, relay, map, source.guid, target.guid);
            else if (const steps = context.worldData.dbScripts.steps(DbScriptType.relay, relay))
            {
                auto run = prepareScriptRun(DbScriptType.relay, relay, map, source.guid, target.guid, steps);
                if (remoteHome != noCell)
                {
                    run.home = remoteHome;
                    run.anchor = source.guid;
                    planned.forwards ~= OutdoorSummonRequest(map: map.id, home: remoteHome,
                        kind: OutdoorSummonKind.relay);
                }
                else if (run.home == noCell)
                    run.home = planned.parentHome;
                trackOutdoorScript(run, force: true);
                run.outdoorSaved = true;
                planned.relayCheckpoints ~= outdoorScriptState(run, map, remoteHome == noCell);
                if (remoteHome == noCell)
                    planned.relays ~= run;
            }
            return;
        }
    }

}

unittest
{
    DbScriptStep a = {id: 1, delay: 2000, command: ScriptCommand.talk};
    DbScriptStep b = {id: 1, delay: 0, priority: 1, command: ScriptCommand.emote};
    DbScriptStep c = {id: 1, delay: 0, priority: 0, command: ScriptCommand.standState};
    auto data = new DbScriptData;
    data.add(DbScriptType.relay, a);
    data.add(DbScriptType.relay, b);
    data.add(DbScriptType.relay, c);
    const steps = data.steps(DbScriptType.relay, 1);
    assert(steps.length == 3 && steps[0].command == ScriptCommand.standState && steps[2].command == ScriptCommand.talk,
        "by delay, then priority");
    assert(data.steps(DbScriptType.questEnd, 1).length == 0);
    DbScriptStep respawn = {command: ScriptCommand.respawnGameObject};
    assert(!respawn.creatureBuddy && a.creatureBuddy);
}

/// An outdoor relay resumes its next step after the source's region moves.
unittest
{
    import core.time : MonoTime, msecs;
    import dmangos.cluster.regions : CellRect, Region, RegionState;
    import dmangos.world.creatures.creature : TempSpawnType;
    import dmangos.world.core.grid : cellCoordinate;
    import dmangos.world.creatures.motion : PointMovement;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.tests.testclient : newCreationContext, newDatabase;
    import dmangos.world.tests.testdata : creatureInnkeeper;
    import dmangos.world.objects.updatefields : UNIT_NPC_FLAGS;

    auto db = newDatabase();
    auto source = newCreationContext(db), destination = newCreationContext(db);
    source.nodeId = 1;
    destination.nodeId = 2;
    auto now = MonoTime.currTime;
    source.clock = destination.clock = () => now;
    enum uint relay = 9901, walk = 9902, arrive = 9903;
    enum uint first = 0x10000000, second = 0x20000000, reached = 0x40000000;
    const at = Position(-8930, -120, 83.53f);
    foreach (owner; [source, destination])
    {
        owner.worldData.dbScripts.add(DbScriptType.relay, DbScriptStep(relay, 0, 0, ScriptCommand.modifyNpcFlags, first, 1));
        owner.worldData.dbScripts.add(DbScriptType.relay, DbScriptStep(relay, 1000, 0, ScriptCommand.modifyNpcFlags, second, 1));
        DbScriptStep move = {id: walk, command: ScriptCommand.moveTo, datalong: arrive, x: at.x + 4, y: at.y, z: at.z};
        owner.worldData.dbScripts.add(DbScriptType.relay, move);
        owner.worldData.dbScripts.add(DbScriptType.relay, DbScriptStep(arrive, 0, 0, ScriptCommand.modifyNpcFlags, reached, 2));
    }
    auto from = source.map(0), to = destination.map(0);
    auto speaker = source.summonCreature(from, creatureInnkeeper, at, TempSpawnType.manual, 0, 0);
    auto other = source.summonCreature(from, creatureInnkeeper, Position(at.x + 500, at.y, at.z),
        TempSpawnType.manual, 0, 0);
    assert(source.startScript(DbScriptType.relay, relay, from, speaker.guid, 0));
    assert(source.startScript(DbScriptType.relay, relay, from, other.guid, 0));
    assert(source.startScript(DbScriptType.relay, walk, from, speaker.guid, 0));
    source.dbScripts.updateScripts(400);
    speaker.tick(from, 400);
    assert(cast(PointMovement) speaker.generator !is null && !speaker.spline.finalized);
    now += 400.msecs;
    assert(speaker.values.get!UNIT_NPC_FLAGS & first);
    speaker.values.removeFlags!UNIT_NPC_FLAGS(first);

    const x = cellCoordinate(at.x), y = cellCoordinate(at.y);
    auto region = Region(7, 0, CellRect(x, y, x + 1, y + 1), 1, 1, RegionState.revoking, 2);
    ubyte[][uint] leaving, unused;
    source.recovery.regionsChanged(null, [region], null, leaving);
    now += 200.msecs;
    region.owner = 2;
    region.state = RegionState.granted;
    region.next = 0;
    destination.recovery.regionsChanged([region], null, [region.id: cast(const(ubyte)[]) leaving[region.id]], unused);
    auto resumed = to.creatureAt(speaker.guid);
    assert(resumed !is null && from.creatureAt(speaker.guid) is null);
    assert(cast(PointMovement) resumed.generator !is null && resumed.spline.timePassed == speaker.spline.timePassed);
    assert(destination.dbScripts.runningScripts == 1 && source.dbScripts.runningScripts == 1,
        "only the run anchored in the departing region moves");

    destination.dbScripts.updateScripts(350);
    assert(!(resumed.values.get!UNIT_NPC_FLAGS & (first | second)));
    destination.dbScripts.updateScripts(100);
    assert((resumed.values.get!UNIT_NPC_FLAGS & (first | second)) == second);
    assert(destination.dbScripts.runningScripts == 0);
    foreach (_; 0 .. 20)
    {
        resumed.tick(to, 250);
        destination.dbScripts.updateScripts(250);
    }
    assert(cast(PointMovement) resumed.generator is null && (resumed.position.x - (at.x + 4)) ^^ 2 < 0.01f);
    assert(resumed.values.get!UNIT_NPC_FLAGS & reached, "the arrival relay runs once at the destination");
    source.dbScripts.updateScripts(600);
    assert((other.values.get!UNIT_NPC_FLAGS & (first | second)) == (first | second));
    assert(source.dbScripts.runningScripts == 0);
}

/**
 * A relay script run by the context: the innkeeper's emote at once, a second on its yell and the
 * player's quest explored; then it stops, as no buddy it needs is near, before its last step.
 */
unittest
{
    import std.algorithm.searching : canFind;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.creatures.npcdata : BroadcastText;
    import dmangos.world.objects : HighGuid, makeGuid;
    import dmangos.world.session.opcodes;
    import dmangos.world.character.quests : Quest, QuestState;
    import dmangos.world.character.player : PlayerState;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;
    import dmangos.world.objects.updatefields;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    enum uint yell = 95101, relay = 500, questId = 9400;
    context.worldData.npcs.broadcastTexts[yell] = BroadcastText("Behold!", "", 0, 1);
    Quest q = {id: questId, method: 2, maxLevel: 60, title: "Witness", specialFlags: 0x02};
    context.worldData.quests.quests[questId] = q;
    with (context.worldData.dbScripts)
    {
        add(DbScriptType.relay, DbScriptStep(relay, 0, 0, ScriptCommand.emote, 5));
        add(DbScriptType.relay, DbScriptStep(relay, 1000, 0, ScriptCommand.talk, 0, 0, 0, 0, 0, 0, [yell, 0, 0, 0]));
        add(DbScriptType.relay, DbScriptStep(relay, 1000, 1, ScriptCommand.questExplored, questId));
        add(DbScriptType.relay, DbScriptStep(relay, 2000, 0, ScriptCommand.terminateScript, 99999, 10));
        add(DbScriptType.relay, DbScriptStep(relay, 3000, 0, ScriptCommand.modifyNpcFlags, 0x80, 1));
    }
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f, 1.97f));
    auto map = context.map(0);
    auto keeper = cast(Creature) map.findObject(makeGuid(HighGuid.unit, creatureInnkeeper, innkeeperSpawn));
    anduin.session.character.quests.add(context.worldData.quests.quests[questId]);
    anduin.read();
    const flags = keeper.values.get!UNIT_NPC_FLAGS;

    assert(!context.startScript(DbScriptType.relay, 501, map, keeper.guid, anduin.session.state.guid));
    assert(context.startScript(DbScriptType.relay, relay, map, keeper.guid, anduin.session.state.guid));
    context.dbScripts.updateScripts(0);
    assert(opcodesOf(anduin.read()).canFind(Opcode.SMSG_EMOTE), "the emote at once");
    context.dbScripts.updateScripts(999);
    assert(!opcodesOf(anduin.read()).canFind(Opcode.SMSG_MESSAGECHAT), "not yet");
    context.dbScripts.updateScripts(1);
    const said = opcodesOf(anduin.read());
    assert(said.canFind(Opcode.SMSG_MESSAGECHAT) && said.canFind(Opcode.SMSG_QUESTUPDATE_COMPLETE), "the yell, the place");
    const me = cast(PlayerState) anduin.session.state;
    assert(me.questStatus[questId].status == QuestState.complete);
    context.dbScripts.updateScripts(2000);
    assert(context.dbScripts.runningScripts == 0, "stopped: no buddy near");
    assert(keeper.values.get!UNIT_NPC_FLAGS == flags, "its last step never ran");

    // EventAI: a player's emote at it gives kill credit and starts a relay script (a stand state).
    import dmangos.world.creatures.eventai;

    enum uint wave = 101, credit = 9401, sit = 501;
    Quest c = {id: credit, method: 2, maxLevel: 60, title: "Greet", specialFlags: 0x20};
    c.reqCreatureOrGoId[0] = 12345;
    c.reqCreatureOrGoCount[0] = 1;
    context.worldData.quests.quests[credit] = c;
    anduin.session.character.quests.add(context.worldData.quests.quests[credit]);
    context.worldData.dbScripts.add(DbScriptType.relay, DbScriptStep(sit, 0, 0, ScriptCommand.standState, 1));
    EventAiEvent greeted = {id: 1, type: EventType.receiveEmote, chance: 100, params: [wave, 0, 0, 0, 0, 0]};
    greeted.actions[0] = EventAiAction(ActionType.killedMonster, [12345, EventTarget.actionInvoker, 0]);
    greeted.actions[1] = EventAiAction(ActionType.startRelayScript, [sit, EventTarget.actionInvoker, 0]);
    auto events = [greeted];
    keeper.ai.setScript(events, context.worldData.eventAi);
    anduin.read();
    keeper.ai.receivedEmote(me.guid, wave);
    assert(opcodesOf(anduin.read()).canFind(Opcode.SMSG_QUESTUPDATE_ADD_KILL), "the credit");
    assert(me.questStatus[credit].status == QuestState.complete);
    context.dbScripts.updateScripts(0);
    assert(keeper.values.getByte!UNIT_FIELD_BYTES_1(0) == 1, "sitting, by the relay script");

    // A relay sets its owner's phase and increments it after a delay, with a player as invoker.
    enum uint phaseRelay = 509;
    context.worldData.dbScripts.add(DbScriptType.relay, DbScriptStep(phaseRelay, 0, 0, ScriptCommand.setEventPhase, 2));
    context.worldData.dbScripts.add(DbScriptType.relay, DbScriptStep(phaseRelay, 100, 0, ScriptCommand.incrementEventPhase, 1));
    EventAiEvent phased = {id: 21, type: EventType.receiveEmote, chance: 100,
        inversePhaseMask: ~(1u << 3), params: [wave, 0, 0, 0, 0, 0]};
    phased.actions[0] = EventAiAction(ActionType.setStandState, [4, 0, 0]);
    keeper.ai.setScript([phased], context.worldData.eventAi);
    assert(context.startScript(DbScriptType.relay, phaseRelay, map, keeper.guid, me.guid));
    context.dbScripts.updateScripts(0);
    keeper.ai.receivedEmote(me.guid, wave);
    assert(keeper.values.getByte!UNIT_FIELD_BYTES_1(0) == 1);
    context.dbScripts.updateScripts(100);
    keeper.ai.receivedEmote(me.guid, wave);
    assert(keeper.values.getByte!UNIT_FIELD_BYTES_1(0) == 4, "the phase-three rule fires after both relay steps");
    keeper.ai.scriptStandState(1);

    // A model (the additional flag), then its own again.
    enum uint morph = 502;
    DbScriptStep toModel = {id: morph, command: ScriptCommand.morphToEntryOrModel, datalong: 308,
        dataFlags: ScriptFlag.commandAdditional};
    DbScriptStep back = {id: morph, delay: 1000, command: ScriptCommand.morphToEntryOrModel};
    context.worldData.dbScripts.add(DbScriptType.relay, toModel);
    context.worldData.dbScripts.add(DbScriptType.relay, back);
    const own = keeper.values.get!UNIT_FIELD_DISPLAYID;
    context.startScript(DbScriptType.relay, morph, map, keeper.guid, 0);
    context.dbScripts.updateScripts(0);
    assert(keeper.values.get!UNIT_FIELD_DISPLAYID == 308);
    context.dbScripts.updateScripts(1000);
    assert(keeper.values.get!UNIT_FIELD_DISPLAYID == own);

    // A walk to a point 4 yards off, then a relay script there (an emote), and back to standing.
    import core.time : msecs;
    import dmangos.world.creatures.motion : PointMovement;

    enum uint walk = 503, arrive = 504;
    const from = keeper.position;
    DbScriptStep go = {id: walk, command: ScriptCommand.moveTo, datalong: arrive, x: from.x + 4, y: from.y, z: from.z};
    context.worldData.dbScripts.add(DbScriptType.relay, go);
    context.worldData.dbScripts.add(DbScriptType.relay, DbScriptStep(arrive, 0, 0, ScriptCommand.emote, 3));
    const was = keeper.generator;
    context.startScript(DbScriptType.relay, walk, map, keeper.guid, 0);
    context.dbScripts.updateScripts(0);
    assert(cast(PointMovement) keeper.generator !is null && !keeper.spline.finalized, "walking");
    anduin.read();
    foreach (_; 0 .. 20)
        map.update(250.msecs);
    assert(keeper.generator is was, "back to what it did");
    const there = keeper.position;
    assert((there.x - from.x - 4) ^^ 2 + (there.y - from.y) ^^ 2 < 0.01f);
    context.dbScripts.updateScripts(0);
    assert(opcodesOf(anduin.read()).canFind(Opcode.SMSG_EMOTE), "its relay script, there");

    // AI events: the innkeeper, greeted, throws one; the trainer near it answers with an emote.
    {
        auto trainer = cast(Creature) map.findObject(makeGuid(HighGuid.unit, creatureTrainer, trainerSpawn));
        EventAiEvent greet = {id: 3, type: EventType.receiveEmote, chance: 100, params: [wave + 2, 0, 0, 0, 0, 0]};
        greet.actions[0] = EventAiAction(ActionType.throwAiEvent, [5, 50, EventTarget.actionInvoker]);
        auto throwing = [greet];
        keeper.ai.setScript(throwing, context.worldData.eventAi);
        EventAiEvent heard = {id: 4, type: EventType.receiveAiEvent, chance: 100,
            params: [5, creatureInnkeeper, 0, 0, 0, 0]};
        heard.actions[0] = EventAiAction(ActionType.emote, [4, 0, 0]);
        auto hearing = [heard];
        trainer.ai.setScript(hearing, context.worldData.eventAi);
        anduin.read();
        keeper.ai.receivedEmote(me.guid, wave + 2);
        bool answered;
        foreach (packet; anduin.read())
            if (packet.opcode == Opcode.SMSG_EMOTE && packet.body_.length >= 12)
            {
                auto r = ByteReader(packet.body_);
                const emote = r.read!uint, who = r.read!ulong;
                answered |= emote == 4 && who == trainer.guid;
            }
        assert(answered, "the trainer heard the innkeeper's AI event");
    }

    // A player's spells: a dummy effect runs the spell's script (the place explored); a wild summon summons.
    {
        import dmangos.world.spells.spellhandlers : testSpell;

        enum uint ritual = 95200, call = 95201, rite = 9402;
        Quest r = {id: rite, method: 2, maxLevel: 60, title: "Rite", specialFlags: 0x02};
        context.worldData.quests.quests[rite] = r;
        anduin.session.character.quests.add(context.worldData.quests.quests[rite]);
        context.worldData.spells.byId[ritual] = testSpell(ritual, 3, 1, 0);
        context.worldData.spells.edit(ritual).casting.dmgClass = DamageClass.none;
        context.worldData.dbScripts.add(DbScriptType.spell, DbScriptStep(ritual, 0, 0, ScriptCommand.questExplored, rite));
        anduin.session.character.spells.castTriggeredAt(ritual, me.guid);
        context.dbScripts.updateScripts(0);
        assert(me.questStatus[rite].status == QuestState.complete, "the spell's script");

        context.worldData.spells.byId[call] = testSpell(call, 41, 1, 0);
        context.worldData.spells.edit(call).miscValue[0] = creatureTrainer;
        context.worldData.spells.edit(call).casting.dmgClass = DamageClass.none;
        anduin.session.character.spells.castTriggeredAt(call, me.guid);
        bool found;
        foreach (near; map.creaturesNear(me.position, 5))
            if (near.summon.summoner == me.guid && near.template_.entry == creatureTrainer)
                found = true;
        assert(found, "summoned beside the caster");
    }

    // A summon (for 3 seconds): beside it, and gone after its time out of combat, for good.
    import dmangos.world.creatures.creature : TempSpawnType;

    EventAiEvent called = {id: 2, type: EventType.receiveEmote, chance: 100, params: [wave + 1, 0, 0, 0, 0, 0]};
    called.actions[0] = EventAiAction(ActionType.spawn, [creatureTrainer, EventTarget.self, 3000]);
    auto summoning = [called];
    keeper.ai.setScript(summoning, context.worldData.eventAi);
    const before = map.creaturesNear(keeper.position, 10).length;
    keeper.ai.receivedEmote(me.guid, wave + 1);
    Creature summoned;
    foreach (near; map.creaturesNear(keeper.position, 10))
        if (near.summon.type != TempSpawnType.none)
            summoned = near;
    assert(summoned !is null && summoned.template_.entry == creatureTrainer && summoned.summon.summoner == keeper.guid);
    const guid = summoned.guid;
    map.update(2000.msecs);
    assert(map.findObject(guid) !is null);
    map.update(1100.msecs);
    assert(map.findObject(guid) is null, "gone after its time");
    assert(map.creaturesNear(keeper.position, 10).length == before);

    // Its look by its script: another model, a mount, its weapons out; then it dies of its own accord.
    EventAiEvent changed = {id: 3, type: EventType.receiveEmote, chance: 100, params: [wave + 2, 0, 0, 0, 0, 0]};
    changed.actions[0] = EventAiAction(ActionType.morph, [0, 1234, 0]);
    changed.actions[1] = EventAiAction(ActionType.mount, [0, 555, 0]);
    changed.actions[2] = EventAiAction(ActionType.setSheath, [1, 0, 0]);
    auto looks = [changed];
    keeper.ai.setScript(looks, context.worldData.eventAi);
    keeper.ai.receivedEmote(me.guid, wave + 2);
    assert(keeper.values.get!UNIT_FIELD_DISPLAYID == 1234 && keeper.values.get!UNIT_FIELD_MOUNTDISPLAYID == 555
        && keeper.values.getByte!UNIT_FIELD_BYTES_2(0) == 1, "its new look");
    // Held in place, a unit field set, threat wiped from everyone.
    EventAiEvent held = {id: 5, type: EventType.receiveEmote, chance: 100, params: [wave + 4, 0, 0, 0, 0, 0]};
    held.actions[0] = EventAiAction(ActionType.setImmobilized, [1, 0, 0]);
    held.actions[1] = EventAiAction(ActionType.setUnitField, [UNIT_NPC_EMOTESTATE.offset, 69, EventTarget.self]);
    held.actions[2] = EventAiAction(ActionType.threatAllPct, [-100, 0, 0]);
    auto holding = [held];
    keeper.ai.setScript(holding, context.worldData.eventAi);
    keeper.ai.receivedEmote(me.guid, wave + 4);
    assert(keeper.immobilized && keeper.values.get!UNIT_NPC_EMOTESTATE == 69, "held, and its emote state set");

    // It becomes another creature: the banker's entry, keeping its guid.
    const keeperGuid = keeper.guid;
    EventAiEvent becomes = {id: 6, type: EventType.receiveEmote, chance: 100, params: [wave + 5, 0, 0, 0, 0, 0]};
    becomes.actions[0] = EventAiAction(ActionType.updateTemplate, [creatureBanker, 0, 0]);
    auto becoming = [becomes];
    keeper.ai.setScript(becoming, context.worldData.eventAi);
    keeper.ai.receivedEmote(me.guid, wave + 5);
    assert(keeper.template_.entry == creatureBanker && keeper.values.get!OBJECT_FIELD_ENTRY == creatureBanker
        && keeper.guid == keeperGuid && keeper.alive, "a banker now");

    EventAiEvent ended = {id: 4, type: EventType.receiveEmote, chance: 100, params: [wave + 3, 0, 0, 0, 0, 0]};
    ended.actions[0] = EventAiAction(ActionType.die, [0, 0, 0]);
    auto ending = [ended];
    keeper.ai.setScript(ending, context.worldData.eventAi);
    keeper.ai.receivedEmote(me.guid, wave + 3);
    assert(!keeper.alive, "it died");
}
