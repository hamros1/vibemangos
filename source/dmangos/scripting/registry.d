/**
 * Scripts found at compile time and run without allocating.
 *
 * A script is a struct carrying a UDA of its kind (`@creature("boss_mr_smite")`). `ScriptRuntime.of`
 * walks the modules it is given with `static foreach`, finds those structs, checks them (every `on`
 * handles an event of its kind or a step of one of its schedules; no name is served twice) and, for
 * each, generates a table of function pointers: one per event of its kind (null for those it does
 * not handle), its schedules' tick, and the persistence of its state.
 *
 * The state of every live script lives in a pool of its type: chunks of structs that never move
 * (a handler may make more scripted creatures while it runs). Entities hold a `ScriptHandle`; a
 * handle to a slot since reused is refused by its generation.
 */
module dmangos.scripting.registry;

import std.meta : AliasSeq, staticIndexOf;
import std.traits : getUDAs, hasUDA, isInstanceOf, Parameters, Unqual;

import dmangos.bytes : ByteReader, ByteWriter;
import dmangos.scripting.api;
import dmangos.scripting.schedule : Schedule;
import dmangos.scripting.state : loadScript, progressOf, saveScript;
import dmangos.scripting.tunables : declareTunables, describeTunables, isTunables, TunableField;
import dmangos.scripting.abilities : Abilities, abilityTunables;
import dmangos.scripting.phases : Phases;
import dmangos.scripting.areas : areaTunables, Watched;
import dmangos.scripting.sequences : Sequence, sequenceTunables;
import dmangos.scripting.tags : declareTags, Tag;
import dmangos.scripting.voices : VoiceRule;

// ---------------------------------------------------------------------------
// Kinds of scripts: their UDA, their context and their events
// ---------------------------------------------------------------------------

/// A creature script, for the `creature_template` rows with these `ScriptName`s.
struct creature
{
    string[] names;

    ///
    this(string[] names...) pure nothrow @safe
    {
        this.names = names.dup;
    }
}

/**
 * Beside `@creature`: the creature's own AI from the database (its EventAI rows) runs as well. The script only adds
 * to it (a gossip menu, a quest's turn, a look) and leaves the fight to those rows; without this a script replaces
 * them. CMaNGOS's like: a script with no `GetAI`.
 */
enum keepsDatabaseAi;

/// A dungeon script, for the `instance_template` rows with these `ScriptName`s: one per copy.
struct instance
{
    string[] names;

    ///
    this(string[] names...) pure nothrow @safe
    {
        this.names = names.dup;
    }
}

/// A game object script, for the `gameobject_template` rows with these `ScriptName`s.
struct gameObject
{
    string[] names;

    ///
    this(string[] names...) pure nothrow @safe
    {
        this.names = names.dup;
    }
}

/// A spell script, for the `spell_scripts` rows with these `ScriptName`s.
struct spell
{
    string[] names;

    ///
    this(string[] names...) pure nothrow @safe
    {
        this.names = names.dup;
    }
}

/**
 * Spell scripts of items, quests and the world: a spell script serves these spells by id too, where
 * `spell_scripts` names none: the spells CMaNGOS's core scripts by id (the item and holiday cases of
 * `Spell::EffectDummy` and `EffectScriptEffect`). Beside `@spell`, whose first name it goes by.
 */
struct spellIds
{
    uint[] ids;

    ///
    this(uint[] ids...) pure nothrow @safe
    {
        this.ids = ids.dup;
    }
}

/// `spellIds` that 1.12's client lacks: the script serves them on 2.4.3 and 3.3.5a.
spellIds tbcSpellIds(uint[] ids...) pure nothrow @safe
{
    import dmangos.clientversion : isTbc;

    return isTbc ? spellIds(ids) : spellIds.init;
}

/// `spellIds` that only 3.3.5a's client has.
spellIds wrathSpellIds(uint[] ids...) pure nothrow @safe
{
    import dmangos.clientversion : isWotlk;

    return isWotlk ? spellIds(ids) : spellIds.init;
}

/// An area trigger script, for the `scripted_areatrigger` rows with these `ScriptName`s.
struct areaTrigger
{
    string[] names;

    ///
    this(string[] names...) pure nothrow @safe
    {
        this.names = names.dup;
    }
}

/// A scripted event's script (`scripted_event_id`: an event a spell or a game object starts), for these names.
struct scriptedEvent
{
    string[] names;

    ///
    this(string[] names...) pure nothrow @safe
    {
        this.names = names.dup;
    }
}

/// An item script, for the `item_template` rows with these `ScriptName`s.
struct item
{
    string[] names;

