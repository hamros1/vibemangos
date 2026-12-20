/**
 * A creature script's abilities declared as data (docs/SCRIPTING.md, "Declared abilities and phases"): each a spell,
 * whom it is cast at, when first and how often, on heroic perhaps another spell or interval, and a condition. The
 * framework runs them: a field `Abilities!table` of the script holds a timer an ability (plain data, saved as the
 * rest of the script's state), and ticks with the script.
 *
 * ---
 * static immutable Ability[] abilities = [
 *     { label: "surge", spell: 34645, aim: Aim.farthest, first: span(4800), every: span(12100, 25500), say: 17499 },
 *     { label: "retaliation", spell: 22857, aim: Aim.self, when: healthBelow(20), every: span(30000) },
 * ];
 * Abilities!abilities casts;
 * ---
 *
 * In combat each ability's timer starts at `first`; when it is due and its `when` holds it is cast at its `aim`, its
 * `say` said, and it is due again after `every` (`heroicEvery` on heroic, where given). A cast refused (out of
 * range, silenced, another under way) is tried again `retryMs` later; one whose `when` does not hold is looked at
 * again then too. Interrupting abilities are tried first, then the others in the table's order. Out of combat the
 * timers stop. The timers keep running while the creature casts, as its database spell list's do.
 *
 * Every interval is a tunable number (`dmangos.scripting.tunables`) without a struct of its own:
 * `<script name>.<label>.first`, `.every`, `.heroicEvery`, written `12s..20s` (or one value).
 *
 * `when` speaks the database spell lists' language (their unit conditions' variables, `UnitTest`): the creature
 * itself, its target, or a count of the enemies it fights; `check` names a member function of the script returning
 * `bool`, for anything else.
 */
module dmangos.scripting.abilities;

import core.time : Duration, msecs;
import dmangos.scripting.api : CreatureContext, EntityRef, Pick, PickFilter, ActionResult;
import dmangos.scripting.tunables : TunableField;

/// An interval: `low` to `high` milliseconds, a random one each time (`high` 0: always `low`).
struct Span
{
    uint low, high;

    /// One of its milliseconds, by `roll` (`random(n)`: 0 .. n - 1).
    uint pick(scope uint delegate(uint) roll) const
    {
        return high > low ? low + roll(high - low + 1) : low;
    }
}

/// ditto
Span span(uint ms) pure nothrow @nogc @safe { return Span(ms, 0); }

/// ditto
Span span(uint low, uint high) pure nothrow @nogc @safe { return Span(low, high); }

/// One test of a unit, as a database spell list's unit condition has: a variable (12 health percent, 13 mana
/// percent, 33 casting, 35 channelling, 37 melee attackers, 39 yards from the creature, 76 an aura of the spell),
/// a comparison (1 =, 2 !=, 3 <, 4 <=, 5 >, 6 >=) and a value.
struct UnitTest
{
    ubyte variable, op;
    int value;
}

/// Whom `When` tests.
enum Who : ubyte
{
    always,  /// nothing: it holds
    self,    /// the creature
    target,  /// the unit the ability is aimed at
    enemies, /// a count of the enemies it fights meeting the test, compared by `countOp` with `count`
}

/// When an ability may be used.
struct When
{
    Who who;
    UnitTest test;
    ubyte countOp;   /// for `Who.enemies`
    uint count;      /// ditto
    bool heroicOnly, normalOnly;
    string check;    /// a member function of the script, `bool name(ref CreatureContext me)`, that must hold too
}

