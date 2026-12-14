/**
 * Isle of Quel'Danas: the Converted Sentry ("Erratic Behavior", 11524, and "Further Conversions", 11525): the
 * sentry a player converts reports, gives the credit and patrols a while.
 *
 * Facts from CMaNGOS-tbc's `isle_of_queldanas.cpp` (its timers and lines), the world DB and 2.4.3's Spell.dbc
 * (Converted Sentry Credit, 45009, is there). Its patrol is its own: points picked within 15 yards of where it came.
 */
module dmangos.content.queldanas;

import dmangos.scripting;
import std.math : cos, sin;

/// The Converted Sentry: 2.5 seconds after it comes, one of its two lines and the credit; it patrols about the spot
/// 7.5 seconds more, and goes.
@creature("npc_converted_sentry")
struct ConvertedSentry
{
    // own timers: its report 2.5 seconds after it came.
    enum Step : ubyte { report }
    Schedule!Step steps;
    Location post;
    bool reported;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.reactState(Reaction.passive); // it heeds nobody coming near
        post = me.location;
        steps.after(Step.report, 2500.msecs);
    }

    void on(ref CreatureContext me, Step step)
    {
        reported = true;
        // "Deployment successful. Trespassers will be neutralized." / "Objective acquired. Initiating security ..."
        me.say(me.random(2) ? -1_000_188 : -1_000_189);
        me.castSelf(45_009); // Converted Sentry Credit
        me.despawn(7500);
        patrol(me);
    }

    void on(ref CreatureContext me, const ref MovementDone e)
    {
        if (reported && e.point == 1)
            patrol(me);
    }

    private void patrol(ref CreatureContext me)
    {
        const angle = me.random(628) / 100.0f, range = me.random(1500) / 100.0f;
        me.moveTo(Location(post.x + range * cos(angle), post.y + range * sin(angle), post.z), 1);
    }
}

unittest
{
    import dmangos.content.testhost : Driven;

    auto sentry = Driven!(dmangos.content.queldanas).make("npc_converted_sentry");
    sentry.raise(Spawned());
    sentry.tick(2500);
    assert(sentry.host.did("say -1000189") && sentry.host.did("cast 45009") && sentry.host.did("despawn"));
}