    ///
    this(string[] names...) pure nothrow @safe
    {
        this.names = names.dup;
    }
}

/// A world map's script, for the `world_template` row (a continent) with this `ScriptName`.
struct world
{
    string[] names;

    ///
    this(string[] names...) pure nothrow @safe
    {
        this.names = names.dup;
    }
}

/// What kind of script.
enum ScriptKind : ubyte
{
    creature,
    instance,
    gameObject,
    spell,
    areaTrigger,
    event,
    item,
    world, /// ditto
}

/// The context and events of each kind.
template KindInfo(ScriptKind kind)
{
    static if (kind == ScriptKind.creature)
    {
        alias Context = CreatureContext;
        alias Events = AliasSeq!(Spawned, Reset, EnteredCombat, Damaged, KilledUnit, Died, Evaded, SpellHit, Signal,
            MovementDone, WaypointReached, GossipHello, GossipSelect, QuestAccepted, QuestRewarded,
            SummonedDied, SummonedArrived, UnitInSight, EmoteReceived,
            AuraRemoved,
            StealthAlert, CreatureCastFinished, CreatureHealed, OwnerKilledUnit, AiEvent, SpellSummoned,
            Unsummoned, SpellClicked, SpellHitTarget, VehiclePassengerChanged, DirectSpellDamage);
        alias Attribute = .creature;
    }
    else static if (kind == ScriptKind.gameObject)
    {
        alias Context = GameObjectContext;
        alias Events = AliasSeq!(ObjectUsed, Signal, Spawned, QuestAccepted, TrapSprung,
            /* the war effort: */ QuestRewarded, TrapDisarmed, GossipSelect, Looted);
        alias Attribute = .gameObject;
    }
    else static if (kind == ScriptKind.item)
    {
        alias Context = ItemContext;
        alias Events = AliasSeq!(ItemUsed);
        alias Attribute = .item;
    }
    else static if (kind == ScriptKind.world)
    {
        alias Context = WorldMapContext;
        alias Events = AliasSeq!(CreatureDied, Signal, Asked, InstanceCondition);
        alias Attribute = .world;
    }
    else static if (kind == ScriptKind.spell)
    {
        alias Context = SpellContext;
        alias Events = AliasSeq!(EffectHit, EffectDamage, AuraApplied, AuraTicked,
            // Spell scripts of items, quests and the world:
            CastChecked, CastStarted, AuraHeartbeat, AuraEnded, AuraTickEnded, TargetChecked,
            // Class spells:
            SpellCast, SpellLanded,
            AuraStacked, AuraCancelling, AuraProcced, EffectFailed, SummonMade, DestinationChosen,
            SpellFinished, AuraCombatOutput);
        alias Attribute = .spell;
    }
    else static if (kind == ScriptKind.areaTrigger)
    {
        alias Context = AreaTriggerContext;
        alias Events = AliasSeq!(TriggerEntered);
        alias Attribute = .areaTrigger;
    }
    else static if (kind == ScriptKind.event)
    {
        alias Context = EventContext;
        alias Events = AliasSeq!(EventStarted);
        alias Attribute = .scriptedEvent;
    }
    else static if (kind == ScriptKind.instance)
    {
        alias Context = InstanceContext;
        alias Events = AliasSeq!(CreatureLoaded, ObjectLoaded, CreatureDied, Signal, CreatureEngaged, CreatureEvaded,
            EventHappened, Asked, PlayerEntered, ObjectUsedHere, Restored,
            InstanceCondition, PlayerDied, ShipArrived, PlayerEquipped);
        alias Attribute = .instance;
    }
}

/// The most events any kind has.
enum size_t maxEvents = () {
    size_t most;
    static foreach (k; __traits(allMembers, ScriptKind))
        if (KindInfo!(__traits(getMember, ScriptKind, k)).Events.length > most)
            most = KindInfo!(__traits(getMember, ScriptKind, k)).Events.length;
    return most;
}();

// ---------------------------------------------------------------------------
// Handles and pools
// ---------------------------------------------------------------------------

/// A live script: which script, which slot of its pool, and the slot's generation.
struct ScriptHandle
{
    ushort script; /// index in the runtime's table + 1; 0: none
    ushort generation;
    uint slot;

    /// Whether it names a script.
    bool opCast(T : bool)() const pure nothrow @nogc @safe
    {
        return script != 0;
    }
}

