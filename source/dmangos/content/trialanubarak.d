/// Anub'arak beneath the Coliseum, where frost interrupts the burrowing nerubians.
module dmangos.content.trialanubarak;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    import dmangos.content.trialofcrusader : trialMode, trialState, anubEngaged, anubReset;

    private enum uint anubarak = 34_564, burrower = 34_607, scarab = 34_605, sphere = 34_606, spike = 34_660;
    private enum uint pursuit = 67_574, spikeHit = 65_919, frozen = 66_185;
    private enum uint submerge = 65_981, emerge = 65_982, swarmDamage = 66_240, swarmHeal = 66_125;
    private enum uint[4] cold = [66_013, 67_700, 68_509, 68_510];
    private enum uint[4] swarm = [66_118, 67_630, 68_646, 68_647];
    private enum Tag chase = tag!"trial.anub_pursuit", spikeThwarted = tag!"trial.anub_spike_thwarted";
    private enum Tag sphereGrounded = tag!"trial.anub_sphere_grounded";
    /// Where the frost spheres hang, spread over the cavern.
    private immutable Location[6] iceSpots = [Location(779.80f, 150.66f, 158.14f, 0), Location(736.02f, 113.42f, 158.02f, 0),
        Location(712.57f, 160.99f, 158.44f, 0), Location(701.43f, 126.47f, 158.02f, 0),
        Location(747.92f, 155.09f, 158.06f, 0), Location(769.63f, 121.10f, 158.05f, 0)];
    private immutable Location burrow = Location(783.93f, 132.97f, 142.67f, 3.14f);

    immutable SpellRule[] spellRules = [
        SpellRule(cold[0], explicitTargetEffects: 1), SpellRule(cold[1], explicitTargetEffects: 1),
        SpellRule(cold[2], explicitTargetEffects: 1), SpellRule(cold[3], explicitTargetEffects: 1),
        SpellRule(65_882, pulsesOnCreature: true), SpellRule(66_128, pulsesOnCreature: true),
        SpellRule(swarmDamage, explicitTargetEffects: 1), SpellRule(swarmHeal, explicitTargetEffects: 1),
        // (the spikes impale whom they reach)
        SpellRule(65_920, pulsesOnCreature: false), SpellRule(65_922, pulsesOnCreature: false),
        SpellRule(65_923, pulsesOnCreature: false),
    ];

    @creature("boss_wrath_crusaders_coliseum_anub_arak")
    struct Anubarak
    {
        enum Phase : ubyte { ground, below, swarm }
        enum Step : ubyte { slash, cold, burrowers, submerge, pursue, scarabs, emerge, spheres, enrage, greet }
        Schedule!Step steps;
        EntityRef[] actors, spheres;
        EntityRef hunter;
        Phase phase;
        bool heroic, greeted;
        ubyte mode;

        void on(ref CreatureContext me, const ref Spawned e) { steps.every(Step.greet, 2.seconds); }

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            mode = cast(ubyte)(me.askDungeon(trialMode) & 3);
            heroic = (mode & 2) != 0;
            me.signalDungeon(anubEngaged);
            if (me.askDungeon(trialState) != EncounterState.inProgress)
            {
                me.evade();
                return;
            }
            me.zoneCombat();
            ground(me);
            foreach (i; 0 .. 6)
                spawnSphere(me, i);
            if (!heroic)
                steps.every(Step.spheres, 20.seconds);
            steps.after(Step.enrage, 600.seconds);
        }

        private void ground(ref CreatureContext me)
        {
            phase = Phase.ground;
            steps.every(Step.slash, 9.seconds, 16.seconds);
            if (!steps.pending(Step.cold)) // (it goes on while he is under the ground)
                steps.every(Step.cold, 12.seconds, 19.seconds);
            steps.every(Step.burrowers, 10.seconds, 45.seconds);
            steps.after(Step.submerge, 80.seconds);
        }

        private void below(ref CreatureContext me)
        {
            phase = Phase.below;
            steps.cancel(Step.slash);
            steps.cancel(Step.burrowers);
            me.melee(on: false);
            me.combatMovement(on: false);
            me.unitFlags(UnitFlag.uninteractible | UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc);
            me.sayText(35_071); // "%s burrows into the ground!"
            me.castSelf(submerge, triggered: true);
            steps.after(Step.pursue, 2.seconds);
            steps.every(Step.scarabs, 5.seconds, 7.seconds);
            steps.after(Step.emerge, 63.seconds);
        }

        private void surface(ref CreatureContext me)
        {
            steps.cancel(Step.pursue);
            steps.cancel(Step.scarabs);
            if (hunter)
                me.despawn(hunter);
            hunter = EntityRef.init;
            me.removeAura(me.self, submerge);
            me.sayText(35_968); // "%s emerges from the ground!"
            me.castSelf(emerge, triggered: true);
            me.unitFlags(UnitFlag.uninteractible | UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc, set: false);
            me.combatMovement(on: true);
            me.melee(on: true);
            ground(me);
        }

        private void spawnSphere(ref CreatureContext me, uint number)
        {
            if (const ice = me.summon(sphere, iceSpots[number]))
                spheres ~= ice;
        }

        private void summonRaidAdds(ref CreatureContext me, uint entry, uint count)
        {
            foreach (i; 0 .. count)
            {
                Location at = burrow;
                at.x += (i & 1) ? 17 : -17;
                at.y += (i & 2) ? 13 : -13;
                if (const creature = me.summon(entry, at))
                {
                    actors ~= creature;
                    if (const target = me.selectTarget(Pick.random, PickFilter.player))
                        me.attack(creature, target);
                }
            }
        }

        private void castCold(ref CreatureContext me)
        {
            EntityRef[25] nearby;
            auto count = me.playersNear(85, nearby[]);
            foreach (i; 0 .. ((mode & 1) ? 5 : 2))
            {
                if (!count)
                    return;
                const index = me.random(cast(uint)count);
                me.castSpell(cold[mode], nearby[index], triggered: true);
                nearby[index] = nearby[--count];
            }
        }

        void on(ref CreatureContext me, const ref Damaged e)
        {
            if (phase != Phase.ground || e.after > 30 || e.after == 0)
                return;
            phase = Phase.swarm;
            steps.cancel(Step.submerge);
            if (!heroic)
                steps.cancel(Step.burrowers);
            me.sayText(35_070); // "%s unleashes a Leeching Swarm to heal himself!"
            me.sayText(35_757); // "The swarm shall overtake you!"
            me.castSelf(swarm[mode], triggered: true);
        }

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id == anubReset)
                me.evade();
            if (e.id == spikeThwarted && e.from == hunter && phase == Phase.below)
            {
                hunter = EntityRef.init;
                steps.after(Step.pursue, 5.seconds);
            }
            if (e.id == sphereGrounded && !heroic && !spheres.length)
                steps.after(Step.spheres, 20.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.slash: me.castSpell(66_012); break;
            case Step.cold: castCold(me); break;
            case Step.burrowers: summonRaidAdds(me, burrower, heroic ? ((mode & 1) ? 4 : 2)
                : ((mode & 1) ? 2 : 1)); break;
            case Step.submerge: below(me); break;
            case Step.pursue:
                if (const target = me.selectTarget(Pick.random, PickFilter.player))
                    if (const pursuer = me.summon(spike, me.location))
                    {
                        hunter = pursuer;
                        me.sayAs(pursuer, 35_676, target); // "%s's spikes pursue $n!"
                        me.signal(pursuer, chase, cast(int)target.guid);
                    }
                break;
            case Step.scarabs: summonRaidAdds(me, scarab, (mode & 1) ? 3 : 2); break;
            case Step.emerge: surface(me); break;
            case Step.spheres:
                uint airborne;
                foreach (ice; spheres)
                    if (me.alive(ice) && !me.hasAura(ice, frozen))
                        ++airborne;
                if (airborne < 6)
                    spawnSphere(me, me.random(6));
                break;
            case Step.enrage: me.castSelf(47_008, triggered: true); break;
            case Step.greet:
                EntityRef[1] near;
                if (me.playersNear(80, near[]))
                {
                    greeted = true;
                    steps.cancel(Step.greet);
                    me.sayText(35_750); // "Ahhh, our guests have arrived, just as the master promised."
                }
                break;
            }
        }

        private void clean(ref CreatureContext me)
        {
            steps.clear();
            foreach (actor; actors)
                me.despawn(actor);
            foreach (ice; spheres)
                me.despawn(ice);
            if (hunter)
                me.despawn(hunter);
            actors = spheres = null;
            hunter = EntityRef.init;
            me.removeAura(me.self, submerge);
            me.removeAura(me.self, swarm[mode]);
            me.unitFlags(UnitFlag.uninteractible | UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc, set: false);
        }
        void on(ref CreatureContext me, const ref Reset e)
        {
            clean(me);
            if (!greeted)
                steps.every(Step.greet, 2.seconds);
        }
        void on(ref CreatureContext me, const ref Died e) { clean(me); }
    }

    @creature("npc_wrath_frost_sphere")
    struct FrostSphere
    {
        enum Step : ubyte { land }
        Schedule!Step steps;
        bool grounded;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.deathPrevention(on: true);
            me.flying(on: true);
            me.castSelf(67_539, triggered: true);
        }

        void on(ref CreatureContext me, const ref Damaged e)
        {
            if (!grounded && e.after == 0)
            {
                grounded = true;
                me.unitFlags(UnitFlag.uninteractible);
                me.flying(on: false);
                Location at = me.location;
                at.z = burrow.z;
                me.teleport(at);
                steps.after(Step.land, 800.msecs);
            }
        }

        void on(ref CreatureContext me, Step step)
        {
            me.removeAura(me.self, 67_539);
            me.castSelf(frozen, triggered: true);
            me.castSelf(65_882, triggered: true);
            if (const boss = me.creatureNearby(anubarak, 125))
                me.signal(boss, sphereGrounded);
        }
    }

    private EntityRef permafrostNear(ref CreatureContext me, float reach)
    {
        EntityRef[12] ice;
        foreach (patch; ice[0 .. me.creaturesNearby(sphere, reach, ice[])])
            if (me.hasAura(patch, frozen) && me.distanceTo(patch) <= reach)
                return patch;
        return EntityRef.init;
    }

    @creature("boss_wrath_anub_arak_pursuing_spike")
    struct PursuingSpike
    {
        enum Step : ubyte { follow, faster }
        Schedule!Step steps;
        EntityRef boss, marked;
        uint speed = 65_920;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.melee(on: false);
        }

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id != chase || e.from.entry != anubarak)
                return;
            boss = e.from;
            marked = EntityRef(cast(uint)e.value);
            me.castSpell(pursuit, marked, triggered: true);
            me.castSelf(speed, triggered: true);
            steps.every(Step.follow, 250.msecs);
            steps.every(Step.faster, 7.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            if (step == Step.faster)
            {
                me.removeAura(me.self, speed);
                speed = speed == 65_920 ? 65_922 : 65_923;
                me.castSelf(speed, triggered: true);
                if (speed == 65_923)
                    steps.cancel(Step.faster);
                return;
            }
            if (const ice = permafrostNear(me, 5))
            {
                me.despawn(ice, 600);
                stop(me);
                return;
            }
            Location at;
            if (!me.alive(marked) || !me.locationOf(marked, at))
                stop(me);
            else if (me.distanceTo(marked) <= 3)
            {
                me.castSelf(spikeHit, triggered: true);
                stop(me);
            }
            else
                me.moveTo(at, 1, run: true);
        }

        private void stop(ref CreatureContext me)
        {
            steps.clear();
            me.removeAura(marked, pursuit);
            me.signal(boss, spikeThwarted);
            me.despawn(1);
        }

        void on(ref CreatureContext me, const ref Unsummoned e) { me.removeAura(marked, pursuit); }
    }

    @creature("npc_wrath_nerubian_burrower")
    struct Burrower
    {
        enum Step : ubyte { expose, shadow, surface }
        Schedule!Step steps;
        bool hidden;

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            me.castSelf(66_128, triggered: true);
            steps.every(Step.expose, 3.seconds);
            if (me.askDungeon(trialMode) & 2)
                steps.every(Step.shadow, 10.seconds, 22.seconds);
        }

        void on(ref CreatureContext me, const ref Damaged e)
        {
            if (hidden || e.after > 45 || e.after == 0 || permafrostNear(me, 6))
                return;
            hidden = true;
            me.castSelf(submerge, triggered: true);
            me.unitFlags(UnitFlag.uninteractible | UnitFlag.immuneToPlayer);
            me.melee(on: false);
            me.combatMovement(on: false);
            steps.after(Step.surface, 12.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            if (step == Step.surface)
            {
                hidden = false;
                me.removeAura(me.self, submerge);
                me.castSelf(emerge, triggered: true);
                me.setOwnHealth(me.maxHealth);
                me.unitFlags(UnitFlag.uninteractible | UnitFlag.immuneToPlayer, set: false);
                me.melee(on: true);
                me.combatMovement(on: true);
            }
            else if (!hidden && step == Step.expose)
                me.castSpell(67_721);
            else if (!hidden && step == Step.shadow)
                if (const player = me.selectTarget(Pick.random, PickFilter.player))
                    me.castSpell(66_134, player);
        }

        void on(ref CreatureContext me, const ref Reset e) { steps.clear(); }
    }

    @creature("npc_wrath_swarm_scarab")
    struct Scarab
    {
        enum Step : ubyte { bite }
        Schedule!Step steps;
        void on(ref CreatureContext me, const ref EnteredCombat e) { steps.every(Step.bite, 2.seconds); }
        void on(ref CreatureContext me, Step step) { me.castSpell(65_775); }
    }

    @spell("spell_trial_leeching_swarm")
    @spellIds(swarm[0], swarm[1], swarm[2], swarm[3])
    struct LeechingSwarm
    {
        void on(ref SpellContext s, const ref AuraTicked e)
        {
            import std.algorithm.comparison : max, min;

            const hp = s.health(e.target);
            if (hp == 0)
                return;
            const rate = s.spellId == swarm[3] ? 30 : s.spellId == swarm[2] ? 20 : 10;
            const amount = min(hp, max(250u, cast(uint)(ulong(hp) * rate / 100)));
            s.castCustom(e.caster, swarmDamage, e.target, [cast(int)amount, 0, 0]);
            s.castCustom(e.caster, swarmHeal, e.caster, [cast(int)amount, 0, 0]);
        }
    }
}
