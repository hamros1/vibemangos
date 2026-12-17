/**
 * The holidays' lesser spells on 3.3.5a: Hallow's End's tricks and treats, the Brew of the Month Club's brews, the
 * Lunar Festival's blessing, Winter Veil's mistletoe and reindeer; and Ahune's summoning at his Ice Stone.
 *
 * From the client's Spell.dbc: each spell below and what its text says. From TrinityCore 3.3.5: which spell follows
 * which, the chances (a trick or a treat alike, each of six tricks alike, one in three for an upset tummy, one in two
 * for a pink elekk), and Ahune's eleven seconds and his place.
 */
module dmangos.content.holidays_wrath;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    private enum Tag ahuneCalled = tag!"holidays.ahune_called";
    private enum uint ahuneBunny = 25_745;

    /// The Ice Stone disturbed (its menu's script has its reader cast the Summoning Rhyme, 45926): Ahune is called.
    @spell("spell_wrath_ahune_summoning_rhyme") @spellIds(45_926)
    struct AhuneSummoningRhyme
    {
        private enum uint bonfire = 45_930;

        void on(ref SpellContext it, const ref AuraApplied e)
        {
            if (e.effect != 0)
                return;
            EntityRef[1] bunny;
            if (it.creaturesNearby(e.target, ahuneBunny, 200, bunny[]))
                it.signal(bunny[0], ahuneCalled);
        }

        void on(ref SpellContext it, const ref AuraTicked e)
        {
            it.castSpell(e.target, bonfire, e.target);
            it.removeAura(e.target, it.spellId);
        }
    }

    /// Where Ahune rises: he does, eleven seconds after he is called, once at a time, until he is beaten.
    @creature("npc_wrath_ph_ahune_summon_loc_bunny")
    struct AhuneRises
    {
        private enum uint ahune = 25_740, summoningVisual = 45_937, resurfaces = 46_402;
        private static immutable Location place = Location(-99.1021, -233.75261, -1.2229697, 1.567972);
        // own timers: it fights nobody.
        enum Step : ubyte { water, rise }
        Schedule!Step steps;
        bool called, beaten;

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id != ahuneCalled || called || beaten)
                return;
            called = true;
            me.castSelf(summoningVisual, triggered: true);
            steps.after(Step.water, 10.seconds);
            steps.after(Step.rise, 11.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            if (step == Step.water)
                return cast(void) me.castSelf(resurfaces, triggered: true);
            me.removeAura(me.self, summoningVisual);
            called = cast(bool) me.summon(ahune, place);
        }

        void on(ref CreatureContext me, const ref SummonedDied e)
        {
            if (e.summoned.entry != ahune)
                return;
            called = false;
            beaten = beaten || !e.gone;
        }
    }
}
