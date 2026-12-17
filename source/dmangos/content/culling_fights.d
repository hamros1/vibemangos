/// The Culling's four encounters and the Infinite Corruptor.
module dmangos.content.culling_fights;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    import dmangos.content.culling : malganisDeparted, malganisStarted;

    private enum uint ghoul = 27_733, guardian = 32_281;
    private enum uint stealingFlesh = 52_708;

    immutable SpellRule[] spellRules = [SpellRule(52_480, explicitTargetEffects: 0b011),
        SpellRule(60_422, explicitTargetEffects: 1)];

    immutable VoiceRule[] voiceRules = [
        VoiceRule(26_529, aggro: [27_716], kill: [29_943, 29_944, 29_945], death: [29_941]),
        VoiceRule(26_530, aggro: [29_947], kill: [29_948, 29_949, 29_950], death: [29_946]),
        VoiceRule(26_532, aggro: [27_920], kill: [30_454, 30_455, 30_456]),
        VoiceRule(26_533, aggro: [31_344], kill: [31_347, 31_348, 31_349]),
        VoiceRule(32_273, aggro: [32_639], death: [32_642]),
    ];

    @creature("npc_wrath_meathook")
    struct Meathook
    {
        enum Step : ubyte { chains, disease, frenzy }
        Schedule!Step steps;

        void on(ref CreatureContext me, const ref Spawned e) { me.sayText(29_942); } // "New toys!"

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            me.zoneCombat();
            steps.every(Step.chains, 6.seconds, 12.seconds);
            steps.every(Step.disease, 4.seconds, 9.seconds);
            if (me.heroic)
                steps.every(Step.frenzy, 12.seconds, 18.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.chains:
                const target = me.selectTarget(Pick.random, PickFilter.player | PickFilter.notVictim);
                me.castSpell(52_696, target ? target : me.victim);
                break;
            case Step.disease: me.castSelf(52_666); break;
            case Step.frenzy: me.castSelf(58_841); break;
            }
        }

        void on(ref CreatureContext me, const ref Reset e) { steps.clear(); }
    }

    @creature("npc_wrath_salramm_the_fleshcrafter")
    struct Salramm
    {
        enum Step : ubyte { shadow, flesh, curse, raiseGhouls, explodeGhoul }
        Schedule!Step steps;
        EntityRef[] minions;

        /// "You are too late, champion of Lordaeron! The dead shall have their day."
        void on(ref CreatureContext me, const ref Spawned e) { me.sayText(27_717); }

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            me.zoneCombat();
            steps.every(Step.shadow, 2.seconds, 5.seconds);
            steps.every(Step.flesh, 10.seconds, 17.seconds);
            steps.every(Step.raiseGhouls, 14.seconds, 22.seconds);
            if (me.heroic)
                steps.every(Step.curse, 18.seconds, 21.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.shadow: me.castSpell(57_725); break;
            case Step.flesh:
                if (const target = me.selectTarget(Pick.random, PickFilter.player))
                {
                    // "I want a sample...", "Such strength... it must be mine!" and "Your flesh betrays you."
                    me.sayOneOf(29_955, 29_956, 29_957);
                    me.castSpell(stealingFlesh, target);
                }
                break;
            case Step.curse: me.castSpell(58_845); break;
            case Step.raiseGhouls:
                // "Say hello to some friends of mine." and "Come, citizens of Stratholme! Meet your saviors."
                me.sayOneOf(29_951, 29_952);
                foreach (i; 0 .. 2)
                {
                    Location at = me.location;
                    at.x += 3 + 3 * i;
                    if (const actor = me.summon(ghoul, at, 0, me.victim))
                        minions ~= actor;
                }
                steps.after(Step.explodeGhoul, 8.seconds);
                break;
            case Step.explodeGhoul:
                foreach (actor; minions)
                    if (me.alive(actor))
                    {
                        // "BOOM! Hahahahah..." and "Blood... destruction... EXHILARATING!"
                        me.sayOneOf(29_953, 29_954);
                        me.castSpell(52_480, actor, triggered: true);
                        break;
                    }
                break;
            }
        }

        private void dismissGhouls(ref CreatureContext me)
        {
            steps.clear();
            foreach (actor; minions)
                me.despawn(actor);
            minions = null;
        }

        void on(ref CreatureContext me, const ref Reset e) { dismissGhouls(me); }
        void on(ref CreatureContext me, const ref Died e) { dismissGhouls(me); }
    }

    @spell("spell_wrath_culling_steal_flesh")
    struct StealFlesh
    {
        void on(ref SpellContext spell, const ref AuraTicked e)
        {
            if (e.effect == 0)
            {
                spell.castSpell(e.caster, 52_712, e.caster);
                spell.castSpell(e.caster, 52_711, e.target);
            }
        }
    }

    @creature("npc_wrath_chrono_lord_epoch")
    struct Epoch
    {
        enum Step : ubyte { strike, curse, timeWarp, charge, stop }
        Schedule!Step steps;
        EntityRef[5] candidates;
        ubyte remaining;

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            me.zoneCombat();
            steps.every(Step.strike, 4.seconds, 7.seconds);
            steps.every(Step.curse, 9.seconds, 13.seconds);
            steps.every(Step.timeWarp, 17.seconds, 25.seconds);
            if (me.heroic)
                steps.every(Step.stop, 25.seconds, 31.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.strike: me.castSpell(52_771); break;
            case Step.curse:
                if (const target = me.selectTarget(Pick.random, PickFilter.player))
                    me.castSpell(52_772, target);
                break;
            case Step.timeWarp:
                // "Tick tock, tick tock...", "Not quick enough!" and "Let's get this over with."
                me.sayOneOf(30_451, 30_452, 30_453);
                me.castSelf(52_766, triggered: true);
                me.castSelf(52_736, triggered: true);
                remaining = cast(ubyte)me.playersNear(55, candidates[]);
                if (remaining)
                    steps.after(Step.charge, 800.msecs);
                break;
            case Step.charge:
                const index = me.random(remaining);
                const target = candidates[index];
                candidates[index] = candidates[--remaining];
                if (me.alive(target))
                    me.castSpell(52_737, target, triggered: true);
                if (remaining)
                    steps.after(Step.charge, 800.msecs);
                break;
            case Step.stop: me.castSelf(58_848); break;
            }
        }

        void on(ref CreatureContext me, const ref Reset e)
        {
            steps.clear();
            remaining = 0;
        }
    }

    @creature("npc_wrath_mal_ganis")
    struct MalGanis
    {
        enum Step : ubyte { swarm, mindBlast, sleep, touch, exit }
        Schedule!Step steps;
        bool departing;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.deathPrevention(on: true);
            if (!me.askDungeon(malganisStarted))
                me.unitFlags(UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc);
        }

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            me.zoneCombat();
            steps.every(Step.swarm, 6.seconds, 11.seconds);
            steps.every(Step.mindBlast, 9.seconds, 10.seconds);
            steps.every(Step.sleep, 12.seconds, 18.seconds);
            steps.every(Step.touch, 4.seconds, 24.seconds);
        }

        void on(ref CreatureContext me, const ref Damaged e)
        {
            if (departing || e.after > 1 || !me.askDungeon(malganisStarted))
                return;
            departing = true;
            steps.clear();
            me.holdCombat(on: true);
            me.interrupt();
            me.melee(on: false);
            me.combatMovement(on: false);
            me.unitFlags(UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc);
            me.say(28_528);
            steps.after(Step.exit, 6.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.swarm: me.castSpell(52_720); break;
            case Step.mindBlast: me.castSpell(52_722); break;
            case Step.sleep:
                me.sayOneOf(31_345, 31_346); // "Time out." and "You seem tired."
                const target = me.selectTarget(Pick.random, PickFilter.player | PickFilter.notVictim);
                me.castSpell(52_721, target ? target : me.victim);
                break;
            case Step.touch: me.castSelf(52_723); break;
            case Step.exit:
                me.signalDungeon(malganisDeparted);
                me.despawn(1);
                break;
            }
        }

        void on(ref CreatureContext me, const ref Reset e)
        {
            steps.clear();
            departing = false;
        }
    }

    @creature("npc_wrath_infinite_corruptor")
    struct InfiniteCorruptor
    {
        enum Step : ubyte { blight, strike }
        Schedule!Step steps;

        void on(ref CreatureContext me, const ref Spawned e) { corruptGuardian(me); }

        private void corruptGuardian(ref CreatureContext me)
        {
            if (const target = me.creatureNearby(guardian, 45))
            {
                me.castSpell(60_422, target, triggered: true);
                me.castAs(target, 60_451, target, triggered: true);
            }
        }

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            me.interrupt();
            me.zoneCombat();
            steps.every(Step.blight, 7.seconds, 13.seconds);
            steps.every(Step.strike, 4.seconds, 8.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            if (step == Step.strike)
                me.castSpell(60_590);
            else if (const target = me.selectTarget(Pick.random, PickFilter.player))
                me.castSpell(60_588, target);
        }

        void on(ref CreatureContext me, const ref Reset e)
        {
            steps.clear();
            corruptGuardian(me);
        }
    }
}
