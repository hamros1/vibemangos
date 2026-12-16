/// Nesingwary's expedition samples the player's jungle punch.
module dmangos.content.sholazar_taste_test;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    private enum uint tasteTest = 12_645, offer = 51_962;
    private enum Tag served = tag!"sholazar.jungle_punch_served";
    private immutable uint[3] expedition = [27_986, 28_047, 28_568];
    private immutable uint[3][3] opinions = [[28_549, 28_550, 28_551], [28_554, 28_556, 28_557],
        [28_546, 30_307, 28_548]];

    immutable SpellRule[] spellRules = [SpellRule(offer, explicitTargetEffects: 2)];

    @spell("spell_wrath_sholazar_offer_jungle_punch") @spellIds(offer)
    struct OfferJunglePunch
    {
        void on(ref SpellContext spell, const ref EffectHit e)
        {
            if (e.effect == 1 && e.caster.isPlayer)
                foreach (entry; expedition)
                    if (entry == e.target.entry)
                    {
                        spell.consume();
                        spell.signal(e.target, served);
                        return;
                    }
        }
    }

    @creature("npc_wrath_nesingwary_expedition_hunters")
    struct TasteTester
    {
        enum Step : ubyte { comment }
        Schedule!Step sequence;
        EntityRef brewer;
        ubyte taster, line;

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id != served || !e.from.isPlayer || me.questStatus(e.from, tasteTest) != QuestProgress.incomplete)
                return;
            me.killCredit(e.from, me.self.entry);
            if (brewer)
                return;
            foreach (role, entry; expedition)
                if (entry == me.self.entry)
                {
                    taster = cast(ubyte)role;
                    brewer = e.from;
                    line = 0;
                    sequence.after(Step.comment, 3500.msecs);
                    return;
                }
        }

        void on(ref CreatureContext me, Step step)
        {
            me.sayText(opinions[taster][line++], brewer);
            if (line < opinions[taster].length)
                sequence.after(Step.comment, 3.seconds);
            else
                brewer = EntityRef.init;
        }
    }
}