/// The states of one script type.
abstract class Pool
{
    /// A slot holding a fresh state; its generation is in `generation`.
    abstract uint acquire(out ushort generation);
    /// The slot is free again; handles to it are stale from now on.
    abstract void release(uint slot, ushort generation);
    /// The state in the slot; null for a stale handle.
    abstract void* at(uint slot, ushort generation);
    /// How many slots are in use.
    abstract @property size_t live() const;
}

/// See `Pool`.
final class TypedPool(S) : Pool
{
    private enum chunkSize = 64;
    private S[][] chunks;
    private ushort[] generations;
    private bool[] used;
    private uint[] free;
    private size_t live_;

    override uint acquire(out ushort generation)
    {
        uint slot;
        if (free.length)
        {
            slot = free[$ - 1];
            free = free[0 .. $ - 1];
            free.assumeSafeAppend();
        }
        else
        {
            slot = cast(uint) generations.length;
            if (slot % chunkSize == 0)
                chunks ~= new S[chunkSize];
            generations ~= 1;
            used ~= false;
        }
        chunks[slot / chunkSize][slot % chunkSize] = S.init;
        used[slot] = true;
        ++live_;
        generation = generations[slot];
        return slot;
    }

    override void release(uint slot, ushort generation)
    {
        if (slot >= used.length || !used[slot] || generations[slot] != generation)
            return;
        used[slot] = false;
        ++generations[slot];
        if (generations[slot] == 0)
            generations[slot] = 1;
        chunks[slot / chunkSize][slot % chunkSize] = S.init; // drops what it referenced
        free ~= slot;
        --live_;
    }

    override void* at(uint slot, ushort generation)
    {
        if (slot >= used.length || !used[slot] || generations[slot] != generation)
            return null;
        return &chunks[slot / chunkSize][slot % chunkSize];
    }

    override @property size_t live() const
    {
        return live_;
    }
}

// ---------------------------------------------------------------------------
// What is generated for each script
// ---------------------------------------------------------------------------

/// A script type as the runtime calls it.
struct ScriptType
{
    ScriptKind kind;
    string name;        /// the `ScriptName` it serves
    string typeName;    /// its struct, for messages
    bool withDatabaseAi; /// `@keepsDatabaseAi`
    Pool function() makePool;
    void*[maxEvents] handlers;                      /// `void function(void*, ref Context, const ref Event)`, by event index
    void function(void* state, void* context, int ms) tick; /// its schedules; null if it has none
    bool function(const(void)* state) busy;         /// whether a schedule has something pending
    ulong function(const(void)* state) questActorPlayer; /// player of an active escort or follower
    void function(const(void)* state, ref ByteWriter w) save;
    bool function(void* state, ref ByteReader r) load;
    ulong function(const(void)* state) progress;    /// a dungeon script's `progressOf`; null for the other kinds
    string[] function(const(void)* state) inspect; /// its fields, a line each (`.debug script`)
}

/**
 * `s`'s fields, a line each, for a game master (`.debug script`): a schedule's pending steps soonest first with
 * their seconds, a `@transient` field marked so, a long value cut short.
 */
string[] inspectFields(S)(const ref S s)
{
    import std.conv : to;
    import std.format : format;
    import dmangos.scripting.state : transient;

    string[] lines;
    static foreach (i, field; S.tupleof)
    {{
        alias T = typeof(field);
        enum name = __traits(identifier, S.tupleof[i]);
        enum mark = hasUDA!(S.tupleof[i], transient) ? " (transient)" : "";
        static if (isInstanceOf!(Schedule, T))
        {
            string steps;
            s.tupleof[i].each((step, due, repeat) {
                steps ~= format!"%s%s in %.1f s%s"(steps.length ? ", " : "", step, due / 1000.0,
                    repeat ? format!" (every %.1f s)"(repeat / 1000.0) : "");
            });
            lines ~= name ~ ": " ~ (steps.length ? steps : "nothing pending");
        }
        else
        {
            string value;
            static if (__traits(compiles, s.tupleof[i].to!string))
                value = s.tupleof[i].to!string;
            else
                value = "(" ~ T.stringof ~ ")";
            if (value.length > 120)
                value = value[0 .. 117] ~ "...";
            lines ~= name ~ mark ~ " = " ~ value;
        }
    }}
    return lines;
}

/// The schedules among `S`'s fields.
private template scheduleFields(S)
{
    enum scheduleFields = () {
        size_t[] found;
        static foreach (i, T; typeof(S.tupleof))
            static if (isInstanceOf!(Schedule, T))
                found ~= i;
        return found;
    }();
}

