/**
 * A script's state written out and read back, by compile-time reflection over its struct: every
 * field but those marked `@transient`, recursively (numbers, enums, booleans, characters, static
 * arrays, structs, strings and arrays of these). The bytes start with a fingerprint of the layout
 * (field names and types, computed at compile time): state written by another layout is refused,
 * and the script starts fresh rather than reading it wrongly.
 *
 * The same bytes carry a creature's script to the node it moves to and a dungeon script into
 * `instance.data`.
 */
module dmangos.scripting.state;

import std.traits : getUDAs, hasUDA, isArray, isSomeString, isStaticArray;

import dmangos.bytes : ByteReader, ByteWriter, isWireScalar;

/// A field that is not saved (a cache, a value rebuilt on load).
enum transient;

/// A saved number the script counts down itself (a timer's milliseconds): its changes are no progress (`progressOf`).
enum clock;

/// Saved state added at the end of an existing script layout; older records use its default.
enum appended;

/// A later append to a layout that has already used `@appended` (version 1).
struct AppendedSince
{
    uint version_;
}

/// The fingerprint of `S`'s saved layout.
enum ulong layoutFingerprint(S) = fnv1a(layoutOf!S);

/**
 * A digest of a script's progress: its saved enums, booleans and whole numbers (a fight's state, the bosses slain, a
 * wave's number), arrays and nested structs of them included. Who is there (`EntityRef`), the engine's own timers
 * (`dmangos.scripting`'s types), fractions and `@clock` numbers are left out: they change all the time. A dungeon
 * script whose progress a handler changed is checkpointed (`ScriptRuntime.raise`).
 */
ulong progressOf(S)(const ref S state)
{
    ulong hash = 0xcbf29ce484222325;
    addProgress(hash, state);
    return hash;
}

/// Writes `state`.
void saveScript(S)(const ref S state, ref ByteWriter w)
{
    w.put(layoutFingerprint!S);
    writeValue(w, state);
}

/// Reads what `saveScript` wrote into `state`; false (and `state` untouched) if the layout differs or the bytes are short.
bool loadScript(S)(ref S state, ref ByteReader r)
{
    try
    {
        const stored = r.read!ulong;
        uint through = uint.max;
        if (!compatibleLayout(stored, layoutFingerprint!S))
            static foreach (version_; 0 .. appendedVersion!S)
                if (compatibleLayout(stored, fnv1a(layoutOf!(S, version_))))
                    through = version_;
        if (through == uint.max && !compatibleLayout(stored, layoutFingerprint!S))
            return false;
        S read;
        readValue(r, read, through);
        state = read;
        return true;
    }
    catch (Exception)
        return false;
}

private:

template fieldVersion(alias field)
{
    static if (hasUDA!(field, AppendedSince))
        enum uint fieldVersion = getUDAs!(field, AppendedSince)[0].version_;
    else
        enum uint fieldVersion = hasUDA!(field, appended) ? 1 : 0;
}

uint appendedVersion(S)()
{
    uint highest = 1; // version 0 also covers older layouts with nested appended fields
    static foreach (i, field; S.tupleof)
        if (fieldVersion!(S.tupleof[i]) > highest)
            highest = fieldVersion!(S.tupleof[i]);
    return highest;
}

bool compatibleLayout(ulong stored, ulong current)
{
    const legacy = legacyDungeonLayout(current);
    return stored == current || (legacy != 0 && stored == legacy);
}

