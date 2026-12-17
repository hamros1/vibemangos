/**
 * Volatility, Borrowed Technology and The Solution Solution (Icecrown's Broken Front): an armoured dummy full of oil
 * lures a Frostbrood Skytalon, which carries it off and blows up with it. TrinityCore 3.3.5's order of events.
 */
module dmangos.content.frostbrood_skytalons;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    private enum uint grabDummy = 59_318, explodes = 59_335;

    /// The dummy stands frozen, and calls a wyrm; blown up with it, it counts for whoever set it up.
    @creature("npc_wrath_armored_decoy")
    struct ArmoredDecoy
    {
        private enum uint frozen = 59_292, summonWyrm = 59_303, credit = 59_329;

        bool counted;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.castSelf(frozen, triggered: true);
            me.castSelf(summonWyrm, triggered: true);
        }

        void on(ref CreatureContext me, const ref SpellHit e)
        {
            if (e.spell != explodes || counted || !me.owner)
                return;
            counted = true;
            me.castAs(me.owner, credit, me.owner, triggered: true);
        }
    }

    /// It comes from above and behind.
    @spell("spell_wrath_summon_frost_wyrm") @spellIds(59_303)
    struct SummonFrostWyrm
    {
        void on(ref SpellContext spell, const ref DestinationChosen e)
        {
            enum float above = 20;

            Location at = e.at;
            at.z += above;
            spell.moveDestination(at);
        }
    }

    @creature("npc_wrath_frostbrood_skytalon")
    struct FrostbroodSkytalon
    {
        private enum uint pingBomb = 59_375, burning = 54_690;
        private enum uint atDummy = 1, away = 2;
        private enum float far = 40, high = 40;

        enum Step : ubyte { flyAway }
        // own timers: it fights nobody
        Schedule!Step timers;
        EntityRef dummy;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.flying(on: true);
            dummy = me.owner;
            Location at;
            if (dummy && me.locationOf(dummy, at))
                me.moveNow(at, atDummy);
        }

        void on(ref CreatureContext me, const ref MovementDone e)
        {
            if (e.point != atDummy || !dummy)
                return;
            me.castSpell(grabDummy, dummy, triggered: true);
            if (me.vehicleOf(dummy) != me.self)
                return;
            me.castSelf(pingBomb, triggered: true); // (its bomb goes off six seconds later)
            timers.after(Step.flyAway, 100.msecs);
        }

        void on(ref CreatureContext me, const ref SpellHit e)
        {
            if (e.spell == explodes)
                me.castSelf(burning, triggered: true);
        }

        void on(ref CreatureContext me, Step step)
        {
            import std.math : cos, sin;

            Location at = me.location;
            at.x += far * cos(at.orientation);
            at.y += far * sin(at.orientation);
            at.z += high;
            me.moveNow(at, away);
        }
    }

    /// Grab Fake Soldier: the dummy hangs in its claws.
    @spell("spell_wrath_grab_fake_soldier") @spellIds(grabDummy)
    struct GrabFakeSoldier
    {
        void on(ref SpellContext spell, const ref EffectHit e)
        {
            enum uint rideFrostWyrm = 59_319;

            spell.consume();
            if (e.target.isCreature)
                spell.castSpell(e.target, rideFrostWyrm, e.caster);
        }
    }
}
