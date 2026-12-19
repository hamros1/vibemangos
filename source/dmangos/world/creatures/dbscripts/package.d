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
import dmangos.world.combat.unit : UnitRef;
import dmangos.scripting.registry : ScriptRuntime;
import dmangos.world.cluster.creatureloans : CreatureLoans;
import dmangos.world.cluster.regionrecovery : RegionRecoverer;
import dmangos.world.core.map : Map;
import dmangos.world.data.database : OutdoorQuestUpdate, OutdoorScriptCheckpoint, OutdoorSummonRequest, OutdoorWorldState,
    QuestActorCheckpoint;
import dmangos.world.data.worldconditions : WorldConditions;
import dmangos.world.instances.dungeons : Dungeons;
import dmangos.world.instances.scripthost : InstanceScript;
import dmangos.grid : noCell;
import dmangos.world.objects.movement : Position;
import dmangos.world.objects.respawns : ObjectRespawns;
import dmangos.world.character.quests : QuestStatus;
import dmangos.world.spells.summons : Summons;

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
    pauseWaypoints = 32, stopExperience = 33, /// (`datalong` 1: the player gains no more, 0: again)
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
    import dmangos.protocol.updatefields : TypeId;

    ulong guid;
    Position position;
    Creature creature;   /// if it is one
    GameObject go;       /// ditto
    ushort node;         /// the node that simulates it, when another does (its location is as observed here)
    TypeId seen;         /// ditto: what it is

    /// Whether there is one.
    @property bool exists() const pure nothrow @nogc @safe
    {
        return guid != 0;
    }

    /// Whether it is a creature or a game object .
    @property bool creatureOrGo() const
    {
        return creature !is null || go !is null || (node && seen != TypeId.player);
    }

    @property bool isCreature() const
    {
        return creature !is null || (node && seen == TypeId.unit);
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

/// The services available once the world has built the systems that use its database scripts.
package(dmangos.world) struct DbScriptRuntime
{
    ObjectRespawns objectRespawns;
    CreatureLoans loans;
    RegionRecoverer recovery;
    Dungeons dungeons;
    ScriptRuntime scripts;
    Summons summons;
    WorldConditions conditions;

    long delegate() clock;
    InstanceScript delegate(uint instance) instanceScript;
    ushort delegate(ulong player, Map where) playerNode;
    void delegate(uint mailTemplate, uint sender, uint recipient, uint money, uint delay) templateLetter;
}

/**
 * The database scripts under way on this node (`WorldContext.dbScripts`): starting a script, the steps due each
 * tick, the commands, and their checkpoints across the cluster.
 */
final class DbScripts
{
    import dmangos.bytes : ByteReader, ByteWriter;
    import dmangos.world.objects : temporaryCounterStart;
    import dmangos.world.core.mapworld : MapWorld;

    import dmangos.world.core.worldenvironment : WorldEnvironment;
    private WorldEnvironment env; /// what it runs on: data, settings, time, database
    import dmangos.world.core.map : MapDirectory;
    private MapDirectory mapDir; /// the maps
    import dmangos.world.character : PlayerDirectory;
    private PlayerDirectory players; /// the players, here and on other nodes
    import dmangos.world.core.idsource : IdSource;
    private IdSource ids; /// new ids
    import dmangos.world.core.spawnbook : SpawnBook;
    private SpawnBook spawnBook; /// the spawns, their makers and respawns
    private DbScriptRuntime runtime;
    import dmangos.world.objects.ships : Ships;
    private Ships fleet; /// the ships and zeppelins
    import dmangos.world.cluster.hooks : ClusterHooks;
    private ClusterHooks cluster; /// how this node reaches the others

    ///
    this(MapWorld world, MapDirectory mapDir, SpawnBook spawnBook, Ships fleet, ClusterHooks cluster)
    {
        this.fleet = fleet;
        this.cluster = cluster;
        this.env = world;
        this.mapDir = mapDir;
        this.players = world;
        this.ids = world;
        this.spawnBook = spawnBook;
    }

    /// The composition root supplies these after making the other world systems, before loading cells.
    package(dmangos.world) void attachRuntime(DbScriptRuntime runtime)
    {
        this.runtime = runtime;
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
    import dmangos.grid : noCell;
    import dmangos.world.core.map : GameObjectOnMap, Map;
    import dmangos.world.objects.movement : Position;

    import dmangos.world.creatures.dbscripts.outdoor : DbScriptOutdoor;
    import dmangos.world.creatures.dbscripts.handoff : DbScriptHandoff;
    import dmangos.world.creatures.dbscripts.players : DbScriptPlayers;
    import dmangos.world.creatures.dbscripts.movement : DbScriptMovement;
    import dmangos.world.creatures.dbscripts.spawning : DbScriptSpawning;
    import dmangos.world.creatures.dbscripts.talk : DbScriptTalk;
    import dmangos.world.creatures.dbscripts.state : DbScriptState;
    import dmangos.world.creatures.dbscripts.relays : DbScriptRelays;
    mixin DbScriptOutdoor;
    mixin DbScriptHandoff;
    mixin DbScriptPlayers;
    mixin DbScriptMovement;
    mixin DbScriptSpawning;
    mixin DbScriptTalk;
    mixin DbScriptState;
    mixin DbScriptRelays;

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
        if (!peer || message.sequence <= lastCreatureStep.get(peer, 0) || !env.canWrite()
            || message.table > DbScriptType.max || cast(int) (fleet.transportNow() - message.sentAt) > maxTransitMs)
            return;
        if (env.clientData.maps.lookup(message.map) is null || runtime.dungeons.instanceable(message.map))
            return;
        lastCreatureStep[peer] = message.sequence;
        const type = cast(DbScriptType) message.table;
        foreach (ref step; env.worldData.dbScripts.steps(type, message.script))
        {
            if (step.fingerprint != message.fingerprint)
                continue;
            if (step.command == ScriptCommand.tempSpawnCreature)
            {
                const at = Position(message.x, message.y, message.z, message.orientation);
                if (message.source && message.actor == message.source
                    && ((step.x == 0 && step.y == 0 && step.z == 0) || at == Position(step.x, step.y, step.z, step.o)))
                    placeScriptCreature(mapDir.map(message.map), step, at, message.source, message.target, type, peer,
                        message.forwarded);
                return;
            }
            auto region = mapDir.existingMap(message.map, 0);
            if (!step.runsAtCreature || region is null)
                return;
            auto source = scriptObject(region, message.source), target = scriptObject(region, message.target);
            const actor = scriptActor(step, source, target);
            if (actor.guid != message.actor || !actor.isCreature)
                return;
            if (actor.creature !is null)
                executeScriptCommand(type, step, region, source, target, conditionChecked: true);
            else if (!message.forwarded && actor.node && actor.node != peer
                && actor.node != env.node && sendScriptCreatureStep !is null)
            {
                ScriptCreatureStep next = message;
                next.sequence = ids.nextGameplaySequence();
                next.forwarded = true;
                sendScriptCreatureStep(actor.node, next);
            }
            return;
        }
    }

    void scriptGameObjectArrived(ushort peer, const ref ScriptGameObject command)
    {
        if (!peer || command.sequence <= lastScriptGameObject.get(peer, 0) || !env.canWrite()
            || command.action > ScriptGameObject.Action.max
            || env.clientData.maps.lookup(command.map) is null || runtime.dungeons.instanceable(command.map))
            return;
        lastScriptGameObject[peer] = command.sequence;
        final switch (command.action)
        {
        case ScriptGameObject.Action.summon:
            placeWildGameObject(mapDir.map(command.map), command.entry,
                Position(command.x, command.y, command.z, command.orientation), command.delay, peer, command.forwarded);
            break;
        case ScriptGameObject.Action.respawn, ScriptGameObject.Action.despawn,
            ScriptGameObject.Action.open, ScriptGameObject.Action.close:
            scriptGameObjectAction(mapDir.map(command.map), command.target, command.delay, command.action, peer, command.forwarded);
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
        const steps = env.worldData.dbScripts.steps(type, id);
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

    /// Runs the steps whose time has come, `diff` milliseconds on.
    package(dmangos.world) void updateScripts(uint diff)
    {
        pollOutdoorSummons();
        if (retryOutdoorScriptRecovery && env.unixTime >= nextOutdoorScriptRecovery)
            restoreOutdoorScripts();
        // A copy: a step may start a relay script.
        foreach (run; scriptRuns.dup)
        {
            run.elapsed += diff > uint.max - run.elapsed ? uint.max - run.elapsed : diff;
            auto map = mapDir.existingMap(run.mapId, run.instanceId);
            if (map !is null && run.outdoorSequence && (env.unixTime < run.outdoorRetryAt || !env.canWrite()
                    || !cluster.ownsCell(run.mapId, run.home)
                    || (!run.outdoorSaved && !beginOutdoorRun(run, map))))
                continue;
            if (run.waitingForSummons && !outdoorSummonsDone(run))
                continue;
            if (map !is null && run.waitForPlayersUntil)
            {
                if (env.unixTime < run.waitForPlayersUntil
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
                    if (!terminator && env.canWrite())
                    {
                        if (stagesEffects)
                            publishOutdoorStep(map, planned);
                        else
                            runScriptStep(run.type, *step, map, run.source, run.target);
                    }
                    if (run.waitingForSummons)
                    {
                        run.outdoorRetryAt = env.unixTime + 1;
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

    /// Run the immediate, target-only spell steps on the map that owns the target.
    package(dmangos.world) void applyTargetSpellScript(uint spell, Map map, ulong caster, ulong target)
    {
        foreach (ref step; env.worldData.dbScripts.steps(DbScriptType.spell, spell))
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
            return ScriptThing(guid, o.position, cast(Creature) o, cast(GameObject) o, Map.nodeOf(o), o.fields.type);
        return ScriptThing.init;
    }

    /// Another node's creature, as observed here.
    private static ScriptThing thing(UnitRef other)
    {
        import dmangos.protocol.updatefields : TypeId;

        return ScriptThing(other.combatGuid, other.position, null, null, other.node, TypeId.unit);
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
        import dmangos.protocol.updatefields : OBJECT_FIELD_ENTRY, UNIT_FIELD_HEALTH;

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
                        if (counterOf(mirror.combatGuid) == spawn && mirror.alive != deadOk)
                            buddies ~= thing(mirror);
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
                        if (mirror.entry == step.buddyEntry && mirror.alive != deadOk)
                            consider(thing(mirror));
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
        import dmangos.grid : cellCoordinate, cellKey;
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
            spawnBook.indexSpawns();
            if (const index = step.searchRadius in spawnBook.gameObjectSpawnIndex)
                if (env.worldData.gameObjectSpawns[*index].map == map.id)
                    found(env.worldData.gameObjectSpawns[*index]);
            return buddies.length != 0;
        }
        if (!step.buddyEntry || (step.dataFlags & (ScriptFlag.buddyByPool | ScriptFlag.buddyBySpawnGroup)))
            return false;
        const origin = source.creatureOrGo || !target.exists ? source : target;
        if (!origin.exists)
            return false;
        const cells = map.id in env.worldData.gameObjectCells;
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
                    const spawn = &env.worldData.gameObjectSpawns[index];
                    if (spawn.entry != step.buddyEntry)
                        continue;
                    const distance = distanceSq(at, Position(spawn.x, spawn.y, spawn.z));
                    if (distance > nearest)
                        continue;
                    if (all)
                        found(*spawn);
                    else if (best == size_t.max || distance < nearest
                        || (distance == nearest && spawn.guid < env.worldData.gameObjectSpawns[best].guid))
                    {
                        best = index;
                        nearest = distance;
                    }
                }
        if (best != size_t.max)
            found(env.worldData.gameObjectSpawns[best]);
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
        if (!step.runsAtCreature || !actor.isCreature || !actor.node)
            return executeScriptCommand(type, step, map, source, target);
        if (map.instanceId || sendScriptCreatureStep is null || !env.canWrite() || actor.node == env.node)
            return false;
        if (step.conditionId)
        {
            auto player = scriptPlayer(source, target);
            if (!scriptConditionMet(map, step.conditionId, player))
                return false;
        }
        const message = ScriptCreatureStep(ids.nextGameplaySequence(), actor.guid, source.guid, target.guid,
            map.id, step.id, step.fingerprint, fleet.transportNow(), cast(ubyte) type);
        sendScriptCreatureStep(actor.node, message);
        return false;
    }

    /// A known static buddy's relay follows its spawn cell, even if the destination changes workers.
    private ulong forwardedRelayHome(Map map, const ref ScriptThing source)
    {
        import dmangos.grid : cellKeyAt;
        import dmangos.world.objects : counterOf, highGuidOf, HighGuid, isCreatureGuid;

        const counter = counterOf(source.guid);
        if (!isCreatureGuid(source.guid) || counter >= temporaryCounterStart || cluster.regionOwnerAround is null)
            return noCell;
        const spawn = spawnBook.creatureSpawnOf(counter);
        if (spawn is null || spawn.map != map.id || runtime.loans.creatureOnLoan(counter)
            || cluster.regionOwnerAround(map.id, Position(spawn.x, spawn.y, spawn.z), 0) != source.node)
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
                    import dmangos.protocol.updatefields : OBJECT_FIELD_ENTRY, UNIT_FIELD_HEALTH;

                    foreach (mirror; map.creatureReplicasNear(at, step.datalong2))
                        if (mirror.combatGuid != searcher.guid && mirror.entry == step.datalong && mirror.alive)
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
                if (auto session = players.onlinePlayer(o.guid))
                    return session;
        return null;
    }

    private ulong[] stepObjects; // the guids the running step began with (`runScriptStep`)

    private bool scriptConditionMet(Map map, uint id, Character player)
    {
        return player is null ? runtime.conditions.mapConditionMet(map, id) : player.npcs.conditionMet(id);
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
            if (source.exists && runtime.summons.resolveCreatureSummonPosition(map, source.guid, at))
                placeScriptCreature(map, step, at, source.guid, target.guid, type, 0, forwarded: false, planned);
            break;
        }
        case ScriptCommand.openDoor, ScriptCommand.closeDoor:
            openDoorCommand(call);
            break;
        case ScriptCommand.removeAura:
            if (creature !is null && creature.ai !is null)
                creature.ai.scriptRemoveAura(creature.guid, step.datalong);
            else if (auto session = cast(typeof(player)) players.onlinePlayer(source.guid))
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

    /// `what`, now, or once a staged step is committed.
    private static void afterCommitOrNow(OutdoorScriptStep* planned, void delegate() what)
    {
        if (planned !is null)
            planned.afterCommit ~= what;
        else
            what();
    }

}