// Dungeon layouts with enums saved by 219ecf7 and the matching enum-aware fingerprints.
// A later change to those enum values also changes the lookup key.
ulong legacyDungeonLayout(ulong current) pure nothrow @nogc @safe
{
    switch (current)
    {
    case 0x485605316b929e94UL: return 0x3def319d8434f6eaUL; // Deadmines
    case 0x21314848b8220200UL: return 0x13647cd038c9c4ccUL; // ShadowfangKeep
    case 0x79ed00fbda77adeeUL: return 0x5254ad1cbcd364e6UL; // Gnomeregan
    case 0xf42962d98d45e308UL: return 0xf58ef804aa79ca29UL; // ScarletMonastery
    case 0x5bb70847c70ef71aUL: return 0x3388fd22daa3a5a8UL; // Uldaman
    case 0x9d03d77813dec195UL: return 0x783120410c6378bfUL; // ZulFarrak
    case 0x54d14e49f617b487UL: return 0x07d8a290ee9f3768UL; // Maraudon
    case 0xea95117c233f15f7UL: return 0x2cd948dcaa3295fdUL; // BlackfathomDeeps
    case 0x16663c1a96892d9bUL: return 0xd55de4fa96ca9c08UL; // SunkenTemple
    case 0xf9ea7af64bb35083UL: return 0x09873c5cccd6d62bUL; // BlackrockDepths
    case 0xbdaf7d3a6da5faf3UL: return 0x6722bd559cf208d5UL; // BlackrockSpire
    case 0x2ff3a5ff97f3461eUL: return 0xfdf53dada7b5b9a0UL; // Stratholme
    case 0x047e72f7bede7dc4UL: return 0xfb153714702be643UL; // Scholomance
    case 0x50a9302ef83caeeaUL: return 0xb5d2ff570b594c8fUL; // DireMaul
    case 0xb67098a4d5e07cbaUL: return 0xb6c36d52991d570eUL; // MoltenCore
    case 0x07790e4e603f7da1UL: return 0xe1b4dffdcd20a6f1UL; // OnyxiasLair
    case 0x83881956a512360fUL: return 0x32570741e17de7e3UL; // ZulGurub
    case 0xa61171b3679a2d60UL: return 0x5c21858c252ae812UL; // BlackwingLair
    case 0xe7bcf2f0f0cfae55UL: return 0xa676c85b7c5997c7UL; // RuinsOfAhnQiraj
    case 0x2b625e18f5cc90f1UL: return 0x1930997e372b81b0UL; // TempleOfAhnQiraj
    case 0xf681f342534aff66UL: return 0x2edbb9bc0f083bfeUL; // Naxxramas
    default: return 0;
    }
}

string layoutOf(T, uint through = uint.max)()
{
    static if (is(T == struct))
    {
        string s = T.stringof ~ "{";
        static foreach (i, field; T.tupleof)
            static if (!hasUDA!(T.tupleof[i], transient) && fieldVersion!(T.tupleof[i]) <= through)
                s ~= __traits(identifier, T.tupleof[i]) ~ ":" ~ layoutOf!(typeof(field), through) ~ ";";
        return s ~ "}";
    }
    else static if (is(T E == enum))
    {
        import std.conv : to;

        string s = T.stringof ~ "(" ~ E.stringof;
        static foreach (name; __traits(allMembers, T))
            s ~= ";" ~ name ~ "=" ~ (cast(E) __traits(getMember, T, name)).to!string;
        return s ~ ")";
    }
    else static if (isStaticArray!T)
        return layoutOf!(typeof(T.init[0]), through) ~ "[" ~ T.length.stringof ~ "]";
    else static if (isArray!T)
        return layoutOf!(typeof(T.init[0]), through) ~ "[]";
    else
        return T.stringof;
}

ulong fnv1a(string text) pure nothrow @nogc @safe
{
    ulong hash = 0xcbf29ce484222325;
    foreach (c; text)
    {
        hash ^= c;
        hash *= 0x100000001b3;
    }
    return hash;
}

/// Whether a `T` holds progress (`progressOf`).
template hasProgress(T)
{
    import std.algorithm.searching : startsWith;
    import std.traits : isFloatingPoint, moduleName;

    static if (is(T == enum))
        enum hasProgress = true;
    else static if (isFloatingPoint!T || isSomeString!T)
        enum hasProgress = false;
    else static if (isWireScalar!T)
        enum hasProgress = true;
    else static if (is(T == struct))
        enum hasProgress = !moduleName!T.startsWith("dmangos.scripting.");
    else static if (isArray!T)
        enum hasProgress = hasProgress!(typeof(T.init[0]));
    else
        enum hasProgress = false;
}

void addProgress(T)(ref ulong hash, const ref T value)
{
    static if (!hasProgress!T)
    {
    }
    else static if (is(T == struct))
    {
        static foreach (i, field; T.tupleof)
            static if (!hasUDA!(T.tupleof[i], transient) && !hasUDA!(T.tupleof[i], clock))
                addProgress(hash, value.tupleof[i]);
    }
    else static if (isArray!T)
    {
        static if (!isStaticArray!T)
            hash = (hash ^ value.length) * 0x100000001b3;
        foreach (ref element; value)
            addProgress(hash, element);
    }
    else
        hash = (hash ^ cast(ulong) value) * 0x100000001b3;
}

