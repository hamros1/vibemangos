/// Rotface, the ooze flood, and the infected players' oozes in the Plagueworks.
module dmangos.content.icecrownrotface;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;
import dmangos.scripting.encounter : between, retry;

static if (isWotlk)
{
    import dmangos.content.icecrownfeats : CitadelFeat;
    import dmangos.content.raidfeats : featMark;
    import dmangos.content.icecrown : raidMode, saurfangState;

    import dmangos.content.icecrownplagueworks : rotfaceState;
    import dmangos.content.icecrownweeklies : leaveResidue, rotfaceResidue;

    private enum Tag shedInfection = tag!"icecrown.rotface_shed_infection",
        recordInfection = tag!"icecrown.rotface_record_infection", preciousDied = tag!"icecrown.rotface_precious",
        oozeMerged = tag!"icecrown.rotface_ooze_merged", oozeBurst = tag!"icecrown.rotface_ooze_burst";
    private enum uint littleOoze = 36_897, bigOoze = 36_899, puddleStalker = 37_013, sprayStalker = 37_986;
    private enum uint explosionStalker = 38_107, vileGasStalker = 38_548, professor = 36_678, stickyPuddle = 37_006;
    private enum uint mutatedInfection = 69_674, slimeSpray = 69_508, slimeSprayDamage = 69_507, vileGas = 69_240;
    private enum uint smallMergeAura = 69_537, smallMergeHit = 69_538, largeMergeAura = 69_552, largeMergeHit = 69_553;
    private enum uint absorbAura = 69_611, absorbHit = 69_610, unstableOoze = 69_558, radiatingOoze = 69_760;
    private enum uint weakRadiation = 69_750, stickyOoze = 69_774, stickySummon = 69_775, stickyAura = 69_776;
    private enum uint floodAura = 69_788, floodAppearance = 69_785, explodeMissile = 69_832;
    private enum uint decimate = 71_123, mortalWound = 71_127, awaken = 71_159;
    private enum uint[4] infectionSpells = [mutatedInfection, 71_224, 73_022, 73_023];

    immutable SpellRule[] spellRules = [
        SpellRule(smallMergeAura, pulsesOnCreature: true), SpellRule(largeMergeAura, pulsesOnCreature: true),
        SpellRule(absorbAura, pulsesOnCreature: true), SpellRule(radiatingOoze, pulsesOnCreature: true),
        SpellRule(weakRadiation, pulsesOnCreature: true), SpellRule(floodAura, pulsesOnCreature: true),
        SpellRule(stickyAura, pulsesOnCreature: true), SpellRule(stickySummon, summonsWildCreature: true),
        SpellRule(awaken, summonsWildCreature: true), SpellRule(slimeSpray, pulsesOnCreature: false), // (`sprayPulse`)
    ];

    @creature("boss_wrath_rotface")
    struct Rotface
    {
        enum Step : ubyte { spray, sprayPulse, infection, speedUp, flood, gas }
        Schedule!Step steps;
        @transient EntityRef[] recentFloods;
        @transient EntityRef[] infected;
        EntityRef professorOnBalcony;
        float sprayFacing;
        ubyte mode, infectionDelay, lastQuadrant, sprayPulses;
        bool fighting;

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            if (me.askDungeon(saurfangState) != EncounterState.done)
            {
                me.evade();
                return;
            }
            mode = cast(ubyte) me.askDungeon(raidMode);
            professorOnBalcony = me.creatureNearby(professor, 180);
            me.sayText(37_831);
            me.signalDungeon(rotfaceState, EncounterState.inProgress);
            me.zoneCombat();
            fighting = true;
            infectionDelay = 14;
            lastQuadrant = 4;
            steps.after(Step.infection, infectionDelay.seconds);
            if (mode & 1) // (with ten it keeps its pace)
                steps.every(Step.speedUp, 90.seconds);
            steps.after(Step.spray, 20.seconds);
            steps.every(Step.flood, 18.seconds, 24.seconds);
            if (mode & 2)
                steps.after(Step.gas, 23.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            if ((me.casting || sprayPulses) && (step == Step.spray || step == Step.infection))
            {
                steps.after(step, retry);
                return;
            }
            final switch (step)
            {
            case Step.spray: fireSpray(me); break;
            case Step.sprayPulse:
                me.faceAngle(sprayFacing);
                me.castSelf(slimeSprayDamage, triggered: true);
                if (!--sprayPulses)
                {
                    steps.cancel(step);
                    me.melee(on: true);
                    me.combatMovement(on: true);
                }
                break;
            case Step.infection:
                me.castSelf(mutatedInfection, triggered: true);
                steps.after(step, infectionDelay.seconds);
                break;
            case Step.speedUp:
                if (infectionDelay > 6)
                    infectionDelay -= 2;
                else
                    steps.cancel(step);
                break;
            case Step.flood: floodSector(me); break;
            case Step.gas:
                releaseGas(me);
                steps.after(step, between(me, 30_000, 35_000));
                break;
            }
        }

        void on(ref CreatureContext me, const ref CreatureCastFinished e)
        {
            if (e.spell != slimeSpray || !fighting)
                return;
            // The marker is a scripted, neutral target. Its five one-second pulses originate from Rotface.
            sprayPulses = 5;
            me.melee(on: false);
            me.combatMovement(on: false);
            steps.every(Step.sprayPulse, 1.seconds);
        }

        /// Vile Gas rises at three raiders of 25, one of 10: those at range if enough of them keep their distance.
        private void releaseGas(ref CreatureContext me)
        {
            const large = (mode & 1) != 0;
            EntityRef[25] raid, distant, others;
            size_t far, rest;
            foreach (player; raid[0 .. me.playersNear(100, raid[])])
            {
                if (me.distanceTo(player) > 8)
                    distant[far++] = player;
                if (player != me.victim)
                    others[rest++] = player;
            }
            const ranged = far >= (large ? 8 : 3);
            auto pool = ranged ? distant[0 .. far] : others[0 .. rest];
            foreach (_; 0 .. (large ? 3 : 1))
            {
                if (!pool.length)
                    return;
                const chosen = me.random(cast(uint) pool.length);
                Location at;
                if (me.locationOf(pool[chosen], at))
                    if (const gas = me.summon(vileGasStalker, at, 20_000))
                        me.castAs(gas, vileGas, pool[chosen], triggered: true);
                pool[chosen] = pool[$ - 1];
                pool = pool[0 .. $ - 1];
            }
        }

        private void fireSpray(ref CreatureContext me)
        {
            import std.math : atan2;

            auto target = me.selectTarget(Pick.random, PickFilter.player | PickFilter.notVictim);
            if (!target)
                target = me.victim;
            Location at;
            if (!target || !me.locationOf(target, at))
            {
                steps.after(Step.spray, retry);
                return;
            }
            const from = me.location;
            sprayFacing = atan2(at.y - from.y, at.x - from.x);
            me.faceAngle(sprayFacing);
            auto marker = me.summon(sprayStalker, at, 8000);
            if (marker && me.castSpell(slimeSpray, marker) == ActionResult.ok)
            {
                me.sayText(38_363);
                me.sayText(37_836);
                steps.after(Step.spray, 20.seconds);
            }
            else
                steps.after(Step.spray, retry);
        }

        private void floodSector(ref CreatureContext me)
        {
            clearFlood(me);
            const next = lastQuadrant < 4 ? (lastQuadrant + 1 + me.random(3)) % 4 : me.random(4);
            lastQuadrant = cast(ubyte) next;
            EntityRef[32] stalkers;
            const center = Location(4445.87f, 3137.31f, 360.59f);
            foreach (actor; stalkers[0 .. me.creaturesNearby(puddleStalker, 72, stalkers[])])
            {
                Location at;
                if (!me.locationOf(actor, at) || at.distanceSq(center) > 60.0f ^^ 2 || at.z > center.z + 4)
                    continue;
                const sector = (at.x > center.x ? 1u : 0u) | (at.y > center.y ? 2u : 0u);
                if (sector != next)
                    continue;
                me.castAs(actor, floodAppearance, actor, triggered: true);
                me.castAs(actor, floodAura, actor, triggered: true);
                recentFloods ~= actor;
            }
            if (professorOnBalcony)
                me.sayAs(professorOnBalcony, me.random(2) ? 37_049 : 38_120);
        }

        private void clearFlood(ref CreatureContext me)
        {
            foreach (actor; recentFloods)
            {
                me.removeAura(actor, floodAppearance);
                me.removeAura(actor, floodAura);
            }
            recentFloods = null;
        }

        void on(ref CreatureContext me, const ref Signal e)
        {
            import std.algorithm.searching : canFind;

            if (e.id == preciousDied)
                me.sayText(37_837);
            else if (e.id == oozeBurst && fighting)
                me.sayText(37_063);
            else if (fighting && (e.id == recordInfection || e.id == shedInfection))
            {
                const player = EntityRef(cast(uint) e.value);
                if (e.id == recordInfection)
                {
                    if (!infected.canFind(player))
                        infected ~= player;
                    me.sayText(37_872, player);
                }
                else
                {
                    Location at;
                    if (me.locationOf(player, at))
                        me.summon(littleOoze, at, 0, player);
                }
            }
        }

        private void cleanUp(ref CreatureContext me)
        {
            fighting = false;
            steps.clear();
            sprayPulses = 0;
            me.melee(on: true);
            me.combatMovement(on: true);
            clearFlood(me);
            foreach (player; infected)
                me.removeAura(player, infectionSpells[mode]);
            infected = null;
            EntityRef[32] nearby;
            foreach (entry; [littleOoze, bigOoze, stickyPuddle, vileGasStalker, sprayStalker, explosionStalker])
                foreach (actor; nearby[0 .. me.creaturesNearby(entry, 100, nearby[])])
                    me.despawn(actor);
        }

        void on(ref CreatureContext me, const ref Reset e)
        {
            cleanUp(me);
            me.signalDungeon(rotfaceState, EncounterState.failed);
        }

        void on(ref CreatureContext me, const ref Died e)
        {
            cleanUp(me);
            leaveResidue(me, rotfaceResidue);
            me.sayText(37_834);
            me.signalDungeon(rotfaceState, EncounterState.done);
        }

        void on(ref CreatureContext me, const ref KilledUnit e)
        {
            if (e.victim.isPlayer)
                me.sayText(me.random(2) ? 37_833 : 37_832);
        }
    }

    @spell("spell_icecrown_rotface_infection")
    @spellIds(mutatedInfection, 71_224, 73_022, 73_023)
    struct Infection
    {
        void on(ref SpellContext s, const ref TargetChecked e)
        {
            if (!e.target.isPlayer || e.target == s.victimOf(e.caster) || s.hasAura(e.target, s.spellId))
                s.exclude();
            else
                s.keepAtMost(1);
        }

        void on(ref SpellContext s, const ref AuraEnded e)
        {
            if (e.effect == 0 && e.target.isPlayer)
                s.signal(e.caster, shedInfection, cast(int) e.target.guid);
        }

        void on(ref SpellContext s, const ref AuraApplied e)
        {
            if (e.effect == 0 && e.target.isPlayer)
                s.signal(e.caster, recordInfection, cast(int) e.target.guid);
        }
    }

    @creature("npc_wrath_little_ooze")
    struct LittleOoze
    {
        enum Step : ubyte { puddle }
        Schedule!Step steps;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.castSelf(smallMergeAura, triggered: true);
            me.castSelf(weakRadiation, triggered: true);
            me.tauntImmunity(on: true);
        }

        void on(ref CreatureContext me, const ref EnteredCombat e) { steps.every(Step.puddle, 5.seconds, 15.seconds); }

        void on(ref CreatureContext me, Step step)
        {
            if (me.victim && me.askDungeon(rotfaceState) == EncounterState.inProgress)
                me.castSpell(stickyOoze, me.victim);
            else
                me.despawn();
        }
    }

    @creature("npc_wrath_big_ooze")
    struct BigOoze
    {
        enum Step : ubyte { puddle, explosion }
        Schedule!Step steps;
        EntityRef[25] landingSpots;
        uint stacks;
        bool detonating;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.castSelf(largeMergeAura, triggered: true);
            me.castSelf(absorbAura, triggered: true);
            me.castSelf(radiatingOoze, triggered: true);
            me.castSelf(unstableOoze, triggered: true);
            stacks = 1;
            steps.every(Step.puddle, 5.seconds, 15.seconds);
        }

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id != oozeMerged || detonating)
                return;
            const added = cast(uint) e.value;
            stacks += added;
            if (stacks < 5)
            {
                static immutable uint[3] warnings = [36_950, 36_952, 36_956];
                if (stacks >= 2)
                    me.sayText(warnings[stacks - 2]);
                foreach (_; 0 .. added)
                    me.castSelf(unstableOoze, triggered: true);
                return;
            }
            detonating = true;
            me.melee(on: false);
            me.combatMovement(on: false);
            me.rooted(on: true);
            me.removeAura(me.self, largeMergeAura);
            me.removeAura(me.self, absorbAura);
            me.sayText(37_064);
            if (auto boss = me.creatureNearby(36_627, 100))
                me.signal(boss, oozeBurst);
            EntityRef[25] players;
            foreach (i, player; players[0 .. me.playersNear(75, players[])])
            {
                Location at;
                if (me.locationOf(player, at))
                    landingSpots[i] = me.summon(explosionStalker, at, 8000);
            }
            steps.clear();
            steps.after(Step.explosion, 4.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            if (me.askDungeon(rotfaceState) != EncounterState.inProgress)
            {
                me.despawn();
                return;
            }
            if (step == Step.explosion)
            {
                me.signalDungeon(featMark, CitadelFeat.oozeBurst);
                foreach (at; landingSpots)
                    if (at)
                        me.castSpell(explodeMissile, at, triggered: true);
                me.despawn(1000);
            }
            else if (me.victim)
                me.castSpell(stickyOoze, me.victim);
        }
    }

    @spell("spell_icecrown_oozes_combine")
    @spellIds(smallMergeHit, largeMergeHit, absorbHit)
    struct OozeMerge
    {
        void on(ref SpellContext s, const ref TargetChecked e)
        {
            const required = s.spellId == largeMergeHit ? bigOoze : littleOoze;
            if (e.target.entry != required || e.target == e.caster || s.usedBy(e.target, smallMergeHit)
                || s.usedBy(e.caster, smallMergeHit))
                s.exclude();
            else
                s.keepAtMost(1);
        }

        void on(ref SpellContext s, const ref EffectHit e)
        {
            if (s.usedBy(e.target, smallMergeHit) || s.usedBy(e.caster, smallMergeHit))
                return;
            if (s.spellId == smallMergeHit)
            {
                const at = s.location(e.caster);
                if (!s.summon(bigOoze, at, 0, s.victimOf(e.caster)))
                    return;
                s.markUsed(e.caster, smallMergeHit);
                s.despawn(e.caster);
            }
            s.markUsed(e.target, smallMergeHit);
            if (s.spellId == largeMergeHit)
                s.signal(e.caster, oozeMerged, cast(int) s.auraStacks(e.target, unstableOoze));
            else if (s.spellId == absorbHit)
                s.signal(e.caster, oozeMerged, 1);
            s.despawn(e.target);
        }
    }

    @creature("npc_wrath_rotface_sticky_ooze")
    struct StickyPuddle
    {
        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.melee(on: false);
            me.rooted(on: true);
            me.castSelf(stickyAura, triggered: true);
            me.despawn(30_000);
        }
    }

    @creature("npc_wrath_precious")
    struct Precious
    {
        enum Step : ubyte { health, wound, zombies }
        Schedule!Step steps;

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            steps.every(Step.health, 25.seconds, 45.seconds);
            steps.every(Step.wound, 5.seconds, 6.seconds);
            steps.every(Step.zombies, 20.seconds, 30.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.health: me.castSelf(decimate); break;
            case Step.wound: me.castSpell(mortalWound, me.victim); break;
            case Step.zombies:
                me.sayText(37_849);
                foreach (_; 0 .. 10)
                    me.castSelf(awaken, triggered: true);
                break;
            }
        }

        void on(ref CreatureContext me, const ref Reset e) { steps.clear(); }

        void on(ref CreatureContext me, const ref Died e)
        {
            if (auto rotface = me.creatureNearby(36_627, 90))
                me.signal(rotface, preciousDied);
        }
    }
}
