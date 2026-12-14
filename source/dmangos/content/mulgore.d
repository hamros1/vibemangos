/**
 * Mulgore: Kyle the Frenzied fed his lunch ("Kyle's Gone Missing!", 11129): he sees it, eats it, thanks the player
 * with a dance and is friendly a while.
 *
 * Facts from CMaNGOS-tbc's `mulgore.cpp` (its beats and lines), the world DB and 2.4.3's Spell.dbc (Lunch for Kyle,
 * 42222, places Kyle's Lunch, 186265, which he goes to).
 */
module dmangos.content.mulgore;

import dmangos.scripting;

/**
 * Kyle the Frenzied: a player's Lunch for Kyle cast at him out of a fight, he stops on his round, howls, runs to the
 * lunch, eats it, gives the credit and is Kyle the Friendly; half a minute of his dance, and he is himself again.
 */
@creature("npc_kyle_the_frenzied")
struct KyleTheFrenzied
{
    enum uint lunch = 42_222, lunchObject = 186_265, frenzied = 23_616, friendly = 23_622;
    enum uint emoteSpecial = 393, emoteUseStanding = 69, emoteDanceSpecial = 400;
    // own timers: his five beats, five seconds apart (the dance half a minute), held while he runs to his lunch.
    enum Step : ubyte { toLunch, eat, credit, dance, done }
    Schedule!Step steps;
    EntityRef player;
    bool feeding, running;

    void on(ref CreatureContext me, const ref SpellHit e)
    {
        if (e.spell != lunch || feeding || me.inCombat)
            return;
        feeding = true;
        player = e.caster;
        me.pausePathOf(me.self, paused: true);
        me.say(-1_000_340); // "%s howls in delight at the sight of his lunch!"
        me.emote(emoteSpecial);
        steps.after(Step.toLunch, 5.seconds);
    }

    void on(ref CreatureContext me, const ref MovementDone e)
    {
        if (e.point != 1 || !running)
            return;
        running = false;
        steps.after(Step.eat, 5.seconds);
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.toLunch:
            Location at;
            if (const food = me.objectNearby(lunchObject, 40))
                if (me.locationOf(food, at))
                {
                    running = true;
                    me.moveTo(at, 1, run: true);
                    return;
                }
            steps.after(Step.eat, 5.seconds); // (no lunch found: he eats where he stands)
            break;
        case Step.eat:
            me.say(-1_000_341); // "%s eats his lunch."
            me.emoteState(emoteUseStanding);
            steps.after(Step.credit, 5.seconds);
            break;
        case Step.credit:
            if (player.isPlayer)
                me.killCredit(player, frenzied);
            me.changeEntry(friendly);
            steps.after(Step.dance, 5.seconds);
            break;
        case Step.dance:
            me.say(-1_000_342); // "%s thanks you with a special dance."
            me.emoteState(emoteDanceSpecial);
            steps.after(Step.done, 30.seconds);
            break;
        case Step.done:
            me.emoteState(0);
            me.changeEntry(frenzied);
            feeding = false;
            player = EntityRef.init;
            me.sendHome();
            break;
        }
    }
}

unittest
{
    import dmangos.content.testhost : Driven, creatureRef;

    auto kyle = Driven!(dmangos.content.mulgore).make("npc_kyle_the_frenzied");
    kyle.host.nearby[186_265] = creatureRef(186_265);
    kyle.host.located[creatureRef(186_265).guid] = Location(4, 5, 6);
    kyle.raise(SpellHit(kyle.host.player, 42_222));
    assert(kyle.host.did("say -1000340") && kyle.host.did("emote 393"));
    kyle.tick(5000);
    assert(kyle.host.lastPoint == 1);
    kyle.raise(MovementDone(1));
    kyle.tick(15_000);
    assert(kyle.host.did("say -1000341") && kyle.host.did("credit 23616") && kyle.host.did("entry 23622"));
    kyle.tick(30_000);
    assert(kyle.host.did("say -1000342") && kyle.host.did("entry 23616"));
}