void writeValue(T)(ref ByteWriter w, const ref T value)
{
    static if (is(T E == enum))
        w.put(cast(const E) value);
    else static if (isWireScalar!T)
        w.put(value);
    else static if (is(T == struct))
    {
        static foreach (i, field; T.tupleof)
            static if (!hasUDA!(T.tupleof[i], transient))
                writeValue(w, value.tupleof[i]);
    }
    else static if (isStaticArray!T)
    {
        foreach (ref element; value)
            writeValue(w, element);
    }
    else static if (isSomeString!T)
    {
        w.put(cast(uint) value.length);
        w.putBytes(cast(const(ubyte)[]) value);
    }
    else static if (isArray!T)
    {
        w.put(cast(uint) value.length);
        foreach (ref element; value)
            writeValue(w, element);
    }
    else
        static assert(false, "a script's state cannot hold a " ~ T.stringof
            ~ " (hold guids as EntityRef; mark caches @transient)");
}

void readValue(T)(ref ByteReader r, ref T value, uint through = uint.max)
{
    static if (is(T E == enum))
        value = cast(T) r.read!E;
    else static if (isWireScalar!T)
        value = r.read!T;
    else static if (is(T == struct))
    {
        static foreach (i, field; T.tupleof)
            static if (!hasUDA!(T.tupleof[i], transient))
                if (fieldVersion!(T.tupleof[i]) <= through)
                    readValue(r, value.tupleof[i], through);
    }
    else static if (isStaticArray!T)
    {
        foreach (ref element; value)
            readValue(r, element, through);
    }
    else static if (isSomeString!T)
        value = cast(T) r.readString(r.read!uint);
    else static if (isArray!T)
    {
        value.length = r.read!uint;
        foreach (ref element; value)
            readValue(r, element, through);
    }
}

unittest // progress: what a checkpoint is asked for, and what it is not
{
    import core.time : seconds;
    import dmangos.scripting.api : EntityRef;
    import dmangos.scripting.schedule : Schedule;

    enum Fight : ubyte { notStarted, inProgress, done }
    enum Step { wave }
    static struct Rift { ubyte sent; @clock int nextMs; EntityRef keeper; }
    static struct Copy
    {
        Fight[2] fights;
        bool opened;
        Rift[] rifts;
        Schedule!Step steps;
        EntityRef boss;
        EntityRef[] guards;
        float angle = 0;
        @clock int leftMs;
        @transient uint seen;
    }
    Copy c;
    auto was = progressOf(c);
    bool moved()
    {
        const now = progressOf(c);
        scope (exit) was = now;
        return now != was;
    }
    c.steps.after(Step.wave, 5.seconds);
    c.boss = EntityRef(7);
    c.guards ~= EntityRef(8);
    c.angle = 2;
    c.leftMs = 900;
    c.seen = 3;
    assert(!moved(), "who is there, a timer or a cache is no progress");
    c.fights[1] = Fight.inProgress;
    assert(moved());
    c.fights[0] = Fight.inProgress;
    c.fights[1] = Fight.notStarted;
    assert(moved(), "which of two fights counts");
    c.opened = true;
    assert(moved());
    c.rifts ~= Rift(0, 100);
    assert(moved());
    c.rifts[0].nextMs = 50;
    assert(!moved());
    ++c.rifts[0].sent;
    assert(moved());
}

unittest
{
    static struct Encounter
    {
        uint cleared;
        @appended uint phase = 2;
        @AppendedSince(2) uint wave = 1;
    }

    ByteWriter old;
    old.put(fnv1a(layoutOf!(Encounter, 0)));
    old.put(19u);
    auto reader = ByteReader(old.data);
    Encounter state;
    assert(loadScript(state, reader) && state.cleared == 19 && state.phase == 2 && state.wave == 1);

    ByteWriter previous;
    previous.put(fnv1a(layoutOf!(Encounter, 1)));
    previous.put(20u);
    previous.put(3u);
    reader = ByteReader(previous.data);
    assert(loadScript(state, reader) && state.cleared == 20 && state.phase == 3 && state.wave == 1);

    state.phase = 3;
    state.wave = 4;
    ByteWriter current;
    saveScript(state, current);
    reader = ByteReader(current.data);
    Encounter restored;
    assert(loadScript(restored, reader) && restored.cleared == 20 && restored.phase == 3 && restored.wave == 4);
}