/// Its health below `percent`.
When healthBelow(uint percent) pure nothrow @nogc @safe { return When(Who.self, UnitTest(12, 3, percent)); }
/// Its health above `percent`.
When healthAbove(uint percent) pure nothrow @nogc @safe { return When(Who.self, UnitTest(12, 5, percent)); }
/// At least `n` of its enemies within `yards`.
When enemiesWithin(uint yards, uint n = 1) pure nothrow @nogc @safe
{
    return When(Who.enemies, UnitTest(39, 3, yards), 6, n);
}
/// At least `n` of its enemies farther than `yards`.
When enemiesBeyond(uint yards, uint n = 1) pure nothrow @nogc @safe
{
    return When(Who.enemies, UnitTest(39, 5, yards), 6, n);
}
/// No one attacking it in melee.
When noMeleeAttackers() pure nothrow @nogc @safe { return When(Who.self, UnitTest(37, 1, 0)); }
/// Its target without an aura of `spell` (a debuff not to cast again).
When targetLacks(uint spell) pure nothrow @nogc @safe { return When(Who.target, UnitTest(76, 2, spell)); }
/// On heroic only.
When heroicOnly() pure nothrow @nogc @safe { When w; w.heroicOnly = true; return w; }
/// On normal only.
When normalOnly() pure nothrow @nogc @safe { When w; w.normalOnly = true; return w; }
/// The script's member function `name` holds.
When check(string name) pure nothrow @nogc @safe { When w; w.check = name; return w; }

/// At whom an ability is cast.
enum Aim : ubyte
{
    victim,          /// its current victim
    self,
    random,          /// any enemy
    randomPlayer,    /// any player enemy
    randomNotVictim, /// any enemy but its victim
    nearest,
    farthest,
    secondThreat,    /// the second most hated
    topThreat,       /// the most hated
    randomManaUser,  /// a player with mana but its victim (CMaNGOS's `SELECT_FLAG_POWER_MANA`)
    randomPlayerNotVictim, /// a player but its victim
    randomPlayerBeyondReach, /// a player beyond its melee reach (CMaNGOS's `SELECT_FLAG_NOT_IN_MELEE_RANGE`)
}

/// One ability of a script.
struct Ability
{
    string label;      /// its name in tunable keys and `.debug script`
    uint spell;
    uint heroicSpell;  /// the spell on heroic (0: `spell`)
    Aim aim;
    Span first;        /// from entering combat
    Span every;        /// after each cast (0: once)
    Span heroicEvery;  /// on heroic (0: `every`)
    int say;           /// a broadcast text said with the cast (0: none)
    When when;
    bool triggered;    /// cast at once, ignoring its cast time and cost
    ubyte[] phases;    /// the phases it is used in (`dmangos.scripting.phases.inPhases`; none: all)
    string delays;     /// after its cast, the ability of this label waits at least `delayMs`
    uint delayMs;      /// ditto
    bool interruptsCurrent; /// gives this cast priority and interrupts the creature's current spell
}

/// How long a refused or held ability waits before it is looked at again.
enum uint retryMs = 400;

/// The timers of a script's abilities (`table`): plain data.
struct Abilities(alias table)
{
    static assert(is(typeof(table[0]) : const(Ability)), "Abilities takes a table of Ability");
    alias abilityTable = table; /// (its table, for the registry)

    private int[table.length] due; // ms until each is due
    private bool[table.length] away; // out of its phases: its timer stands still
    private bool running;

    /// Whether it is fighting (its timers running).
    @property bool busy() const { return running; }

    /// The ability of `label` is due in `ms`, back in its phase now (not from its `first` as it comes back): a
    /// phase's own timing (the Lurker's Whirl as he surfaces).
    void reset(string label)(int ms)
    {
        enum i = indexOf!label();
        due[i] = ms;
        away[i] = false;
    }

    /// Each ability's timer for `.debug script`.
    string toString() const
    {
        import std.format : format;

        if (!running)
            return "not fighting";
        string text;
        static foreach (i; 0 .. table.length)
            text ~= format!"%s%s in %.1f s"(i ? ", " : "", table[i].label, due[i] / 1000.0);
        return text;
    }

    /// `ms` pass for script `s`, named `name` (its tunables' keys begin so), of the creature `me`.
    void run(S)(ref S s, ref CreatureContext me, int ms, string name)
    {
        if (!me.inCombat)
        {
            running = false;
            return;
        }
        const heroic = me.heroic;
        const phase = phaseOf(s);
        if (!running)
        {
            running = true;
            static foreach (i; 0 .. table.length)
            {
                due[i] = interval!(i, "first")(me, name, heroic);
                away[i] = !inPhase!i(phase);
            }
            return;
        }
        static foreach (i; 0 .. table.length)
        {{
            const here = inPhase!i(phase);
            if (!here)
                away[i] = true;
            else if (away[i])
            {
                away[i] = false;
                due[i] = interval!(i, "first")(me, name, heroic);
            }
            else
                due[i] -= ms;
        }}
        static foreach (interrupts; [true, false])
            static foreach (i; 0 .. table.length)
                static if (table[i].interruptsCurrent == interrupts)
                    if (!away[i] && due[i] <= 0)
                        due[i] = use!i(s, me, name, heroic);
    }