/// The fields of `S` that tick with the script and are not schedules: components with
/// `tick(ref Context, int ms)` and `busy` (an `Escort`).
/// The fields of `S` that are `Abilities!table` (dmangos.scripting.abilities): a creature script's declared abilities.
private template abilityFields(S, Ctx)
{
    enum abilityFields = () {
        size_t[] found;
        static if (is(Ctx == CreatureContext))
            static foreach (i, T; typeof(S.tupleof))
                static if (isInstanceOf!(Abilities, T))
                    found ~= i;
        return found;
    }();
}

/// The fields of `S` that are `Phases` (dmangos.scripting.phases): run before its abilities.
private template phaseFields(S, Ctx)
{
    enum phaseFields = () {
        size_t[] found;
        static if (is(Ctx == CreatureContext))
            static foreach (i, T; typeof(S.tupleof))
                static if (isInstanceOf!(Phases, T))
                    found ~= i;
        return found;
    }();
}

/// The tags `S` (a module, or a struct) declares: its own `enum Tag`s and those of the structs in it, at any depth
/// (`struct Archaedas { struct Signals { enum Tag wake = ...; } }`).
private immutable(Tag)[] tagsIn(alias S)()
{
    immutable(Tag)[] found;
    static foreach (member; __traits(allMembers, S))
    {{
        static if (__traits(compiles, __traits(getMember, S, member)))
        {
            static if (__traits(compiles, typeof(__traits(getMember, S, member)))
                    && is(typeof(__traits(getMember, S, member)) == Tag)
                    && __traits(compiles, { Tag tag = __traits(getMember, S, member); }))
                found ~= __traits(getMember, S, member);
            else static if (is(__traits(getMember, S, member) == struct))
                found ~= tagsIn!(__traits(getMember, S, member))();
        }
    }}
    return found;
}

/// The name a script's declared numbers' tunables begin with: the first it serves.
private enum abilityKey(S) = () {
    string name;
    static foreach (k; __traits(allMembers, ScriptKind))
        static if (hasUDA!(S, KindInfo!(__traits(getMember, ScriptKind, k)).Attribute))
            if (!name.length)
                name = getUDAs!(S, KindInfo!(__traits(getMember, ScriptKind, k)).Attribute)[0].names[0];
    return name;
}();

/// The fields of `S` that are `Watched!table` (dmangos.scripting.areas): any script with a context that finds players.
private template areaFields(S, Ctx)
{
    enum areaFields = () {
        size_t[] found;
        static foreach (i, T; typeof(S.tupleof))
            static if (isInstanceOf!(Watched, T))
                found ~= i;
        return found;
    }();
}

/// The fields of `S` that are `Sequence!beats` (dmangos.scripting.sequences): a creature script's.
private template sequenceFields(S, Ctx)
{
    enum sequenceFields = () {
        size_t[] found;
        static if (is(Ctx == CreatureContext))
            static foreach (i, T; typeof(S.tupleof))
                static if (isInstanceOf!(Sequence, T))
                    found ~= i;
        return found;
    }();
}

private template tickerFields(S, Ctx)
{
    enum tickerFields = () {
        size_t[] found;
        static foreach (i, T; typeof(S.tupleof))
            static if (!isInstanceOf!(Schedule, T) && is(T == struct)
                && __traits(compiles, (ref T t, ref Ctx c) { t.tick(c, 0); bool b = t.busy; }))
                found ~= i;
        return found;
    }();
}

/// The step enum of schedule type `T`.
private template StepOf(T)
{
    static if (is(T : Schedule!(E, n), E, size_t n))
        alias StepOf = E;
}

/// Compile-time checks of script `S` of `kind`: what is wrong with it, or null.
string problemsOf(S, ScriptKind kind)()
{
    alias Info = KindInfo!kind;
    string problems;
    static if (__traits(hasMember, S, "on"))
        static foreach (handler; __traits(getOverloads, S, "on"))
        {{
            alias P = Parameters!handler;
            bool known;
            static if (P.length == 2 && is(P[0] == Info.Context))
            {
                static if (staticIndexOf!(Unqual!(P[1]), Info.Events) >= 0)
                    known = true;
                static foreach (i; scheduleFields!S)
                    static if (is(Unqual!(P[1]) == StepOf!(typeof(S.tupleof[i]))))
                        known = true;
                static if (phaseFields!(S, Info.Context).length && __traits(hasMember, Unqual!(P[1]), "isPhaseEvent"))
                    known = true;
                static if (areaFields!(S, Info.Context).length && __traits(hasMember, Unqual!(P[1]), "isAreaEvent"))
                    known = true;
            }
            if (!known)
                problems ~= S.stringof ~ ".on" ~ P.stringof ~ ": not an event of a " ~ kind.stringof
                    ~ " script (on(ref " ~ Info.Context.stringof ~ ", const ref Event) or a step of one of its schedules)\n";
        }}
    static foreach (i; scheduleFields!S)
        static if (!__traits(compiles, (ref S s, ref Info.Context c) => s.on(c, StepOf!(typeof(S.tupleof[i])).init)))
            problems ~= S.stringof ~ "." ~ __traits(identifier, S.tupleof[i]) ~ ": no on(ref " ~ Info.Context.stringof
                ~ ", " ~ StepOf!(typeof(S.tupleof[i])).stringof ~ ") for its steps\n";
    return problems;
}