unittest
{
    import core.time : seconds;
    import dmangos.scripting.schedule : Schedule;

    enum Phase : ubyte { one, two }
    enum Step { a, b }
    static struct Inner { int x; ulong[2] pair; }
    static struct State
    {
        Phase phase;
        Schedule!Step steps;
        Inner inner;
        string note;
        uint[] list;
        @transient int cache = 7;
    }

    State s;
    s.phase = Phase.two;
    s.steps.every(Step.b, 5.seconds);
    s.inner = Inner(-3, [1, 2]);
    s.note = "hi";
    s.list = [4, 5];
    s.cache = 99;
    ByteWriter w;
    saveScript(s, w);

    State back;
    auto r = ByteReader(w.data);
    assert(loadScript(back, r));
    assert(back.phase == Phase.two && back.steps.remaining(Step.b) == 5000 && back.inner == s.inner);
    assert(back.note == "hi" && back.list == [4, 5] && back.cache == 7, "transient: not saved");

    // Another layout: refused, untouched.
    static struct Other { int phase; }
    Other o;
    o.phase = 1;
    auto r2 = ByteReader(w.data);
    assert(!loadScript(o, r2) && o.phase == 1);
    auto r3 = ByteReader(w.data[0 .. 10]);
    assert(!loadScript(back, r3), "short");
    static assert(layoutFingerprint!State != layoutFingerprint!Other);
}

unittest
{
    static struct Previous
    {
        enum Step : ubyte { intro, outro }
        struct State { Step step; }
    }
    static struct Reordered
    {
        enum Step : ubyte { outro, intro }
        struct State { Step step; }
    }
    ByteWriter w;
    const previous = Previous.State(Previous.Step.intro);
    saveScript(previous, w);
    auto reader = ByteReader(w.data);
    Reordered.State state;
    assert(!loadScript(state, reader));

    import dmangos.content.deadmines : Deadmines;

    ByteWriter current, legacy;
    Deadmines dungeon;
    saveScript(dungeon, current);
    legacy.put(0x3def319d8434f6eaUL);
    legacy.putBytes(current.data[ulong.sizeof .. $]);
    reader = ByteReader(legacy.data);
    assert(loadScript(dungeon, reader));
}

unittest
{
    // Sunken Temple's crash-recovery fields were appended: saves from before them (and the enum-blind
    // saves of 219ecf7 that key off that older layout) still load, with those fields at their defaults.
    import dmangos.content.sunkentemple : SunkenTemple;

    static assert(fnv1a(layoutOf!(SunkenTemple, 0)) == 0x16663c1a96892d9bUL);

    SunkenTemple temple;
    temple.statuesDone = 3;
    temple.statuesCheckpointed = true;
    temple.extinguishedFlames = 5;
    ByteWriter current;
    saveScript(temple, current);
    const body = current.data[ulong.sizeof .. $ - bool.sizeof - ubyte.sizeof];

    foreach (const stored; [0x16663c1a96892d9bUL, 0xd55de4fa96ca9c08UL])
    {
        ByteWriter old;
        old.put(stored);
        old.putBytes(body);
        auto reader = ByteReader(old.data);
        SunkenTemple restored;
        assert(loadScript(restored, reader));
        assert(restored.statuesDone == 3 && !restored.statuesCheckpointed && restored.extinguishedFlames == 0);
    }

    auto reader = ByteReader(current.data);
    SunkenTemple restored;
    assert(loadScript(restored, reader) && restored.statuesCheckpointed && restored.extinguishedFlames == 5);
}

unittest
{
    // The Ruins of Ahn'Qiraj's crash recovery keeps its state transient: lockouts saved before it (and the enum-blind
    // saves of 219ecf7) load as they are.
    import dmangos.content.ruinsofahnqiraj : RuinsOfAhnQiraj;

    static assert(layoutFingerprint!RuinsOfAhnQiraj == 0xe7bcf2f0f0cfae55UL);
    static assert(legacyDungeonLayout(0xe7bcf2f0f0cfae55UL) == 0xa676c85b7c5997c7UL);
}