    /// The phase of script `s` (its `Phases` field's), or -1 if it has none.
    private static int phaseOf(S)(ref S s)
    {
        enum at = () {
            ptrdiff_t found = -1;
            static foreach (i, T; typeof(S.tupleof))
                static if (__traits(hasMember, T, "isPhases"))
                    found = i;
            return found;
        }();
        static if (at >= 0)
            return cast(int) s.tupleof[at].now;
        else
            return -1;
    }

    /// Whether ability `i` is used in `phase`.
    private static bool inPhase(size_t i)(int phase)
    {
        enum a = table[i];
        static if (a.phases.length == 0)
            return true;
        else
        {
            foreach (p; a.phases)
                if (p == phase)
                    return true;
            return false;
        }
    }

    /// The index of the ability labelled `label`.
    private static size_t indexOf(string label)()
    {
        enum at = () {
            foreach (j, b; table)
                if (b.label == label)
                    return j;
            assert(0, "no ability is labelled " ~ label);
        }();
        return at;
    }

    /// Ability `i` is due: used if it may be; what to wait next.
    private int use(size_t i, S)(ref S s, ref CreatureContext me, string name, bool heroic)
    {
        enum a = table[i];
        static if (a.when.heroicOnly)
            if (!heroic)
                return int.max;
        static if (a.when.normalOnly)
            if (heroic)
                return int.max;
        const target = aimAt(me, a.aim);
        if (!target)
            return retryMs;
        static if (a.when.check.length)
            if (!__traits(getMember, s, a.when.check)(me))
                return retryMs;
        if (!holds(me, a.when, target))
            return retryMs;
        static if (a.interruptsCurrent)
            me.interrupt();
        const spell = heroic && a.heroicSpell ? a.heroicSpell : a.spell;
        // At itself: `castSelf` (`castSpell` with no target means its victim).
        const result = a.aim == Aim.self ? me.castSelf(spell, a.triggered) : me.castSpell(spell, target, a.triggered);
        if (result != ActionResult.ok)
            return retryMs;
        if (a.say)
            me.sayText(a.say);
        static if (a.delays.length)
        {
            enum j = indexOf!(a.delays)();
            if (due[j] < cast(int) a.delayMs)
                due[j] = a.delayMs;
        }
        const next = interval!(i, "every")(me, name, heroic);
        return next ? next : int.max;
    }

    /// Ability `i`'s `first` or `every` interval: its tunable's value if the database changes it, else the table's.
    private static int interval(size_t i, string which)(ref CreatureContext me, string name, bool heroic)
    {
        enum a = table[i];
        Span s;
        static if (which == "first")
            s = tunedSpan(name ~ "." ~ a.label ~ ".first", a.first);
        else
            s = heroic && a.heroicEvery.low ? tunedSpan(name ~ "." ~ a.label ~ ".heroicEvery", a.heroicEvery)
                : tunedSpan(name ~ "." ~ a.label ~ ".every", a.every);
        return cast(int) s.pick(n => me.random(n));
    }
}

/// The tunable numbers of the abilities of `table`, of the script named `name`.
TunableField[] abilityTunables(alias table)(string name)
{
    TunableField[] fields;
    static foreach (a; table)
    {
        fields ~= TunableField(name ~ "." ~ a.label ~ ".first", "span", writeSpan(a.first), "", &parsesSpan);
        fields ~= TunableField(name ~ "." ~ a.label ~ ".every", "span", writeSpan(a.every), "", &parsesSpan);
        static if (a.heroicEvery.low)
            fields ~= TunableField(name ~ "." ~ a.label ~ ".heroicEvery", "span", writeSpan(a.heroicEvery), "",
                &parsesSpan);
    }
    return fields;
}