/// The runtime's description of script `S` of `kind`, serving `name`.
ScriptType describe(S, ScriptKind kind)(string name)
{
    alias Info = KindInfo!kind;
    alias Ctx = Info.Context;
    ScriptType t;
    t.kind = kind;
    t.name = name;
    t.typeName = S.stringof;
    t.withDatabaseAi = hasUDA!(S, keepsDatabaseAi);
    t.makePool = () => cast(Pool) new TypedPool!S;
    static foreach (i, E; Info.Events)
        static if (__traits(compiles, (ref S s, ref Ctx c, const ref E e) => s.on(c, e)))
            t.handlers[i] = cast(void*) &dispatchEvent!(S, Ctx, E);
    static if (scheduleFields!S.length || tickerFields!(S, Ctx).length || abilityFields!(S, Ctx).length
        || phaseFields!(S, Ctx).length || areaFields!(S, Ctx).length || sequenceFields!(S, Ctx).length)
    {
        t.tick = &tickSchedules!(S, Ctx);
        t.busy = (const(void)* p) {
            const s = cast(const(S)*) p;
            static foreach (i; scheduleFields!S)
                if (s.tupleof[i].busy)
                    return true;
            static foreach (i; tickerFields!(S, Ctx))
                if (s.tupleof[i].busy)
                    return true;
            static foreach (i; abilityFields!(S, Ctx))
                if (s.tupleof[i].busy)
                    return true;
            static foreach (i; phaseFields!(S, Ctx))
                if (s.tupleof[i].busy)
                    return true;
            static foreach (i; areaFields!(S, Ctx))
                if (s.tupleof[i].busy)
                    return true;
            static foreach (i; sequenceFields!(S, Ctx))
                if (s.tupleof[i].busy)
                    return true;
            return false;
        };
    }
    t.save = (const(void)* p, ref ByteWriter w) => saveScript(*cast(const(S)*) p, w);
    static if (kind == ScriptKind.instance)
        t.progress = (const(void)* p) => progressOf(*cast(const(S)*) p);
    t.load = (void* p, ref ByteReader r) => loadScript(*cast(S*) p, r);
    t.inspect = (const(void)* p) => inspectFields(*cast(const(S)*) p);
    static if (kind == ScriptKind.creature)
    {
        import dmangos.scripting.escort : Escort;
        import dmangos.scripting.follower : Follower;

        static foreach (T; typeof(S.tupleof))
            static if (is(T == Escort) || is(T == Follower))
                t.questActorPlayer = (const(void)* p) {
                    const s = cast(const(S)*) p;
                    static foreach (i, Field; typeof(S.tupleof))
                        static if (is(Field == Escort) || is(Field == Follower))
                            if (s.tupleof[i].active)
                                return s.tupleof[i].player.guid;
                    return 0;
                };
    }
    return t;
}

private void dispatchEvent(S, Ctx, E)(void* state, ref Ctx context, const ref E event)
{
    (cast(S*) state).on(context, event);
}

private void tickSchedules(S, Ctx)(void* state, void* context, int ms)
{
    auto s = cast(S*) state;
    auto c = cast(Ctx*) context;
    static foreach (i; scheduleFields!S)
        s.tupleof[i].advance(ms, (StepOf!(typeof(S.tupleof[i])) step) { s.on(*c, step); });
    static foreach (i; tickerFields!(S, Ctx))
        s.tupleof[i].tick(*c, ms);
    static foreach (i; areaFields!(S, Ctx))
        s.tupleof[i].run(*s, *c, ms, abilityKey!S);
    static foreach (i; phaseFields!(S, Ctx))
        s.tupleof[i].run(*s, *c, ms);
    static foreach (i; abilityFields!(S, Ctx))
        s.tupleof[i].run(*s, *c, ms, abilityKey!S);
    static foreach (i; sequenceFields!(S, Ctx))
        s.tupleof[i].run(*s, *c, ms, abilityKey!S);
}