unittest
{
    // The Temple of Ahn'Qiraj's C'Thun recovery list was appended: lockouts saved before it (and the enum-blind
    // saves of 219ecf7 keyed off that older layout) still load, with no tentacles to restore.
    import dmangos.scripting.api : EncounterState, EntityRef;
    import dmangos.content.templeofahnqiraj : Aq40Encounter, TempleOfAhnQiraj;

    static assert(fnv1a(layoutOf!(TempleOfAhnQiraj, 0)) == 0x2b625e18f5cc90f1UL);
    // The Bug Trio's, the Twins' and Ouro's recovery keeps its state transient: lockouts saved with C'Thun's list
    // load as they are. Yauj's brood of the trio's fight was appended after it (`@AppendedSince(2)`): those saved
    // with C'Thun's list load with no brood to restore.
    static assert(fnv1a(layoutOf!(TempleOfAhnQiraj, 1)) == 0xf0112dfb37a20ee9UL, "C'Thun's layout, as main saved it");
    static assert(layoutFingerprint!TempleOfAhnQiraj == 0x71006dc1fc4a48a7UL);
    static assert(legacyDungeonLayout(0x2b625e18f5cc90f1UL) == 0x1930997e372b81b0UL);

    TempleOfAhnQiraj temple;
    temple.encounters[Aq40Encounter.cthun] = EncounterState.inProgress;
    ByteWriter current;
    saveScript(temple, current);
    const body = current.data[ulong.sizeof .. $ - uint.sizeof]; // without the empty list's length

    foreach (const stored; [0x2b625e18f5cc90f1UL, 0x1930997e372b81b0UL])
    {
        ByteWriter old;
        old.put(stored);
        old.putBytes(body);
        auto reader = ByteReader(old.data);
        TempleOfAhnQiraj restored;
        assert(loadScript(restored, reader));
        assert(restored.encounters[Aq40Encounter.cthun] == EncounterState.inProgress && !restored.cthunAdds.length);
    }

    temple.cthunAdds = [EntityRef(0xF130_003D_8A00_0001UL)];
    ByteWriter withAdds;
    saveScript(temple, withAdds);
    auto reader = ByteReader(withAdds.data);
    TempleOfAhnQiraj restored;
    assert(loadScript(restored, reader) && restored.cthunAdds == temple.cthunAdds);
}

unittest
{
    // Ragnaros', Arlokk's and their adds' crash recovery keeps nothing in the layout (the checkpoint holds them): Molten
    // Core's and Zul'Gurub's lockouts load as before.
    import dmangos.content.moltencore : MoltenCore;
    import dmangos.content.zulgurub : ZulGurub;

    static assert(layoutFingerprint!MoltenCore == 0xb67098a4d5e07cbaUL);
    static assert(layoutFingerprint!ZulGurub == 0x83881956a512360fUL);
}

unittest
{
    // Naxxramas' ice blocks of Sapphiron's fight were appended after Gothik's adds: lockouts saved before Gothik's
    // list (and the enum-blind saves of 219ecf7 keyed off that layout), and those saved with it, still load, with no
    // blocks to restore.
    import dmangos.clientversion : isWotlk;
    import dmangos.scripting.api : EncounterState, EntityRef;
    import dmangos.content.naxxramas : Naxxramas, NaxxEncounter;

    static assert(fnv1a(layoutOf!(Naxxramas, 0)) == 0xf681f342534aff66UL);
    static assert(legacyDungeonLayout(0xf681f342534aff66UL) == 0x2edbb9bc0f083bfeUL);
    static assert(fnv1a(layoutOf!(Naxxramas, 1)) == 0x5506193a617504baUL, "Gothik's layout, as main saved it");
    // (3.3.5a's appends whether the raid fell, for its feats)
    static assert(layoutFingerprint!Naxxramas == (isWotlk ? 0xb107ae39f6a8bdcfUL : 0xfc3a35330ae6391dUL));

    Naxxramas copy;
    copy.encounters[NaxxEncounter.sapphiron] = EncounterState.inProgress;
    copy.encounters[NaxxEncounter.gothik] = EncounterState.done;
    ByteWriter current;
    saveScript(copy, current);
    // without the empty list of blocks (and on 3.3.5a whether the raid fell)
    const body = current.data[ulong.sizeof .. $ - uint.sizeof - (isWotlk ? bool.sizeof : 0)];

    foreach (const stored; [0x5506193a617504baUL, 0xf681f342534aff66UL, 0x2edbb9bc0f083bfeUL])
    {
        ByteWriter old;
        old.put(stored);
        // Before Gothik's list the layout ended with the schedule: no empty list of his adds either.
        old.putBytes(stored == 0x5506193a617504baUL ? body : body[0 .. $ - uint.sizeof]);
        auto reader = ByteReader(old.data);
        Naxxramas restored;
        assert(loadScript(restored, reader), "an earlier Naxxramas lockout no longer loads");
        assert(restored.encounters[NaxxEncounter.sapphiron] == EncounterState.inProgress
            && restored.encounters[NaxxEncounter.gothik] == EncounterState.done && !restored.iceBlocks.length);
    }

    copy.iceBlocks = [EntityRef(0xF110_02C3_1F00_0201UL)];
    ByteWriter withBlocks;
    saveScript(copy, withBlocks);
    auto reader = ByteReader(withBlocks.data);
    Naxxramas restored;
    assert(loadScript(restored, reader) && restored.iceBlocks == copy.iceBlocks);
}