private bool parsesSpan(string text) @safe
{
    Span s;
    return parseSpan(text, s);
}

/// The unit an ability aims at; none if there is none.
EntityRef aimAt(ref CreatureContext me, Aim aim)
{
    final switch (aim)
    {
    case Aim.victim: return me.victim;
    case Aim.self: return me.self;
    case Aim.random: return me.selectTarget(Pick.random);
    case Aim.randomPlayer: return me.selectTarget(Pick.random, PickFilter.player);
    case Aim.randomNotVictim: return me.selectTarget(Pick.random, PickFilter.notVictim);
    case Aim.nearest: return me.selectTarget(Pick.nearest);
    case Aim.farthest: return me.selectTarget(Pick.farthest);
    case Aim.secondThreat: return me.selectTarget(Pick.topThreat, 0, 1);
    case Aim.topThreat: return me.selectTarget(Pick.topThreat);
    case Aim.randomManaUser:
        return me.selectTarget(Pick.random, PickFilter.player | PickFilter.notVictim | PickFilter.manaUser);
    case Aim.randomPlayerNotVictim: return me.selectTarget(Pick.random, PickFilter.player | PickFilter.notVictim);
    case Aim.randomPlayerBeyondReach: return me.selectTarget(Pick.random, PickFilter.player | PickFilter.notInMelee);
    }
}

/// Whether `when`'s unit test holds (heroic, normal and `check` aside).
bool holds(ref CreatureContext me, When when, EntityRef target)
{
    final switch (when.who)
    {
    case Who.always: return true;
    case Who.self: return me.unitTest(me.self, when.test.variable, when.test.op, when.test.value);
    case Who.target: return me.unitTest(target, when.test.variable, when.test.op, when.test.value);
    case Who.enemies:
        const n = me.enemiesMeeting(when.test.variable, when.test.op, when.test.value);
        switch (when.countOp)
        {
        case 1: return n == when.count;
        case 2: return n != when.count;
        case 3: return n < when.count;
        case 4: return n <= when.count;
        case 5: return n > when.count;
        case 6: return n >= when.count;
        default: return true;
        }
    }
}

/// The span the tunable `key` gives (`12s..20s`, `1500ms`), else `given`.
Span tunedSpan(string key, Span given)
{
    import dmangos.scripting.tunables : tunableText;

    string text;
    Span s;
    return tunableText(key, text) && parseSpan(text, s) ? s : given;
}

/// Reads `12s..20s` or `1500ms` (each side as `tunables.parse` reads a duration); whether it parsed.
bool parseSpan(string text, out Span s) @safe
{
    import dmangos.scripting.tunables : parse;
    import std.algorithm.searching : findSplit;

    Duration low, high;
    if (auto parts = text.findSplit(".."))
    {
        if (!parse(parts[0], low) || !parse(parts[2], high) || high < low)
            return false;
        s = Span(cast(uint) low.total!"msecs", cast(uint) high.total!"msecs");
        return true;
    }
    if (!parse(text, low))
        return false;
    s = Span(cast(uint) low.total!"msecs", 0);
    return true;
}

/// A span as `parseSpan` reads it.
string writeSpan(Span s) @safe
{
    import dmangos.scripting.tunables : write;

    return s.high > s.low ? write(s.low.msecs) ~ ".." ~ write(s.high.msecs) : write(s.low.msecs);
}

unittest
{
    Span s;
    assert(parseSpan("12s..20s", s) && s == Span(12_000, 20_000));
    assert(parseSpan("1500ms", s) && s == Span(1500, 0));
    assert(!parseSpan("20s..12s", s) && !parseSpan("soon", s));
    assert(writeSpan(Span(12_000, 20_000)) == "12s..20s" && writeSpan(Span(1500, 0)) == "1500ms");
    assert(Span(5, 0).pick(n => 0) == 5 && Span(5, 9).pick(n => n - 1) == 9);
    assert(healthBelow(20) == When(Who.self, UnitTest(12, 3, 20)));
}
