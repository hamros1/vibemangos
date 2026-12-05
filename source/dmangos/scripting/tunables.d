/**
 * A script's numbers that may change without a rebuild (docs/SCRIPTING.md, "Tunable numbers").
 *
 * A script declares them as a struct marked `@tunables("name")`: each field a number with its default, and with a
 * `@source` saying where the default comes from. The world database's `script_tunable` rows change some of them
 * (key: the struct's name and the field's, `boss_warchief_kargath_bladefist.firstBladeDance`); `tuned!T` gives the
 * struct with those changes. The server gives the rows to `setTunables` at start-up and when they are reloaded.
 *
 * ---
 * @tunables("boss_warchief_kargath_bladefist")
 * struct KargathNumbers
 * {
 *     @source("2008 account; ScriptDev2: 45 s") Duration firstBladeDance = 30.seconds;
 * }
 *
 * steps.after(Step.bladeDance, tuned!KargathNumbers.firstBladeDance);
 * ---
 */
module dmangos.scripting.tunables;

import core.time : Duration;

/// Marks a struct of a script's numbers; `name` begins their keys.
struct tunables
{
    string name;
}

/// Where a number's default comes from.
struct source
{
    string text;
}

/// One number of a `@tunables` struct, as `.tune show` lists it.
struct TunableField
{
    string key;          /// `name.field`
    string type;         /// `Duration`, `int`, `uint`, `float` or `bool`
    string defaultValue; /// written as a value of the table is
    string source;       /// `@source`, or empty
    /// Whether `text` is a value of its type (`script_tunable.value`).
    bool function(string text) @safe parses;
}

private immutable struct Snapshot
{
    ulong generation;
    string[string] values;
}

private __gshared immutable(Snapshot)* current;
private __gshared immutable(TunableField)[] declared; // the script modules' (`ScriptRuntime.of` gives them)

/// The numbers the script modules declare (`ScriptRuntime.of` gives them).
void declareTunables(immutable(TunableField)[] fields) @trusted
{
    declared = fields;
}

/// ditto
immutable(TunableField)[] declaredTunables() @trusted
{
    return declared;
}

/// The value the rows give `key` now, if they give one.
bool tunableText(string key, out string text) @trusted
{
    import core.atomic : atomicLoad;

    auto now = atomicLoad(*cast(shared) &current);
    if (now is null)
        return false;
    if (auto v = key in now.values)
    {
        text = *v;
        return true;
    }
    return false;
}

/// The values the rows give now, by key.
string[string] currentTunables() @trusted
{
    import core.atomic : atomicLoad;

    auto now = atomicLoad(*cast(shared) &current);
    string[string] values;
    if (now !is null)
        foreach (key, value; now.values)
            values[key] = value;
    return values;
}

/**
 * The world database's rows (`script_tunable`) checked against the declared numbers and put in force
 * (`setTunables`); what is wrong with a row left out (no number of its key, a value its type does not read) is
 * returned, one line a row.
 */
string[] applyTunables(string[string] rows) @safe
{
    string[] problems;
    string[string] kept;
    foreach (key, value; rows)
    {
        import std.algorithm.searching : countUntil;

        const all = declaredTunables();
        const at = all.countUntil!(f => f.key == key);
        if (at < 0)
            problems ~= "script_tunable " ~ key ~ ": no script declares it";
        else if (!all[at].parses(value))
            problems ~= "script_tunable " ~ key ~ ": '" ~ value ~ "' is not a " ~ all[at].type;
        else
            kept[key] = value;
    }
    setTunables(kept);
    return problems;
}

/// The numbers the world database changes, by key (`script_tunable`): they replace those `tuned` gives from now on.
void setTunables(string[string] values) @trusted
{
    import core.atomic : atomicLoad, atomicStore;

    auto before = atomicLoad(*cast(shared) &current);
    auto copy = values.dup;
    atomicStore(*cast(shared) &current, cast(shared) new immutable Snapshot(before is null ? 1 : before.generation + 1,
        cast(immutable) copy));
}

/// `T`'s numbers: their defaults, changed by the world database's rows (`setTunables`); a row whose value does not
/// parse leaves its default.
T tuned(T)() @trusted
{
    import core.atomic : atomicLoad;

    static assert(isTunables!T, T.stringof ~ " is not marked @tunables");
    static T cached; // (per thread: rebuilt when the rows change)
    static ulong seen;
    auto now = atomicLoad(*cast(shared) &current);
    const generation = now is null ? 0 : now.generation;
    if (generation == seen && seen != 0)
        return cached;
    T result;
    if (now !is null)
        static foreach (name; __traits(allMembers, T))
            static if (isNumber!(typeof(__traits(getMember, result, name))))
                if (auto text = (nameOf!T ~ "." ~ name) in now.values)
                    parse(*text, __traits(getMember, result, name));
    cached = result;
    seen = generation;
    return result;
}