unittest
{
    // Stratholme's crash-recovery fields were appended: lockouts saved before them (and the enum-blind saves of
    // 219ecf7 keyed off that older layout) still load, with Timmy and the Postmaster alive and nowhere to call him.
    import dmangos.scripting.api : Location;
    import dmangos.content.stratholme : Fight, Stratholme;

    static assert(fnv1a(layoutOf!(Stratholme, 0)) == 0x2ff3a5ff97f3461eUL);
    static assert(legacyDungeonLayout(0x2ff3a5ff97f3461eUL) == 0xfdf53dada7b5b9a0UL);

    Stratholme city;
    city.slaughter = Fight.done;
    city.timmyCalled = true;
    ByteWriter current;
    saveScript(city, current);
    const body = current.data[ulong.sizeof .. $ - 3 * bool.sizeof - 4 * float.sizeof];

    foreach (const stored; [0x2ff3a5ff97f3461eUL, 0xfdf53dada7b5b9a0UL])
    {
        ByteWriter old;
        old.put(stored);
        old.putBytes(body);
        auto reader = ByteReader(old.data);
        Stratholme restored;
        assert(loadScript(restored, reader), "an earlier Stratholme lockout no longer loads");
        assert(restored.slaughter == Fight.done && restored.timmyCalled && !restored.timmyDead
            && restored.malownPlace == Location.init && !restored.guardsOut);
    }

    city.timmyDead = true;
    city.malownPlace = Location(3700, -3300, 130);
    ByteWriter withFields;
    saveScript(city, withFields);
    auto reader = ByteReader(withFields.data);
    Stratholme restored;
    assert(loadScript(restored, reader) && restored.timmyDead && restored.malownPlace == city.malownPlace);
}

unittest
{
    // Zul'Farrak's siege of the pyramid kept in the checkpoint was appended: lockouts saved before it (and the
    // enum-blind saves of 219ecf7 keyed off that older layout) still load, the siege not kept.
    import dmangos.content.zulfarrak : Fight, ZulFarrak;

    static assert(fnv1a(layoutOf!(ZulFarrak, 0)) == 0x9d03d77813dec195UL);
    static assert(legacyDungeonLayout(0x9d03d77813dec195UL) == 0x783120410c6378bfUL);

    ZulFarrak copy;
    copy.pyramid = Fight.inProgress;
    copy.pyramidKept = true;
    ByteWriter current;
    saveScript(copy, current);
    const body = current.data[ulong.sizeof .. $ - bool.sizeof];

    foreach (const stored; [0x9d03d77813dec195UL, 0x783120410c6378bfUL])
    {
        ByteWriter old;
        old.put(stored);
        old.putBytes(body);
        auto reader = ByteReader(old.data);
        ZulFarrak restored;
        assert(loadScript(restored, reader), "an earlier Zul'Farrak lockout no longer loads");
        assert(restored.pyramid == Fight.inProgress && !restored.pyramidKept);
    }

    auto reader = ByteReader(current.data);
    ZulFarrak restored;
    assert(loadScript(restored, reader) && restored.pyramidKept);
}
