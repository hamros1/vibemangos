/// The Storm Peaks' quests: the helm shown to the sons of Hodir, the flaming arrows, the frozen bear flanks, the
/// Ocular's end, and Brann Bronzebeard answering.
module dmangos.content.stormpeaks_questspells;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    import dmangos.content.northrend_questcasts : playerBehind;

    /// Mounting Hodir's Helm: the tablets read. (Its only effect is an aura of no kind, which lands on nobody.)
    @spell("spell_wrath_read_pronouncement") @spellIds(56_278)
    struct ReadPronouncement
    {
        void on(ref SpellContext spell, const ref SpellCast e)
        {
            enum uint presenting = 30_906, theHelm = 30_907, helmCredit = 30_210;

            if (!e.caster.isPlayer)
                return;
            spell.whisper(e.caster, presenting, e.caster);
            spell.killCredit(e.caster, helmCredit);
            spell.whisper(e.caster, theHelm, e.caster);
        }
    }

    /// Going Bearback: where a flaming arrow lands, frostworgs and frost giants catch fire, once each.
    @spell("spell_wrath_flaming_arrow_lands") @spellIds(54_798)
    struct FlamingArrowLands
    {
        private enum uint frostworg = 29_358, frostGiant = 29_351, worgCredit = 58_183, giantCredit = 58_184;
        private enum uint ablaze = 54_683, immolation = 54_690;

        void on(ref SpellContext spell, const ref AuraApplied e)
        {
            const credit = e.target.entry == frostworg ? worgCredit : e.target.entry == frostGiant ? giantCredit : 0;
            const player = playerBehind(spell, e.caster);
            if (!credit || !player || spell.hasAura(e.target, ablaze))
                return;
            spell.castSpell(e.target, credit, player);
            spell.castSpell(e.target, immolation, e.target);
            spell.castSpell(e.target, ablaze, e.target);
        }
    }

    private enum uint flankFrozen = 56_569;

    /// Carving a bear's flank: one in five is not frozen through.
    @spell("spell_wrath_carve_bear_flank") @spellIds(56_565)
    struct CarveBearFlank
    {
        void on(ref SpellContext spell, const ref EffectHit e)
        {
            enum uint createFlank = 56_566, oneIn = 5;

            const who = e.target ? e.target : e.caster;
            spell.consume();
            spell.castSpell(who, spell.random(oneIn) == 0 ? createFlank : flankFrozen, who);
        }
    }

    /// ditto: the player is told of the others.
    @spell("spell_wrath_bear_flank_frozen") @spellIds(flankFrozen)
    struct BearFlankFrozen
    {
        void on(ref SpellContext spell, const ref AuraApplied e)
        {
            enum uint frozenSolid = 30_986;

            spell.whisper(e.target, frozenSolid, e.target);
        }
    }

    /// It's All Fun and Games: the Ocular's end counts for every player there.
    @creature("npc_wrath_ocular") @keepsDatabaseAi
    struct Ocular
    {
        void on(ref CreatureContext me, const ref Died e)
        {
            enum uint ocularCredit = 55_289;
            enum float shadowVault = 200;
            EntityRef[40] near;

            foreach (player; near[0 .. me.playersNear(shadowVault, near[])])
                me.castAs(player, ocularCredit, player, triggered: true);
        }
    }

    /// Catching up with Brann: his talk once the translator works, on his gossip's first option.
    @creature("npc_wrath_contacted_brann")
    struct ContactedBrann
    {
        private struct Say { uint afterMs, text, playerCasts; }

        private enum uint menu = 9853, pointing = 25;
        private static immutable Say[9] talk = [
            { 2000, 30_624 }, { 6000, 30_625 }, { 6000, 0, playerScout }, { 6000, 30_626 }, { 7000, 0, playerJournal },
            { 6000, 30_627 }, { 7000, 30_628 }, { 7000, 30_629 }, { 7000, 30_630 }];
        private enum uint farewell = 30_631, lastMs = 7000;

        enum Step : ubyte { speak, point, farewell, credit }
        Schedule!Step schedule;
        private EntityRef caller;
        private ubyte line;

        void on(ref CreatureContext me, const ref GossipSelect e)
        {
            if (e.menu != menu || e.option != 0)
                return;
            me.consume();
            me.closeGossip(e.player);
            if (caller)
                return;
            caller = e.player;
            schedule.after(Step.speak, talk[0].afterMs.msecs);
            schedule.after(Step.point, 5.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.speak:
                const said = talk[line];
                if (said.playerCasts)
                    me.castAs(caller, said.playerCasts, caller, triggered: true);
                else
                    me.sayText(said.text, caller);
                if (++line < talk.length)
                    schedule.after(Step.speak, talk[line].afterMs.msecs);
                else
                    schedule.after(Step.farewell, lastMs.msecs);
                break;
            case Step.point:
                me.emote(pointing);
                break;
            case Step.farewell:
                me.sayText(farewell, caller);
                schedule.after(Step.credit, lastMs.msecs);
                break;
            case Step.credit:
                me.killCredit(caller, me.self.entry);
                caller = EntityRef.init;
                line = 0;
                break;
            }
        }
    }

    private enum uint playerScout = 55_589, playerJournal = 55_590;

    /// ditto: what the player answers him, said as the spell is cast (Brann makes the player cast it).
    @spell("spell_wrath_answer_brann") @spellIds(playerScout, playerJournal)
    struct AnswerBrann
    {
        void on(ref SpellContext spell, const ref SpellCast e)
        {
            enum int noTraceOfThem = 30_622, yourJournal = 30_623;

            if (e.caster.isPlayer)
                spell.say(e.caster, spell.spellId == playerScout ? noTraceOfThem : yourJournal);
        }
    }

    /// Unstable Explosive Detonation: a U.D.E.D. kept too long goes off in its bearer's bags, and is gone.
    @spell("spell_wrath_unstable_explosive_detonation") @spellIds(54_892)
    struct UnstableExplosiveDetonation
    {
        void on(ref SpellContext spell, const ref EffectHit e)
        {
            enum uint explosiveDevice = 40_686, fireDamage = 2701; // (the first effect's, which harms no caster)

            spell.consume();
            if (!e.caster.isPlayer)
                return;
            spell.takeItem(e.caster, explosiveDevice);
            spell.damage(e.caster, fireDamage);
        }
    }
}
