/// Professor Putricide's lab, three combat phases and heroic experiments.
module dmangos.content.icecrownputricide;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;
import dmangos.scripting.encounter : between, retry;

static if (isWotlk)
{
    import dmangos.content.icecrown : raidMode;
    import dmangos.content.icecrownshadowmourne : creditInfusion, unholyQuest;
    import dmangos.content.icecrownplagueworks : laboratoryOpen, mutationPhase, putricideState;
    import dmangos.content.icecrownputricideadds : adhesive, bloat, bomb, gasCloud, ooze, puddle, vehicleEntries;

    private enum Tag plagueCarrier = tag!"icecrown.unbound_plague_carrier";
    private enum uint experiment = 70_351, createConcoction = 71_621, guzzlePotions = 71_893;
    private enum uint tearGas = 71_617, playerTearGas = 71_615, creatureTearGas = 71_618, mutation = 71_603;
    private enum uint chokingGas = 71_255, malleableGoo = 70_852, berserk = 26_662;
    private enum uint mutatedPlague = 72_451, unboundPlague = 70_911, plagueSickness = 70_953, bounceImmunity = 70_955;
    private enum uint plagueSearcher = 70_917;
    package enum uint oozeVariable = 74_118, gasVariable = 74_119;
    private enum uint[4] unbound = [unboundPlague, 72_854, 72_855, 72_856];
    private enum uint[4] mutated = [mutatedPlague, 72_463, 72_671, 72_672];
    private enum uint[4] mutantDamage = [72_454, 72_464, 72_506, 72_507];
    private enum uint[4] mutantHeal = [72_745, 72_746, 72_747, 72_748];
    private enum uint[4] mutantGrowth = [71_604, 72_673, 72_674, 72_675];
    private enum uint[4] concoction = [createConcoction, 72_850, 72_851, 72_852];
    private enum uint[4] guzzle = [guzzlePotions, 73_120, 73_121, 73_122];
    private immutable Location greenTank = Location(4380.43f, 3206.55f, 389.398f);
    private immutable Location orangeTank = Location(4335.00f, 3206.75f, 389.399f);
    private immutable Location table = Location(4356.60f, 3266.80f, 389.48f, 1.57f);

    immutable SpellRule[] spellRules = [
        SpellRule(mutantDamage[0], harmsFriendsAround: true), SpellRule(mutantDamage[1], harmsFriendsAround: true),
        SpellRule(mutantDamage[2], harmsFriendsAround: true), SpellRule(mutantDamage[3], harmsFriendsAround: true),
        // (`finishTransition` gives him Mutated Strength)
        SpellRule(guzzle[0], pulsesOnCreature: false), SpellRule(guzzle[1], pulsesOnCreature: false),
        SpellRule(guzzle[2], pulsesOnCreature: false), SpellRule(guzzle[3], pulsesOnCreature: false),
    ];

    @creature("npc_wrath_professor_putricide")
    struct Putricide
    {
        enum Phase : ubyte { idle, first, second, third }
        enum Step : ubyte { puddles, experiment, goo, gas, mutated, unbound, pass, drink, resume, berserk }
        Schedule!Step steps;
        Phase phase;
        EntityRef carrier;
        uint plagueSeconds;
        ubyte mode;
        bool greenNext, transitioning;

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            if (!me.askDungeon(laboratoryOpen))
            {
                me.evade();
                return;
            }
            mode = cast(ubyte) me.askDungeon(raidMode);
            phase = Phase.first;
            greenNext = true;
            me.sayText(37_838);
            me.signalDungeon(putricideState, EncounterState.inProgress);
            me.signalDungeon(mutationPhase, 1);
            me.zoneCombat();
            steps.after(Step.puddles, 10.seconds);
            steps.after(Step.experiment, 30.seconds);
            steps.after(Step.berserk, 600.seconds);
            if (mode & 2)
                steps.after(Step.unbound, 20.seconds);
        }

        void on(ref CreatureContext me, const ref Damaged e)
        {
            if (transitioning || phase == Phase.idle)
                return;
            if (phase == Phase.first && e.after <= 80)
                beginTransition(me, Phase.second);
            else if (phase == Phase.second && e.after <= 35)
                beginTransition(me, Phase.third);
        }

        private void beginTransition(ref CreatureContext me, Phase next)
        {
            transitioning = true;
            phase = next;
            me.melee(on: false);
            me.combatMovement(on: false);
            me.interrupt();
            if (phase == Phase.third)
            {
                me.signalDungeon(mutationPhase, 0);
                removeAdds(me, vehicleEntries[]);
                steps.cancel(Step.experiment);
            }
            if (mode & 2)
            {
                if (mode & 1)
                    assignVariables(me);
                release(me, green: true);
                release(me, green: false);
                me.sayText(37_846);
            }
            else
            {
                me.castSelf(tearGas, triggered: true);
                me.castSelf(playerTearGas, triggered: true);
                me.castSelf(creatureTearGas, triggered: true);
            }
            me.moveNow(table, 1);
            steps.after(Step.drink, 7.seconds);
        }

        void on(ref CreatureContext me, const ref MovementDone e)
        {
            if (e.point == 1 && transitioning && steps.pending(Step.drink))
                steps.after(Step.drink, 300.msecs);
        }

        private void finishTransition(ref CreatureContext me)
        {
            transitioning = false;
            me.removeAura(me.self, creatureTearGas);
            EntityRef[25] nearby;
            foreach (player; nearby[0 .. me.playersNear(100, nearby[])])
                me.removeAura(player, playerTearGas);
            if (phase == Phase.third)
            {
                me.castSelf(mutation, triggered: true);
                me.castSelf(mutantGrowth[mode], triggered: true);
                steps.after(Step.mutated, 10.seconds);
            }
            me.melee(on: true);
            me.combatMovement(on: true);
            steps.after(Step.goo, 14.seconds);
            steps.after(Step.gas, 16.seconds);
        }

        void on(ref CreatureContext me, const ref CreatureCastFinished e)
        {
            import std.algorithm.searching : canFind;

            if (transitioning && (concoction[].canFind(e.spell) || guzzle[].canFind(e.spell)))
                steps.after(Step.resume, 2.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            if ((transitioning || me.casting) && step != Step.drink && step != Step.resume && step != Step.pass)
            {
                steps.after(step, retry);
                return;
            }
            final switch (step)
            {
            case Step.puddles:
                throwAtRaid(me, 70_341, 2, ranged: false);
                steps.after(step, 35.seconds);
                break;
            case Step.experiment:
                me.sayText(38_500);
                if (me.castSelf(experiment) != ActionResult.ok)
                {
                    steps.after(step, retry);
                    break;
                }
                release(me, greenNext);
                greenNext = !greenNext;
                steps.after(step, between(me, 35_000, 40_000));
                break;
            case Step.goo:
                me.sayText(38_499);
                throwAtRaid(me, malleableGoo, mode & 1 ? ((mode & 2) ? 3 : 2) : 1, ranged: true);
                steps.after(step, between(me, 24_000, 30_000));
                break;
            case Step.gas:
                gasBombs(me);
                steps.after(step, between(me, 35_000, 40_000));
                break;
            case Step.mutated:
                me.castSpell(mutatedPlague, me.victim, triggered: true);
                steps.after(step, 10.seconds);
                break;
            case Step.unbound:
                plagueSeconds = 60;
                if (auto target = me.selectTarget(Pick.random, PickFilter.player | PickFilter.notVictim))
                    infect(me, target);
                steps.after(step, 90.seconds);
                break;
            case Step.pass: passPlague(me); break;
            case Step.drink:
                me.sayText(phase == Phase.second ? 37_844 : 37_845);
                me.castSelf(phase == Phase.second ? createConcoction : guzzlePotions);
                steps.after(Step.resume, 6.seconds);
                break;
            case Step.resume: finishTransition(me); break;
            case Step.berserk:
                me.sayText(37_842);
                me.castSelf(berserk, triggered: true);
                break;
            }
        }

        private void release(ref CreatureContext me, bool green)
        {
            me.summon(green ? ooze : gasCloud, green ? greenTank : orangeTank);
        }

        private void gasBombs(ref CreatureContext me)
        {
            import std.math : cos, sin;

            me.sayText(38_498);
            me.castSelf(chokingGas, triggered: true);
            const first = me.random(3);
            foreach (i; 0 .. 2)
            {
                auto at = me.location;
                at.orientation += ((first + i) % 3) * 2.0943951f;
                at.x += 3 * cos(at.orientation);
                at.y += 3 * sin(at.orientation);
                me.summon(bomb, at, 25_000);
            }
        }

        private void throwAtRaid(ref CreatureContext me, uint spell, uint count, bool ranged)
        {
            EntityRef[25] nearby, eligible;
            size_t pool;
            foreach (player; nearby[0 .. me.playersNear(100, nearby[])])
                if (player != me.victim && (!ranged || !me.inMeleeReach(player)))
                    eligible[pool++] = player;
            if (!pool && me.victim)
                eligible[pool++] = me.victim;
            while (count-- && pool)
            {
                const index = me.random(cast(uint) pool);
                me.castSpell(spell, eligible[index], triggered: true);
                eligible[index] = eligible[--pool];
            }
        }

        private void assignVariables(ref CreatureContext me)
        {
            EntityRef[25] players;
            auto raid = players[0 .. me.playersNear(100, players[])];
            for (size_t left = raid.length; left > 1; --left)
            {
                import std.algorithm.mutation : swap;

                swap(raid[left - 1], raid[me.random(cast(uint) left)]);
            }
            foreach (i, player; raid)
                if (player != me.victim)
                    me.castAs(player, i & 1 ? oozeVariable : gasVariable, player, triggered: true);
        }

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id != plagueCarrier || phase == Phase.idle)
                return;
            carrier = EntityRef(cast(uint) e.value);
            if (!steps.pending(Step.pass))
                steps.every(Step.pass, 1.seconds);
        }

        private void passPlague(ref CreatureContext me)
        {
            if (!carrier || !plagueSeconds || !me.hasAura(carrier, unbound[mode]))
            {
                steps.cancel(Step.pass);
                carrier = EntityRef.init;
                return;
            }
            if (!--plagueSeconds)
            {
                me.removeAura(carrier, unbound[mode]);
                return;
            }
            Location origin;
            if (!me.locationOf(carrier, origin))
                return;
            EntityRef[25] nearby;
            foreach (player; nearby[0 .. me.playersNear(105, nearby[])])
            {
                Location at;
                if (player == carrier || player == me.victim || me.hasAura(player, bounceImmunity)
                    || !me.locationOf(player, at) || at.distanceSq(origin) > 9)
                    continue;
                const former = carrier;
                if (infect(me, player))
                {
                    me.removeAura(former, unbound[mode]);
                    me.castAs(former, plagueSickness, former, triggered: true);
                    me.castAs(former, bounceImmunity, former, triggered: true);
                    carrier = player;
                }
                return;
            }
        }

        private bool infect(ref CreatureContext me, EntityRef target)
        {
            me.castSpell(plagueSearcher, target, triggered: true);
            me.castSelf(unboundPlague, triggered: true);
            me.removeAura(target, plagueSearcher);
            return me.hasAura(target, unbound[mode]);
        }

        private void cleanUp(ref CreatureContext me)
        {
            phase = Phase.idle;
            transitioning = false;
            carrier = EntityRef.init;
            steps.clear();
            me.removeAura(me.self, mutation);
            me.removeAura(me.self, 72_461);
            me.removeAura(me.self, mutantGrowth[mode]);
            me.removeAura(me.self, berserk);
            me.melee(on: true);
            me.combatMovement(on: true);
            me.signalDungeon(mutationPhase, 0);
            removeAdds(me, [puddle, ooze, gasCloud, bomb] ~ vehicleEntries[]);
            EntityRef[25] nearby;
            foreach (player; nearby[0 .. me.playersNear(105, nearby[])])
                foreach (debuff; [unbound[mode], mutated[mode], playerTearGas, oozeVariable, gasVariable,
                    bloat[mode], adhesive[mode], plagueSickness, bounceImmunity])
                    me.removeAura(player, debuff);
        }

        private static void removeAdds(ref CreatureContext me, const(uint)[] entries)
        {
            EntityRef[25] nearby;
            foreach (entry; entries)
                foreach (add; nearby[0 .. me.creaturesNearby(entry, 105, nearby[])])
                    me.despawn(add);
        }

        void on(ref CreatureContext me, const ref Reset e)
        {
            cleanUp(me);
            me.signalDungeon(putricideState, EncounterState.failed);
        }

        void on(ref CreatureContext me, const ref Died e)
        {
            cleanUp(me);
            creditInfusion(me, unholyQuest);
            me.sayText(37_841);
            me.signalDungeon(putricideState, EncounterState.done);
        }

        void on(ref CreatureContext me, const ref KilledUnit e)
        {
            if (e.victim.isPlayer)
                me.sayText(me.random(2) ? 37_839 : 38_545);
        }
    }

    @spell("spell_icecrown_unbound_plague")
    @spellIds(unbound[0], unbound[1], unbound[2], unbound[3])
    struct UnboundPlague
    {
        void on(ref SpellContext s, const ref TargetChecked e)
        {
            if (!e.target.isPlayer || e.target == s.victimOf(e.caster) || !s.hasAura(e.target, plagueSearcher)
                || s.hasAura(e.target, bounceImmunity))
                s.exclude();
            else
                s.keepAtMost(1);
        }

        void on(ref SpellContext s, const ref AuraApplied e)
        {
            if (e.caster.entry == 36_678 && e.target.isPlayer && e.effect == 0)
                s.signal(e.caster, plagueCarrier, cast(int) e.target.guid);
        }

        void on(ref SpellContext s, const ref AuraTicked e)
        {
            const growth = (4 + (e.tick < 20 ? e.tick : 20));
            s.setAmount(e.amount * cast(int)(growth * growth) / 16);
        }
    }

    @spell("spell_icecrown_mutated_plague")
    @spellIds(mutated[0], mutated[1], mutated[2], mutated[3])
    struct MutatedPlague
    {
        private enum int[4] baseDamage = [75, 120, 75, 250], healPerStack = [300_000, 1_700_000, 500_000, 2_100_000];

        void on(ref SpellContext s, const ref AuraApplied e)
        {
            if (e.effect == 0)
                s.setAuraValue(e.target, s.spellId, 1);
        }

        void on(ref SpellContext s, const ref AuraStacked e)
        {
            s.setAuraValue(e.target, s.spellId, cast(int) e.stacks);
        }

        void on(ref SpellContext s, const ref AuraTicked e)
        {
            import std.algorithm.comparison : min;

            if (e.effect != 0 || !e.target.isPlayer)
                return;
            foreach (i, spell; mutated)
                if (spell == s.spellId)
                {
                    const count = min(s.auraStacks(e.target, spell), 7u);
                    const factor = (i & 1 ? 3 : 2) ^^ count;
                    s.castCustom(e.target, mutantDamage[i], e.target, [baseDamage[i] * factor * 3 / 2, 0, 0]);
                    return;
                }
        }

        void on(ref SpellContext s, const ref AuraEnded e)
        {
            if (e.effect != 0 || e.value <= 0 || !s.health(e.caster))
                return;
            foreach (i, spell; mutated)
                if (spell == s.spellId)
                {
                    s.castCustom(e.caster, mutantHeal[i], e.caster, [healPerStack[i] * e.value, 0, 0]);
                    return;
                }
        }
    }
}