// ---------------------------------------------------------------------------
// The runtime
// ---------------------------------------------------------------------------

/// Every `(kind, name)` the scripts of `Modules` serve. Only for compile time: `if (__ctfe)` keeps its body, every
/// module's unrolled, out of the program (and from the optimizer).
private string[] servedNames(Modules...)()
{
    string[] all;
    if (__ctfe)
    {
        static foreach (M; Modules)
            static foreach (member; __traits(allMembers, M))
                static if (is(__traits(getMember, M, member) == struct))
                    static foreach (k; __traits(allMembers, ScriptKind))
                        static foreach (uda; getUDAs!(__traits(getMember, M, member),
                                KindInfo!(__traits(getMember, ScriptKind, k)).Attribute))
                            foreach (name; uda.names)
                                all ~= k ~ ":" ~ name;
    }
    return all;
}

private string duplicateOf(string[] names)
{
    foreach (i, a; names)
        foreach (b; names[i + 1 .. $])
            if (a == b)
                return a;
    return null;
}

/// The scripts of a server, their pools, and dispatch.
final class ScriptRuntime
{
    private ScriptType[] types;
    private Pool[] pools;
    private ushort[string][ScriptKind.max + 1] byName;
    private string[uint] spellsById; // `spellIds`: the names of the scripts serving spells by id
    private SpellRule[uint] rules;   // the modules' `spellRules`, by spell
    private QuestRule[] questRules_; // the modules' `questRules`
    private VoiceRule[uint] voices;  // the modules' `voiceRules`, by creature
    private TunableField[] tunables_; // the modules' `@tunables` structs' numbers

    /// The numbers of the modules' `@tunables` structs, by key (`dmangos.scripting.tunables`).
    @property const(TunableField)[] tunableFields() const
    {
        return tunables_;
    }

    /// What the script modules say of quests (`QuestRule`).
    @property const(QuestRule)[] questRules() const
    {
        return questRules_;
    }

    /// What the script modules say of spell `id` (`SpellRule`); nothing (every rule off) if none names it.
    SpellRule rule(uint id) const
    {
        if (const found = id in rules)
            return *found;
        return SpellRule(id);
    }

    /// What creature `entry` says at its pull, its kills and its death; null if no module gives it lines.
    const(VoiceRule)* voice(uint entry) const
    {
        return entry in voices;
    }

    /// Spell `other` is `id` as another difficulty has it: what the modules say of `id`, and the script serving it,
    /// hold for `other` too, unless something names that one itself.
    void alsoServe(uint id, uint other)
    {
        if (other !in rules)
            if (const found = id in rules)
            {
                SpellRule copied = *found;
                copied.spell = other;
                rules[other] = copied;
            }
        if (other !in spellsById)
            if (const name = id in spellsById)
                spellsById[other] = *name;
    }

    /// The name of the spell script serving spell `id` by id (`spellIds`); null if none.
    string spellScriptById(uint id) const
    {
        if (const name = id in spellsById)
            return *name;
        return null;
    }

    /// ditto: every spell served by id, with its script's name.
    @property const(string[uint]) spellsServedById() const
    {
        return spellsById;
    }

    /**
     * The scripts of `Modules`, found and checked at compile time: a name served twice fails the build. Each module
     * is taken by functions of its own: all of them unrolled into one stalled dmd's optimizer on 3.3.5a (no end after 11 minutes).
     */
    static ScriptRuntime of(Modules...)()
    {
        enum duplicate = duplicateOf(servedNames!Modules());
        static assert(duplicate is null, "two scripts serve " ~ duplicate);
        auto runtime = new ScriptRuntime;
        immutable(Tag)[] tags;
        static foreach (M; Modules)
        {
            runtime.addRules!M();
            runtime.addScripts!M();
            runtime.addTunables!M();
            tags ~= tagsIn!M;
        }
        foreach (i, f; runtime.tunables_)
            foreach (g; runtime.tunables_[0 .. i])
                assert(f.key != g.key, "two @tunables give " ~ f.key);
        declareTunables(runtime.tunables_.idup);
        declareTags(tags);
        return runtime;
    }

    /// Module `M`'s rules for its spells, quests and creatures' lines.
    private void addRules(alias M)()
    {
        static if (__traits(hasMember, M, "spellRules"))
            foreach (r; __traits(getMember, M, "spellRules"))
            {
                assert(r.spell !in rules, "two modules give a rule for one spell");
                rules[r.spell] = r;
            }
        static if (__traits(hasMember, M, "questRules"))
            questRules_ ~= __traits(getMember, M, "questRules");
        static if (__traits(hasMember, M, "voiceRules"))
            foreach (r; __traits(getMember, M, "voiceRules"))
            {
                assert(r.creature !in voices, "two modules give one creature its lines");
                voices[r.creature] = r;
            }
    }