/// Whether `T` is a `@tunables` struct.
enum isTunables(T) = is(T == struct) && tunablesName!T.length > 0;

private template tunablesName(T)
{
    import std.traits : getUDAs;

    static if (getUDAs!(T, tunables).length == 1)
        enum tunablesName = getUDAs!(T, tunables)[0].name;
    else
        enum tunablesName = "";
}

/// The name a `@tunables` struct's keys begin with.
enum nameOf(T) = tunablesName!T;

private enum isNumber(F) = is(F == Duration) || is(F == int) || is(F == uint) || is(F == float) || is(F == bool);

/// The numbers of `T`, described.
TunableField[] describeTunables(T)()
{
    import std.traits : getUDAs;

    TunableField[] fields;
    T defaults;
    static foreach (name; __traits(allMembers, T))
        static if (isNumber!(typeof(__traits(getMember, defaults, name))))
        {{
            alias F = typeof(__traits(getMember, defaults, name));
            alias sources = getUDAs!(__traits(getMember, T, name), source);
            static if (sources.length)
                enum from = sources[0].text;
            else
                enum from = "";
            static bool check(string text) @safe { F value; return parse(text, value); }
            fields ~= TunableField(nameOf!T ~ "." ~ name, F.stringof, write(__traits(getMember, defaults, name)), from,
                &check);
        }}
    return fields;
}

/**
 * Reads a value as the table holds it into `value`; whether it parsed (else `value` is kept). A duration is a whole
 * number with `ms`, `s` or `min` (`1500ms`, `30s`, `2min`); a `bool` is `true`, `false`, `1` or `0`.
 */
bool parse(F)(string text, ref F value) @safe
{
    import core.time : minutes, msecs, seconds;
    import std.conv : ConvException, to;
    import std.string : endsWith, strip;

    text = text.strip;
    try
    {
        static if (is(F == Duration))
        {
            foreach (unit; ["ms", "min", "s"])
                if (text.endsWith(unit))
                {
                    const n = text[0 .. $ - unit.length].strip.to!long;
                    if (n < 0)
                        return false;
                    value = unit == "ms" ? n.msecs : unit == "s" ? n.seconds : n.minutes;
                    return true;
                }
            return false;
        }
        else static if (is(F == bool))
        {
            if (text != "true" && text != "false" && text != "1" && text != "0")
                return false;
            value = text == "true" || text == "1";
            return true;
        }
        else
        {
            value = text.to!F;
            return true;
        }
    }
    catch (ConvException)
        return false;
}

/// A value as `parse` reads it.
string write(F)(F value) @safe
{
    import std.conv : to;

    static if (is(F == Duration))
    {
        const ms = value.total!"msecs";
        return ms % 60_000 == 0 && ms ? (ms / 60_000).to!string ~ "min"
            : ms % 1000 == 0 ? (ms / 1000).to!string ~ "s" : ms.to!string ~ "ms";
    }
    else
        return value.to!string;
}

unittest
{
    import core.time : msecs, seconds;

    @tunables("boss_test")
    static struct Numbers
    {
        @source("a 2008 account") Duration first = 30.seconds;
        uint enrageAt = 20;
        bool heroicOnly;
        float speed = 1.5f;
    }

    setTunables(null);
    assert(tuned!Numbers.first == 30.seconds && tuned!Numbers.enrageAt == 20);
    setTunables(["boss_test.first": "45s", "boss_test.enrageAt": "25", "boss_test.speed": "fast", "boss_other.first": "1s"]);
    const changed = tuned!Numbers;
    assert(changed.first == 45.seconds && changed.enrageAt == 25, "the rows change them");
    assert(changed.speed == 1.5f, "a value that does not parse keeps the default");
    setTunables(["boss_test.first": "1500ms"]);
    assert(tuned!Numbers.first == 1500.msecs && tuned!Numbers.enrageAt == 20, "a new set replaces the old");
    setTunables(null);

    const fields = describeTunables!Numbers();
    auto before = declaredTunables();
    declareTunables(fields.idup);
    const problems = applyTunables(["boss_test.first": "2min", "boss_test.enrageAt": "soon", "boss_none.x": "1"]);
    assert(problems.length == 2 && currentTunables() == ["boss_test.first": "2min"] && tuned!Numbers.first == 120.seconds);
    declareTunables(before);
    setTunables(null);
    assert(fields.length == 4 && fields[0].key == "boss_test.first" && fields[0].defaultValue == "30s"
        && fields[0].source == "a 2008 account" && fields[0].type == "Duration");
    assert(fields[0].parses("2min") && !fields[0].parses("2 hours") && fields[2].parses("true") && !fields[1].parses("-1"));
}
