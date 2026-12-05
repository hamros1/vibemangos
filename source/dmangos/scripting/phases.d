/**
 * A creature script's phases (docs/SCRIPTING.md, "Phases"): an enum of them, a field `Phases!(Phase, moves)` that
 * holds the one it is in and how long, and the moves between them, declared (after a time in a phase, or when a
 * condition holds, as abilities' `When`) or made by the script (`go`). Each move raises `Left!(from)` and
 * `Entered!(to)` on the script, where it handles them:
 *
 * ---
 * enum Phase : ubyte { ground, air }
 * static immutable Move!Phase[] moves = [
 *     { from: Phase.ground, to: Phase.air, when: healthBelow(50) },
 *     { from: Phase.air, to: Phase.ground, after: 45_000 },
 * ];
 * Phases!(Phase, moves) phase;
 * void on(ref CreatureContext me, Entered!(Phase.air) e) { ... }
 * void on(ref CreatureContext me, Left!(Phase.air) e) { ... }
 * ---
 *
 * Declared moves are made only in a fight. The first member of the enum is where it starts. When a fight ends (a wipe, or the creature's death) it goes back
 * there through `Left`, so a phase's clean-up is not skipped; `wipeResets` false keeps the phase (a script that
 * moves through phases out of combat, and resets them itself). A creature that comes back after a crash starts
 * afresh, as its script does, in the first phase.
 *
 * An ability (`dmangos.scripting.abilities`) may name its phases (`phases: inPhases(Phase.ground)`): outside them
 * its timer stands still, and on entering one of them from elsewhere it starts again at its `first`.
 */
module dmangos.scripting.phases;

import dmangos.scripting.abilities : When, Who, holds;
import dmangos.scripting.api : CreatureContext, EntityRef;

/// Raised on a script when it enters phase `phase`.
struct Entered(alias phase)
{
    enum isPhaseEvent = true;
}

/// Raised on a script when it leaves phase `phase`.
struct Left(alias phase)
{
    enum isPhaseEvent = true;
}

/// A move between phases, made when its creature has been `after` milliseconds in `from` (0: no time), or when
/// `when` holds (`Who.always`: no condition); one of them must be given.
struct Move(P)
{
    P from, to;
    uint after;
    When when;
}

/// The phases of an ability (its `phases`).
ubyte[] inPhases(P)(P[] phases...) pure nothrow @safe
{
    ubyte[] all;
    foreach (p; phases)
        all ~= cast(ubyte) p;
    return all;
}

/// No moves declared: the script makes them all (`go`).
template noMoves(P)
{
    static immutable Move!P[] noMoves = [];
}

/// The phase of a script, of enum `P`, and the declared `moves` between them.
struct Phases(P, alias moves = noMoves!P, bool wipeResets = true)
{
    static assert(is(P == enum) && P.max <= ubyte.max, "Phases takes an enum of at most 256 phases");
    static foreach (m; moves)
        static assert(m.after || m.when.who != Who.always || m.when.check.length,
            "a move needs a time (after) or a condition (when)");

    enum isPhases = true;
    private P now_ = P.init;
    private uint inPhaseMs;
    private bool fought;

    /// The phase it is in.
    @property P now() const { return now_; }

    /// How long it has been in it, in milliseconds.
    @property uint time() const { return inPhaseMs; }

    /// Whether it is in `p`.
    bool opEquals(P p) const { return now_ == p; }

    /// Whether it must tick: a fight to end (its declared moves are made only in a fight).
    @property bool busy() const { return fought; }

    /// For `.debug script`.
    string toString() const
    {
        import std.conv : to;
        import std.format : format;

        return format!"%s for %.1f s"(now_.to!string, inPhaseMs / 1000.0);
    }

    /// Moves script `s` to phase `to`: `Left!(now)`, then `Entered!(to)`. Moving to the phase it is in does nothing.
    void go(S)(ref S s, ref CreatureContext me, P to)
    {
        if (to == now_)
            return;
        raise!Left(s, me, now_);
        now_ = to;
        inPhaseMs = 0;
        raise!Entered(s, me, to);
    }

    /// `ms` pass for script `s`: a fight's end, and the declared moves.
    void run(S)(ref S s, ref CreatureContext me, int ms)
    {
        inPhaseMs += ms;
        if (!me.inCombat)
        {
            static if (wipeResets)
                if (fought)
                    go(s, me, P.init);
            fought = false;
            return;
        }
        fought = true;
        static foreach (m; moves)
        {{
            if (m.from == now_ && (!m.after || inPhaseMs >= m.after))
            {
                bool met = true;
                static if (m.when.check.length)
                    met = __traits(getMember, s, m.when.check)(me);
                static if (m.when.who != Who.always)
                    met = met && holds(me, m.when, me.victim);
                if (met)
                {
                    go(s, me, m.to);
                    return;
                }
            }
        }}
    }

    private static void raise(alias E, S)(ref S s, ref CreatureContext me, P p)
    {
        import std.traits : EnumMembers;

    found:
        final switch (p)
        {
            static foreach (m; EnumMembers!P)
            {
            case m:
                static if (__traits(compiles, s.on(me, E!m())))
                    s.on(me, E!m());
                break found;
            }
        }
    }
}

unittest
{
    import dmangos.scripting.abilities : healthBelow;

    enum P : ubyte { ground, air }
    static immutable Move!P[] moves = [{ from: P.air, to: P.ground, after: 1000 }];
    Phases!(P, moves) phase;
    assert(phase == P.ground && !phase.busy && phase.toString == "ground for 0.0 s");
    assert(inPhases(P.air, P.ground) == [1, 0]);
}
