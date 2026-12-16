/// The unstable experiments, laboratory hazards, and the Putricide abomination vehicle.
module dmangos.content.icecrownputricideadds;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;
import dmangos.scripting.encounter : retry;

static if (isWotlk)
{
    import dmangos.content.icecrown : raidMode;
    import dmangos.content.icecrownplagueworks : mutationPhase, putricideState;
    import dmangos.content.icecrownputricide : gasVariable, oozeVariable;

    private enum uint professor = 36_678;
    package enum uint ooze = 37_697, gasCloud = 37_562, puddle = 37_690, bomb = 38_159;
    package enum uint[2] vehicleEntries = [37_672, 38_285];
    package enum uint[4] adhesive = [70_447, 72_836, 72_837, 72_838];
    package enum uint[4] bloat = [70_672, 72_455, 72_832, 72_833];
    private enum Tag fixate = tag!"icecrown.experiment_fixate";
    private enum uint puddlePulse = 70_343, grow = 70_347;
    private enum uint gasPulse = 71_259, gasExplosion = 71_279, expungedGas = 70_701, oozeEruption = 70_492;
    private enum uint abomDrain = 70_385, abomPulse = 70_405, drink = 70_308, board = 46_598;
    private enum uint[2] transform = [70_311, 71_503], eat = [70_360, 72_527];
    private enum uint[4] regurgitate = [70_539, 72_457, 72_875, 72_876];
    private enum uint[4] abomPulseVersions = [abomPulse, 72_508, 72_509, 72_510];
    private enum uint[4] abomDamage = [70_402, 72_511, 72_512, 72_513];
    private enum uint[4] puddleDamage = [70_346, 72_456, 72_868, 72_869];
    private enum uint[4] eruption = [oozeEruption, 72_505, 72_624, 72_625];
    private enum uint[4] gas = [71_278, 72_460, 72_619, 72_620];
    private enum uint[4] gasBlast = [gasExplosion, 72_459, 72_621, 72_622];

    immutable SpellRule[] spellRules = [
        SpellRule(abomDamage[0], harmsFriendsAround: true), SpellRule(abomDamage[1], harmsFriendsAround: true),
        SpellRule(abomDamage[2], harmsFriendsAround: true), SpellRule(abomDamage[3], harmsFriendsAround: true),
        SpellRule(abomPulseVersions[0], pulsesOnCreature: true),
        SpellRule(abomPulseVersions[1], pulsesOnCreature: true),
        SpellRule(abomPulseVersions[2], pulsesOnCreature: true),
        SpellRule(abomPulseVersions[3], pulsesOnCreature: true),
        SpellRule(puddlePulse, pulsesOnCreature: true), SpellRule(gasPulse, pulsesOnCreature: true),
        SpellRule(transform[0], summonsWildCreature: true), SpellRule(transform[1], summonsWildCreature: true),
        SpellRule(regurgitate[0], paysVehicleEnergy: true), SpellRule(regurgitate[1], paysVehicleEnergy: true),
        SpellRule(regurgitate[2], paysVehicleEnergy: true), SpellRule(regurgitate[3], paysVehicleEnergy: true),
    ];

    private mixin template Experiment(bool gas)
    {
        enum Step : ubyte { pick, chase }
        Schedule!Step steps;
        EntityRef patient;
        ubyte mode;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            mode = cast(ubyte) me.askDungeon(raidMode);
            me.reactState(Reaction.passive);
            me.melee(on: false);
            me.combatMovement(on: false);
            me.tauntImmunity(on: true);
            steps.after(Step.pick, 2.seconds);
        }

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id != fixate || !e.value)
                return;
            patient = EntityRef(cast(uint) e.value);
            me.follow(patient, 0.8f, 0);
            steps.every(Step.chase, 500.msecs);
        }

        void on(ref CreatureContext me, Step step)
        {
            if (me.askDungeon(putricideState) != EncounterState.inProgress)
            {
                me.despawn();
                return;
            }
            const channel = gas ? bloat[mode] : adhesive[mode];
            if (step == Step.pick)
            {
                if (me.castSelf(channel) != ActionResult.ok || !patient)
                    steps.after(step, me.casting ? 3.seconds : retry);
                return;
            }
            if (!me.healthOf(patient) || !me.hasAura(patient, channel))
            {
                repick(me);
                return;
            }
            if (me.inMeleeReach(patient))
            {
                static if (gas)
                    me.castSelf(expungedGas, triggered: true);
                else
                    me.castSelf(oozeEruption, triggered: true);
                me.removeAura(patient, channel);
                repick(me);
            }
        }

        private void repick(ref CreatureContext me)
        {
            patient = EntityRef.init;
            me.follow(EntityRef.init);
            steps.clear();
            steps.after(Step.pick, 2.seconds);
        }

        void on(ref CreatureContext me, const ref Died e)
        {
            if (patient)
                me.removeAura(patient, gas ? bloat[mode] : adhesive[mode]);
        }
    }

    @spell("spell_icecrown_choking_gas")
    @spellIds(gas[0], gas[1], gas[2], gas[3], gasBlast[0], gasBlast[1], gasBlast[2], gasBlast[3])
    struct ChokingGas
    {
        void on(ref SpellContext s, const ref TargetChecked e)
        {
            if (!e.target.isPlayer)
                s.exclude();
        }
    }

    @creature("npc_wrath_volatile_ooze")
    struct VolatileOoze { mixin Experiment!false; }

    @creature("npc_wrath_gas_cloud")
    struct GasCloud { mixin Experiment!true; }

    @spell("spell_icecrown_experiment_fixate")
    @spellIds(adhesive[0], adhesive[1], adhesive[2], adhesive[3], bloat[0], bloat[1], bloat[2], bloat[3])
    struct ExperimentFixate
    {
        void on(ref SpellContext s, const ref TargetChecked e)
        {
            import std.algorithm.searching : canFind;

            const otherVariable = bloat[].canFind(s.spellId) ? oozeVariable : gasVariable;
            if (!e.target.isPlayer || s.hasAura(e.target, s.spellId) || s.hasAura(e.target, otherVariable)
                || tanks(s, e.target))
                s.exclude();
            else
                s.keepAtMost(1);
        }

        /// The experiments leave whoever holds the professor alone (Ooze Spell Tank Protection, 71770).
        private static bool tanks(ref SpellContext s, EntityRef player)
        {
            EntityRef[1] boss;
            return s.creaturesNearby(player, professor, 120, boss[]) && s.victimOf(boss[0]) == player;
        }

        void on(ref SpellContext s, const ref AuraApplied e)
        {
            import std.algorithm.searching : canFind;

            if (e.effect != 0 || !e.target.isPlayer)
                return;
            if (bloat[].canFind(s.spellId))
                s.setAuraStacks(e.target, s.spellId, 10);
            s.signal(e.caster, fixate, cast(int) e.target.guid);
        }

        void on(ref SpellContext s, const ref AuraTickEnded e)
        {
            import std.algorithm.searching : canFind;

            if (e.effect == 0 && bloat[].canFind(s.spellId))
            {
                const stacks = s.auraStacks(e.target, s.spellId);
                if (stacks)
                    s.setAuraStacks(e.target, s.spellId, stacks - 1);
            }
        }
    }

    @spell("spell_icecrown_ooze_eruption")
    @spellIds(eruption[0], eruption[1], eruption[2], eruption[3])
    struct OozeEruption
    {
        void on(ref SpellContext s, const ref EffectDamage e)
        {
            if (e.targets)
                s.setAmount(e.value / cast(int) e.targets);
        }
    }

    @spell("spell_icecrown_expunged_gas")
    @spellIds(expungedGas)
    struct ExpungedGas
    {
        void on(ref SpellContext s, const ref EffectDamage e)
        {
            EntityRef[25] nearby;
            foreach (player; nearby[0 .. s.playersNear(e.caster, 100, nearby[])])
                foreach (i, spell; bloat)
                    if (const stacks = s.auraStacks(player, spell))
                    {
                        const each = (i & 1) ? 1500 : 1250;
                        s.setAmount(cast(int) (stacks * (stacks + 1) / 2) * each);
                        return;
                    }
        }
    }

    @creature("npc_wrath_putricide_puddle")
    struct GrowingPuddle
    {
        enum Step : ubyte { grow }
        Schedule!Step steps;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.combatMovement(on: false);
            me.rooted(on: true);
            me.castSelf(puddlePulse, triggered: true);
            me.castSelf(grow, triggered: true);
            steps.every(Step.grow, 3.seconds);
        }

        void on(ref CreatureContext me, Step e)
        {
            if (me.askDungeon(putricideState) == EncounterState.inProgress)
                me.castSelf(grow, triggered: true);
            else
                me.despawn();
        }
    }

    @spell("spell_icecrown_putricide_puddle")
    @spellIds(puddleDamage[0], puddleDamage[1], puddleDamage[2], puddleDamage[3])
    struct PuddleDamage
    {
        void on(ref SpellContext s, const ref TargetChecked e)
        {
            if (e.effect != 0)
                return;
            const radius = 4 + 0.75f * s.auraStacks(e.caster, grow);
            if (s.location(e.caster).distanceSq2d(s.location(e.target)) > radius * radius)
                s.exclude();
        }
    }

    @creature("npc_wrath_putricide_gas_bomb")
    struct GasBomb
    {
        enum Step : ubyte { cloud, explode }
        Schedule!Step steps;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.rooted(on: true);
            steps.after(Step.cloud, 3.seconds);
            steps.after(Step.explode, 20.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            if (step == Step.cloud)
                me.castSelf(gasPulse, triggered: true);
            else
            {
                me.castSelf(gasExplosion, triggered: true);
                me.despawn(1000);
            }
        }
    }

    @gameObject("go_icecrown_drink_me")
    struct DrinkMe
    {
        void on(ref GameObjectContext go, const ref ObjectUsed e)
        {
            go.consume();
            if (go.askDungeon(mutationPhase))
                go.castSpell(e.player, drink, e.player);
        }
    }

    @spell("spell_icecrown_mutation_drink")
    @spellIds(drink)
    struct MutationDrink
    {
        void on(ref SpellContext s, const ref AuraEnded e)
        {
            if (e.expired && e.target.isPlayer && s.health(e.target))
                s.signalDungeon(e.target, mutationPhase, cast(int) e.target.guid);
        }
    }

    @spell("spell_icecrown_mutation_summon")
    @spellIds(transform[0], transform[1])
    struct MutationSummon
    {
        void on(ref SpellContext s, const ref SummonMade e)
        {
            EntityRef[3] existing;
            foreach (entry; vehicleEntries)
                foreach (other; existing[0 .. s.creaturesNearby(e.caster, entry, 105, existing[])])
                    if (other != e.summon && s.health(other))
                    {
                        s.despawn(e.summon);
                        return;
                    }
            if (s.castSpell(e.caster, board, e.summon) != ActionResult.ok)
                s.despawn(e.summon);
        }
    }

    @creature("npc_wrath_putricide_abomination")
    struct MutatedAbomination
    {
        enum Step : ubyte { driver }
        Schedule!Step steps;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.setPower(me.self, Power.energy, 0);
            me.castSelf(abomDrain, triggered: true);
            me.castSelf(abomPulse, triggered: true);
            steps.every(Step.driver, 2.seconds);
        }

        void on(ref CreatureContext me, Step e)
        {
            const mode = me.askDungeon(raidMode);
            if (!me.askDungeon(mutationPhase) || !me.healthOf(me.owner))
                me.despawn();
            else if (!me.hasAura(me.self, abomPulseVersions[mode]))
                me.castSelf(abomPulse, triggered: true);
        }
    }

    /// The abomination's diseases wear down the raid, but not the one who drives it.
    @spell("spell_icecrown_abomination_diseases")
    @spellIds(abomDamage[0], abomDamage[1], abomDamage[2], abomDamage[3])
    struct AbominationDiseases
    {
        void on(ref SpellContext s, const ref TargetChecked e)
        {
            if (!e.target.isPlayer || e.target == s.ownerOf(e.caster))
                s.exclude();
        }
    }

    @spell("spell_icecrown_abomination_eat_ooze")
    @spellIds(eat[0], eat[1])
    struct EatOoze
    {
        enum float reach = 15; // Eat Ooze's first effect in SpellRadius.dbc.

        void on(ref SpellContext s, const ref CastChecked e)
        {
            EntityRef[1] nearby;
            if (!s.creaturesNearby(e.caster, puddle, reach, nearby[]))
                s.refuse();
        }

        void on(ref SpellContext s, const ref TargetChecked e)
        {
            if (e.effect != 0)
                return;
            if (e.target.entry != puddle)
            {
                s.exclude();
                return;
            }
            const from = s.location(e.caster);
            const distance = from.distanceSq(s.location(e.target));
            EntityRef[16] nearby;
            foreach (other; nearby[0 .. s.creaturesNearby(e.caster, puddle, reach, nearby[])])
                if (from.distanceSq(s.location(other)) < distance)
                {
                    s.exclude();
                    return;
                }
            s.keepAtMost(1);
        }

        void on(ref SpellContext s, const ref EffectHit e)
        {
            if (e.effect != 0 || e.target.entry != puddle)
                return;
            const stacks = s.auraStacks(e.target, grow);
            if (stacks <= 3)
                s.despawn(e.target);
            else
                s.setAuraStacks(e.target, grow, stacks - 3);
        }
    }
}