    /// Module `M`'s scripts.
    private void addScripts(alias M)()
    {
        static foreach (member; __traits(allMembers, M))
            static if (is(__traits(getMember, M, member) == struct))
                static foreach (k; __traits(allMembers, ScriptKind))
                {{
                    enum kind = __traits(getMember, ScriptKind, k);
                    alias S = __traits(getMember, M, member);
                    static if (hasUDA!(S, KindInfo!kind.Attribute))
                    {
                        enum problems = problemsOf!(S, kind)();
                        static assert(problems.length == 0, problems);
                        static foreach (uda; getUDAs!(S, KindInfo!kind.Attribute))
                            foreach (name; uda.names)
                                add(describe!(S, kind)(name));
                        static if (kind == ScriptKind.spell)
                            static foreach (uda; getUDAs!(S, spellIds))
                                foreach (id; uda.ids)
                                {
                                    assert(id !in spellsById, "two scripts serve a spell by id");
                                    spellsById[id] = getUDAs!(S, .spell)[0].names[0];
                                }
                    }
                }}
    }

    /// The numbers of module `M`'s `@tunables` structs, abilities, areas and sequences.
    private void addTunables(alias M)()
    {
        static foreach (member; __traits(allMembers, M))
            static if (is(__traits(getMember, M, member) == struct))
            {{
                alias S = __traits(getMember, M, member);
                static if (isTunables!S)
                    tunables_ ~= describeTunables!S();
                static foreach (i; abilityFields!(S, CreatureContext))
                    tunables_ ~= abilityTunables!(typeof(S.tupleof[i]).abilityTable)(abilityKey!S);
                static foreach (i; areaFields!(S, void))
                    tunables_ ~= areaTunables!(typeof(S.tupleof[i]).areaTable)(abilityKey!S);
                static foreach (i; sequenceFields!(S, CreatureContext))
                    tunables_ ~= sequenceTunables!(typeof(S.tupleof[i]))(abilityKey!S);
            }}
    }

    /// Adds a script (`of` does; tests may too).
    void add(ScriptType type)
    {
        types ~= type;
        pools ~= type.makePool();
        byName[type.kind][type.name] = cast(ushort) types.length;
    }

    /// The names served for `kind`.
    const(string)[] names(ScriptKind kind) const
    {
        return byName[kind].keys;
    }

    /// Whether a script serves `name` for `kind`.
    bool serves(ScriptKind kind, string name) const
    {
        return (name in byName[kind]) !is null;
    }

    /// Whether the creature script serving `name` lets its creature's database AI run beside it (`@keepsDatabaseAi`).
    bool keepsDatabaseAiOf(string name) const
    {
        const index = byName[ScriptKind.creature].get(name, 0);
        return index && types[index - 1].withDatabaseAi;
    }

    /// A fresh state of the script serving `name` for `kind`; no handle if none does.
    ScriptHandle create(ScriptKind kind, string name)
    {
        if (!name.length)
            return ScriptHandle.init;
        const index = byName[kind].get(name, 0);
        if (index == 0)
            return ScriptHandle.init;
        ScriptHandle h;
        h.script = index;
        h.slot = pools[index - 1].acquire(h.generation);
        return h;
    }

    /// The script's state goes; the handle (and copies of it) are stale from now on.
    void destroy(ref ScriptHandle h)
    {
        if (h)
            pools[h.script - 1].release(h.slot, h.generation);
        h = ScriptHandle.init;
    }

    /// The `ScriptName` of a handle's script; null if none.
    string nameOf(ScriptHandle h) const
    {
        return h ? types[h.script - 1].name : null;
    }

    /// Whether the script handles `E` (a cheap test before building the event).
    bool handles(E)(ScriptHandle h) const
    {
        if (!h)
            return false;
        const t = &types[h.script - 1];
        static foreach (k; __traits(allMembers, ScriptKind))
        {{
            enum index = staticIndexOf!(E, KindInfo!(__traits(getMember, ScriptKind, k)).Events);
            static if (index >= 0)
                if (t.kind == __traits(getMember, ScriptKind, k))
                    return t.handlers[index] !is null;
        }}
        return false;
    }

