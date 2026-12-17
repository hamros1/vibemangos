/// Jedoga's sacrifice and the five personal copies of Volazj's Insanity.
module dmangos.content.ahnkahet_phases;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    import dmangos.content.northrend_feats : featHolds, featLost, timeFeat;
    import dmangos.content.ahnkahet : visage, firstPhaseSpell, setVisagePhase, cloneClass;

    private enum uint initiate = 30_114, volunteer = 30_385;
    private enum uint immune = UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc | UnitFlag.uninteractible;
    private immutable Location podium = Location(371.63, -704.48, -16.18, 5.42);
    private immutable Location raised = Location(371.63, -704.42, -6.71, 5.42);
    private immutable Location altar = Location(376.54, -707.36, -16.14, 2.43);
    private immutable Location[3] volunteers = [Location(365.95, -719.12, -16.18, 0.9),
        Location(389.86, -710.70, -16.18, 2.6), Location(381.71, -730.07, -16.00, 1.8)];

    immutable VoiceRule[] voiceRules = [
        VoiceRule(29_310, aggro: [30_789], kill: [31_702, 31_703, 31_704], death: [31_705]), // Jedoga Shadowseeker
        VoiceRule(29_311, aggro: [32_596], kill: [32_598, 32_599, 32_600], death: [32_601, 32_602], // Herald Volazj
            meanings: [[32_596, 32_597], [32_598, 32_605], [32_599, 32_606], [32_600, 32_607], [32_601, 32_608],
                [32_602, 32_609]]),
    ];

    @creature("npc_wrath_jedoga_shadowseeker")
    struct Jedoga
    {
        enum uint volunteerWork = 7359; // the criterion: no volunteer killed
        enum Step : ubyte { lightning, cyclone, thunder, choose, land, preach }
        Schedule!Step steps;
        EntityRef[6] congregation;
        EntityRef chosen;
        bool airborne, performed, ready;
        ubyte standing;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            assemble(me);
        }

        private void assemble(ref CreatureContext me)
        {
            me.flying(on: true);
            me.reactState(Reaction.passive);
            me.unitFlags(immune);
            me.castSelf(56_327, triggered: true);
            foreach (i, ref member; congregation)
            {
                Location at = podium;
                at.x += (i < 3 ? 1 : -1) * (8 + 4 * cast(int)(i % 3));
                at.y += 6 * (cast(int)(i % 3) - 1);
                member = me.summon(initiate, at, 0);
                if (member)
                    ++standing;
            }
            if (!standing)
                steps.after(Step.land, 500.msecs);
            steps.every(Step.preach, 2.seconds, 120.seconds);
        }

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            steps.cancel(Step.preach);
            me.zoneCombat();
            me.signalDungeon(featHolds, volunteerWork);
            combat();
        }

        private void combat()
        {
            steps.every(Step.lightning, 4.seconds, 7.seconds);
            steps.every(Step.cyclone, 8.seconds, 14.seconds);
            steps.every(Step.thunder, 13.seconds, 18.seconds);
        }

        void on(ref CreatureContext me, const ref Damaged e)
        {
            if (performed || !e.after || !e.crossed(50))
                return;
            performed = airborne = true;
            steps.clear();
            me.unitFlags(immune);
            me.holdCombat(on: true);
            me.interrupt();
            me.melee(on: false);
            me.combatMovement(on: false);
            me.flying(on: true);
            me.moveNow(raised, 2);
            steps.after(Step.choose, 3.seconds);
        }

        private void choose(ref CreatureContext me)
        {
            chosen = me.summon(volunteer, volunteers[me.random(cast(uint)volunteers.length)], 16_000);
            me.sayOneOf(30_862, 31_699);
            if (chosen)
            {
                me.sayAs(chosen, 31_179); // "I have been chosen!"
                me.moveCreature(chosen, altar, 1);
            }
            steps.after(Step.land, chosen ? 14.seconds : 1.seconds);
        }

        void on(ref CreatureContext me, const ref SummonedArrived e)
        {
            if (!airborne || !chosen || e.summoned != chosen || e.point != 1)
                return;
            me.sayAs(chosen, 30_863); // "I give myself to the master!"
            me.sayOneOf(31_700, 31_701);
            me.castAs(chosen, 56_133, chosen, triggered: true);
            me.castSelf(56_150, triggered: true);
            const spent = chosen;
            chosen = EntityRef.init;
            me.despawn(spent, 500);
            steps.after(Step.land, 1.seconds);
        }

        void on(ref CreatureContext me, const ref SummonedDied e)
        {
            if (chosen && chosen == e.summoned)
            {
                if (!e.gone)
                    me.signalDungeon(featLost, volunteerWork);
                chosen = EntityRef.init;
                steps.after(Step.land, 1.seconds);
                return;
            }
            foreach (ref worshipper; congregation)
                if (worshipper && worshipper == e.summoned)
                {
                    worshipper = EntityRef.init;
                    if (standing && !--standing)
                        steps.after(Step.land, 750.msecs);
                    break;
                }
        }

        void on(ref CreatureContext me, const ref MovementDone e)
        {
            if (e.point != 1)
                return;
            ready = true;
            airborne = false;
            me.flying(on: false);
            me.holdCombat(on: false);
            me.unitFlags(immune, set: false);
            me.melee(on: true);
            me.combatMovement(on: true);
            me.reactState(Reaction.aggressive);
            if (me.inCombat)
                combat();
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.lightning:
                if (const target = me.selectTarget(Pick.random, PickFilter.player))
                    me.castSpell(56_891, target);
                break;
            case Step.cyclone: me.castSelf(56_855); break;
            case Step.thunder:
                if (const target = me.selectTarget(Pick.random, PickFilter.player))
                    me.castSpell(56_926, target);
                break;
            case Step.choose: choose(me); break;
            case Step.preach: // to her congregation, in the hearing of those who come for her
                EntityRef[1] listener;
                if (!me.inCombat && standing && me.playersNear(70, listener[]))
                    me.sayOneOf(31_706, 31_707, 31_708, 31_709, 31_710);
                break;
            case Step.land:
                me.removeAura(me.self, 56_327);
                me.castSelf(56_157, triggered: true);
                me.moveNow(podium, 1);
                break;
            }
        }

        void on(ref CreatureContext me, const ref Reset e)
        {
            steps.clear();
            performed = airborne = false;
            if (chosen)
                me.despawn(chosen);
            chosen = EntityRef.init;
            if (ready)
                steps.after(Step.land, 500.msecs);
        }
    }

    @creature("npc_wrath_twilight_volunteer")
    struct TwilightVolunteer
    {
        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.castSelf(56_102, triggered: true);
        }
    }

    @creature("npc_wrath_herald_volazj")
    struct Volazj
    {
        enum Step : ubyte { flay, volley, shiver, watch, resume }
        Schedule!Step steps;
        EntityRef[5] observers;
        ubyte[5] groups, outstanding;
        EntityRef[4][5] reflections;
        ubyte nextThreshold;
        bool insane;

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            nextThreshold = 66;
            me.zoneCombat();
            me.signalDungeon(timeFeat, 20_382); // Volazj's Quick Demise
            fight();
        }

        private void fight()
        {
            steps.every(Step.flay, 8.seconds, 20.seconds);
            steps.every(Step.volley, 5.seconds, 7.seconds);
            steps.every(Step.shiver, 15.seconds, 15.seconds);
        }

        void on(ref CreatureContext me, const ref Damaged e)
        {
            if (insane || !e.after || !nextThreshold || !e.crossed(nextThreshold))
                return;
            nextThreshold -= 33;
            insanity(me);
        }

        private void insanity(ref CreatureContext me)
        {
            const count = me.playersNear(75, observers[]);
            if (count < 2)
                return;
            insane = true;
            me.sayText(32_603);
            foreach (observer; observers[0 .. count])
                me.sayText(32_604, observer); // its meaning, whispered
            steps.clear();
            me.interrupt();
            me.holdCombat(on: true);
            me.combatMovement(on: false);
            me.melee(on: false);
            me.unitFlags(immune);
            me.castSelf(57_496, triggered: true);
            me.signalDungeon(setVisagePhase, 497);
            foreach (i, observer; observers[0 .. count])
            {
                groups[i] = cast(ubyte)i;
                me.castAs(observer, firstPhaseSpell + cast(uint)i, observer, triggered: true);
                foreach (original; observers[0 .. count])
                {
                    if (observer == original)
                        continue;
                    Location at = me.location;
                    at.x += 7 * (cast(int)outstanding[i] - 2);
                    at.y -= 9;
                    if (const mirror = me.summon(visage, at, 0))
                    {
                        me.signal(mirror, setVisagePhase, 16 << i);
                        me.castAs(original, 57_507, mirror, triggered: true);
                        me.signal(mirror, cloneClass, me.classOf(original));
                        me.attack(mirror, observer);
                        reflections[i][outstanding[i]++] = mirror;
                    }
                }
            }
            steps.every(Step.watch, 1.seconds);
            checkGroups(me);
        }

        private void checkGroups(ref CreatureContext me)
        {
            foreach (active, foes; outstanding)
                if (foes)
                {
                    foreach (i, observer; observers)
                        if (observer && !outstanding[groups[i]])
                        {
                            me.removeAura(observer, firstPhaseSpell + groups[i]);
                            groups[i] = cast(ubyte)active;
                            me.castAs(observer, firstPhaseSpell + cast(uint)active, observer, triggered: true);
                        }
                    return;
                }
            steps.after(Step.resume, 500.msecs);
        }

        void on(ref CreatureContext me, const ref SummonedDied e)
        {
            if (!insane || e.summoned.entry != visage)
                return;
            foreach (i, ref group; reflections)
                foreach (ref mirror; group)
                    if (mirror && mirror == e.summoned)
                    {
                        mirror = EntityRef.init;
                        --outstanding[i];
                        checkGroups(me);
                        return;
                    }
        }

        private void clear(ref CreatureContext me)
        {
            insane = false;
            steps.clear();
            foreach (i, observer; observers)
                if (observer)
                    me.removeAura(observer, firstPhaseSpell + groups[i]);
            foreach (group; reflections)
                foreach (mirror; group)
                    if (mirror)
                        me.despawn(mirror);
            observers = observers.init;
            groups = outstanding = groups.init;
            reflections = reflections.init;
            me.signalDungeon(setVisagePhase, 1);
            me.unitFlags(immune, set: false);
            me.holdCombat(on: false);
            me.melee(on: true);
            me.combatMovement(on: true);
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.flay: me.castSpell(57_941); break;
            case Step.volley: me.castSelf(57_942); break;
            case Step.shiver:
                if (const target = me.selectTarget(Pick.random, PickFilter.player))
                    me.castSpell(57_949, target);
                break;
            case Step.watch:
                foreach (observer; observers)
                    if (observer && me.alive(observer))
                        return;
                clear(me);
                me.evade();
                break;
            case Step.resume:
                clear(me);
                me.zoneCombat();
                fight();
                break;
            }
        }

        void on(ref CreatureContext me, const ref Reset e) { clear(me); }
        void on(ref CreatureContext me, const ref Died e) { clear(me); }
    }

    @creature("npc_wrath_twisted_visage")
    struct TwistedVisage
    {
        enum Step : ubyte { special }
        Schedule!Step steps;
        ubyte classId;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.castSelf(57_551, triggered: true);
        }

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id == cloneClass)
                classId = cast(ubyte)e.value;
            else if (e.id == setVisagePhase)
                me.signalDungeon(setVisagePhase, e.value);
        }

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            steps.every(Step.special, 2.seconds, 5.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            enum uint[12] spells = [0, 57_790, 57_799, 57_589, 57_640, 57_778,
                57_599, 57_783, 57_628, 57_644, 0, 57_648];
            if (classId < spells.length && spells[classId])
                me.castSpell(spells[classId]);
        }
        void on(ref CreatureContext me, const ref Died e) { me.castSelf(57_555, triggered: true); }
    }
}
