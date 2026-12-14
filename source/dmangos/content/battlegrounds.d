/**
 * The battlegrounds' spirit guides (all versions): the Spirit Heal Channel they hold all the time.
 *
 * Facts from CMaNGOS-tbc's `battlegrounds.cpp` (`npc_spirit_guide`: the channel cast again whenever none is held)
 * and the Spell.dbc of 1.12.1, 2.4.3 and 3.3.5a (Spirit Heal Channel, 22011, in each).
 * Done by the engine, not here: the resurrection every 30 seconds of those waiting at a guide (`Battleground`'s
 * pulse, so the channel's own Spirit Heal does nothing more), the guide's menu (Waiting to Resurrect), a fallen
 * guide's waiting players sent to another graveyard. Not done: the world PvP objects' uses
 * (`go_outdoor_pvp_notify`: the engine's world PvP takes them itself).
 */
module dmangos.content.battlegrounds;

import dmangos.scripting;

/// A battleground's spirit guide: it holds Spirit Heal Channel, taking it up again within a second of losing it.
@creature("npc_spirit_guide")
struct SpiritGuide
{
    enum uint spiritHealChannel = 22_011;
    // own timers: no fight of its own; its channel looked after each second.
    enum Step : ubyte { channel }
    Schedule!Step steps;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.castSelf(spiritHealChannel);
        steps.every(Step.channel, 1.seconds);
    }

    void on(ref CreatureContext me, Step step)
    {
        if (!me.casting)
            me.castSelf(spiritHealChannel);
    }
}

unittest
{
    import dmangos.content.testhost : Driven;

    auto g = Driven!(dmangos.content.battlegrounds).make("npc_spirit_guide");
    g.raise(Spawned());
    assert(g.host.did("cast 22011"), "its channel");
}
