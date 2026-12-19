/**
 * Shattrath City's guards of the two orders (ScriptDevAI's `guard_shattrath_aldor` and `guard_shattrath_scryer`): an
 * Aldor Vindicator or a Scryer Arcane Guardian fighting a player banishes the player from the city, and the player,
 * still there when the banishment ends, is exiled: slowed, unseen and sent out of the city by the lower ramp.
 *
 * Facts from CMaNGOS-tbc's `guards.cpp` (the five seconds to the banishment, eight and a half to the exile, nine to
 * the next), the world DB (the banish teleport's place, `spell_target_position` 36643) and 2.4.3's Spell.dbc
 * (36642 the Aldor's banishment, 36671 the Scryers', both seven seconds stunned; 39533 Exile; 36643 the teleport).
 * The Peacekeepers (`guard_shattrath`) are guards as any (`dmangos.content.guards`).
 */
module dmangos.content.shattrath_guards;

import dmangos.scripting;

/// An Aldor Vindicator (`guard_shattrath_aldor`) or a Scryer Arcane Guardian (`guard_shattrath_scryer`): see the
/// module documentation.
@creature("guard_shattrath_aldor", "guard_shattrath_scryer")
struct ShattrathOrderGuard
{
    enum uint aldorVindicator = 18_549, banishedAldor = 36_642, banishedScryer = 36_671;
    enum uint exile = 39_533, banishTeleport = 36_643;

    // own timers: the exile follows its own banishment of one player, and the next banishment waits on it.
    enum Step : ubyte { banish, exile }
    Schedule!Step steps;
    EntityRef banished;

    void on(ref CreatureContext me, const ref Spawned e) { reset(); }
    void on(ref CreatureContext me, const ref Reset e) { reset(); }

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        steps.after(Step.banish, 5.seconds);
    }

    void on(ref CreatureContext me, const ref Died e)
    {
        import dmangos.content.guards : guardDied;

        guardDied(me, e);
    }

    void on(ref CreatureContext me, Step step)
    {
        if (!me.inCombat)
            return reset();
        final switch (step)
        {
        case Step.banish:
            const victim = me.victim;
            const spell = me.entryOf(me.self) == aldorVindicator ? banishedAldor : banishedScryer;
            if (!victim.isPlayer || me.castSpell(spell, victim) != ActionResult.ok)
            {
                steps.after(Step.banish, 1.seconds);
                break;
            }
            banished = victim;
            steps.after(Step.exile, 8500.msecs);
            break;
        case Step.exile:
            me.castAs(banished, exile, banished, triggered: true);
            me.castAs(banished, banishTeleport, banished, triggered: true);
            banished = EntityRef.init;
            steps.after(Step.banish, 9.seconds);
            break;
        }
    }

    private void reset()
    {
        steps.clear();
        banished = EntityRef.init;
    }
}

unittest
{
    import dmangos.content.testhost : Driven;

    auto guard = Driven!(dmangos.content.shattrath_guards).make("guard_shattrath_scryer");
    guard.raise(Spawned());
    guard.host.fighting = true;
    guard.raise(EnteredCombat(guard.host.player));
    guard.run(5000);
    assert(guard.host.did("cast 36671"), "the Scryers' banishment");
    guard.run(8500);
    assert(guard.host.did("cast hero 39533") && guard.host.did("cast hero 36643"), "exiled, sent out of the city");
}