    /// Tells the script of `event`. Nothing if it does not handle it or the handle is stale. A dungeon's script whose
    /// progress that changed (`progressOf`) is checkpointed, as if it had asked (`InstanceContext.checkpoint`).
    void raise(Ctx, E)(ScriptHandle h, ref Ctx context, const auto ref E event)
    {
        if (!h)
            return;
        const t = &types[h.script - 1];
        static foreach (k; __traits(allMembers, ScriptKind))
        {{
            enum kind = __traits(getMember, ScriptKind, k);
            static if (is(KindInfo!kind.Context == Ctx))
            {
                enum index = staticIndexOf!(E, KindInfo!kind.Events);
                static assert(index >= 0, E.stringof ~ " is not an event of a " ~ kind.stringof ~ " script");
                if (t.kind != kind || t.handlers[index] is null)
                    return;
                auto state = pools[h.script - 1].at(h.slot, h.generation);
                if (state is null)
                    return;
                enum bool checkpoints = kind == ScriptKind.instance;
                static if (checkpoints)
                    const before = t.progress(state);
                (cast(void function(void*, ref Ctx, const ref E)) t.handlers[index])(state, context, event);
                static if (checkpoints)
                    if (t.progress(state) != before)
                        context.checkpoint();
            }
        }}
    }

    /// `ms` of the entity's time pass for the script's schedules.
    void tick(Ctx)(ScriptHandle h, ref Ctx context, int ms)
    {
        if (!h)
            return;
        const t = &types[h.script - 1];
        static foreach (k; __traits(allMembers, ScriptKind))
        {{
            enum kind = __traits(getMember, ScriptKind, k);
            static if (is(KindInfo!kind.Context == Ctx))
            {
                if (t.kind != kind || t.tick is null)
                    return;
                if (auto state = pools[h.script - 1].at(h.slot, h.generation))
                {
                    static if (kind == ScriptKind.instance) // (as `raise`)
                    {
                        const before = t.progress(state);
                        scope (success)
                            if (t.progress(state) != before)
                                context.checkpoint();
                    }
                    t.tick(state, &context, ms);
                }
            }
        }}
    }

    /// Whether the script has steps pending (its entity must tick).
    /// A handle's script, for a game master: its name and struct, then its fields (`inspectFields`); null if none.
    string[] inspect(ScriptHandle h)
    {
        if (!h)
            return null;
        const t = &types[h.script - 1];
        auto state = pools[h.script - 1].at(h.slot, h.generation);
        if (state is null)
            return null;
        return [t.name ~ " (" ~ t.typeName ~ ")"] ~ t.inspect(state);
    }

    bool busy(ScriptHandle h)
    {
        if (!h)
            return false;
        const t = &types[h.script - 1];
        auto state = pools[h.script - 1].at(h.slot, h.generation);
        return state !is null && t.busy !is null && t.busy(state);
    }

    package(dmangos) ulong questActorPlayer(ScriptHandle h)
    {
        if (!h)
            return 0;
        const read = types[h.script - 1].questActorPlayer;
        if (read !is null)
            if (auto state = pools[h.script - 1].at(h.slot, h.generation))
                return read(state);
        return 0;
    }

    /// Writes the script's state (nothing for no script).
    void save(ScriptHandle h, ref ByteWriter w)
    {
        if (auto state = h ? pools[h.script - 1].at(h.slot, h.generation) : null)
            types[h.script - 1].save(state, w);
    }

    /// Reads what `save` wrote into the script; false if it does not fit (its layout changed).
    bool load(ScriptHandle h, ref ByteReader r)
    {
        auto state = h ? pools[h.script - 1].at(h.slot, h.generation) : null;
        return state !is null && types[h.script - 1].load(state, r);
    }

    /// Scripts alive, of every type.
    @property size_t liveScripts() const
    {
        size_t n;
        foreach (p; pools)
            n += p.live;
        return n;
    }
}

unittest
{
    import core.time : seconds;
    import dmangos.scripting.state : transient;

    static struct Boss
    {
        enum Step : ubyte { slam, stomp }
        Schedule!Step steps;
        ubyte phase = 2;
        @transient EntityRef target;
    }

    Boss b;
    b.steps.every(Boss.Step.stomp, 30.seconds);
    b.steps.after(Boss.Step.slam, 9.seconds);
    const lines = inspectFields(b);
    assert(lines.length == 3, "a line a field");
    assert(lines[0] == "steps: slam in 9.0 s, stomp in 30.0 s (every 30.0 s)", lines[0]);
    import std.algorithm.searching : startsWith;

    assert(lines[1] == "phase = 2" && lines[2].startsWith("target (transient) = "), lines[2]);
}
