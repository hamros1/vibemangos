/// Ignis, the firing of the iron constructs, and the Slag Pot.
module dmangos.content.ulduarignis;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    import dmangos.content.raidfeats : featMark;
    import dmangos.content.ulduarfeats : UlduarFeat;
    import dmangos.content.ulduar : raidMode;

    package enum uint ignisEntry = 33_118, ironConstruct = 33_121;
    package enum Tag ignisState = tag!"ulduar.ignis";
    private enum Tag awaken = tag!"ulduar.ignite_construct", cooling = tag!"ulduar.construct_reset",
        heated = tag!"ulduar.construct_heat", shattered = tag!"ulduar.construct_shattered",
        unmade = tag!"ulduar.construct_unmade";
    private enum uint scorchPatch = 33_221, scorch = 62_546, jets = 62_680, jetsLarge = 63_472, awakenVisual = 62_488;
    private enum uint slagPot = 62_717, slagPotLarge = 63_477, grab = 62_711, slagImbued = 62_836;
    private enum uint slagBurn = 65_722, slagBurnLarge = 65_723, slagImbuedLarge = 63_536;
    private enum uint heat = 65_667, molten = 62_373, brittle = 62_382, brittleLarge = 67_114, shatter = 62_383;
    private enum uint killConstructs = 65_109;
    private enum uint strength = 64_473, berserk = 47_008;

    immutable VoiceRule[] voiceRules = [
        VoiceRule(ignisEntry, aggro: [34_306], kill: [34_311, 34_312], death: [34_313]),
    ];

    immutable SpellRule[] spellRules = [
        SpellRule(slagPot, effectChances: [0, 100, 0]),
        SpellRule(slagPotLarge, effectChances: [0, 100, 0]),
        SpellRule(grab, explicitTargetEffects: 1),
        SpellRule(jets, effectRadius: [100, 100, 100]),
        SpellRule(jetsLarge, effectRadius: [100, 100, 100]),
    ];

    @creature("boss_wrath_ignis_the_furnace_master")
    struct Ignis
    {
        enum Step : ubyte { jets, scorch, constructs, pot, burn, spill, berserk }
        Schedule!Step steps;
        EntityRef prisoner;
        EntityRef[] constructs, fires;
        ubyte potTicks;
        bool largeRaid;

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            largeRaid = (me.askDungeon(raidMode) & 1) != 0;
            me.signalDungeon(ignisState, EncounterState.inProgress);
            me.zoneCombat();
            steps.every(Step.jets, 20.seconds, 33.seconds);
            steps.every(Step.scorch, 9.seconds, 25.seconds);
            steps.every(Step.pot, 30.seconds, 35.seconds);
            steps.every(Step.constructs, 15.seconds, largeRaid ? 30.seconds : 40.seconds);
            steps.after(Step.berserk, 480.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            if (me.casting && step <= Step.pot)
            {
                enum uint[4] intervals = [33, 25, 40, 35];
                steps.every(step, 500.msecs, (step == Step.constructs && largeRaid ? 30 : intervals[step]).seconds);
                return;
            }
            final switch (step)
            {
            case Step.jets:
                me.sayText(33_465); // "%s begins to cast Flame Jets!"
                me.castSelf(largeRaid ? jetsLarge : jets);
                break;
            case Step.scorch:
                Location at;
                if (me.locationOf(me.victim, at))
                {
                    if (const patch = me.summon(scorchPatch, at, 45_000))
                        fires ~= patch;
                    me.sayOneOf(34_309, 34_310); // "Let the inferno consume you!" and "BURN! ..."
                    me.castSpell(scorch, me.victim);
                }
                break;
            case Step.constructs: lightConstruct(me); break;
            case Step.pot:
                const target = me.selectTarget(Pick.random, PickFilter.player | PickFilter.notVictim);
                if (!target)
                    break;
                me.castAs(target, grab, me.self, triggered: true);
                if (me.vehicleOf(target) == me.self)
                {
                    prisoner = target;
                    potTicks = 0;
                    me.sayText(34_308); // "I will burn away your impurities!"
                    me.castSpell(largeRaid ? slagPotLarge : slagPot, prisoner, triggered: true);
                    steps.every(Step.burn, 1.seconds);
                    steps.after(Step.spill, 10.seconds);
                }
                break;
            case Step.burn:
                if (!me.alive(prisoner))
                    emptyPot(me, survived: false);
                else if (me.vehicleOf(prisoner) == me.self)
                {
                    me.castSpell(largeRaid ? slagBurnLarge : slagBurn, prisoner, triggered: true);
                    ++potTicks;
                }
                break;
            case Step.spill: emptyPot(me, survived: potTicks >= 9); break;
            case Step.berserk:
                me.sayText(33_871); // "LET IT BE FINISHED!"
                me.castSelf(berserk, triggered: true);
                break;
            }
        }

        private void lightConstruct(ref CreatureContext me)
        {
            import std.algorithm.searching : canFind;

            EntityRef[24] nearby, ready;
            size_t count;
            foreach (actor; nearby[0 .. me.creaturesNearby(ironConstruct, 145, nearby[])])
                if (!constructs.canFind(actor))
                    ready[count++] = actor;
            if (!count)
                return;
            const actor = ready[me.random(cast(uint) count)];
            const target = me.selectTarget(Pick.random, PickFilter.player);
            if (target)
            {
                constructs ~= actor;
                me.sayText(34_307); // "Arise, soldiers of the iron crucible! The Makers' will be done!"
                me.castSpell(awakenVisual, actor, triggered: true);
                me.signal(actor, awaken, cast(int) target.guid);
                me.castSelf(strength, triggered: true);
            }
        }

        void on(ref CreatureContext me, const ref Signal e)
        {
            import std.algorithm.mutation : remove;
            import std.algorithm.searching : countUntil;

            if (e.id != shattered)
                return;
            const at = constructs.countUntil(e.from);
            if (at < 0)
                return;
            constructs = constructs.remove(at);
            me.removeAura(me.self, strength);
            foreach (actor; constructs)
                if (me.alive(actor))
                    me.castSelf(strength, triggered: true);
        }

        private void emptyPot(ref CreatureContext me, bool survived)
        {
            if (!prisoner)
                return;
            steps.cancel(Step.burn);
            steps.cancel(Step.spill);
            me.removeAura(me.self, grab);
            me.removeAura(prisoner, largeRaid ? slagPotLarge : slagPot);
            if (survived && me.alive(prisoner))
                me.castAs(prisoner, largeRaid ? slagImbuedLarge : slagImbued, prisoner, triggered: true);
            prisoner = EntityRef.init;
        }

        private void clearForge(ref CreatureContext me)
        {
            steps.clear();
            emptyPot(me, survived: false);
            foreach (fire; fires)
                me.despawn(fire);
            foreach (actor; constructs)
                if (me.alive(actor))
                    me.signal(actor, cooling);
            constructs = null;
            fires = null;
            me.removeAura(me.self, strength);
        }

        void on(ref CreatureContext me, const ref Reset e)
        {
            clearForge(me);
            me.signalDungeon(ignisState, EncounterState.notStarted);
        }

        void on(ref CreatureContext me, const ref Died e)
        {
            me.castSelf(killConstructs, triggered: true);
            EntityRef[24] near;
            foreach (actor; near[0 .. me.creaturesNearby(ironConstruct, 300, near[])])
                me.signal(actor, unmade);
            clearForge(me);
            me.signalDungeon(ignisState, EncounterState.done);
        }
    }

    @creature("npc_wrath_iron_construct")
    struct IronConstruct
    {
        enum Step : ubyte { cool, shatterNow }
        Schedule!Step steps;
        EntityRef forge;
        ubyte temperature;
        bool active, liquid, breakable, breaking;

        void on(ref CreatureContext me, const ref Spawned e) { dormant(me); }

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id == awaken && e.from.entry == ignisEntry && !active)
            {
                forge = e.from;
                active = true;
                me.unitFlags(UnitFlag.notAttackable | UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc, set: false);
                me.reactState(Reaction.defensive);
                me.attack(EntityRef(cast(uint) e.value));
            }
            else if (e.id == heated && e.from.entry == scorchPatch && active && !liquid && !breakable)
            {
                me.castSelf(heat, triggered: true);
                if (++temperature == 10)
                {
                    liquid = true;
                    me.removeAura(me.self, heat);
                    me.castSelf(molten, triggered: true);
                    steps.every(Step.cool, 400.msecs);
                }
            }
            else if (e.id == unmade && e.from.entry == ignisEntry)
            {
                steps.clear();
                me.deathPrevention(on: false);
                me.die();
            }
            else if (e.id == cooling && e.from == forge)
            {
                dormant(me);
                me.evade();
            }
        }

        void on(ref CreatureContext me, Step step)
        {
            if (step == Step.shatterNow)
            {
                me.castSelf(shatter, triggered: true);
                me.signalDungeon(featMark, UlduarFeat.constructShattered);
                me.deathPrevention(on: false);
                me.die();
            }
            else if (me.inWater())
            {
                steps.cancel(Step.cool);
                liquid = false;
                breakable = true;
                me.removeAura(me.self, molten);
                me.castSelf(brittle, triggered: true);
            }
        }

        void on(ref CreatureContext me, const ref Damaged e)
        {
            const shell = me.askDungeon(raidMode) & 1 ? brittleLarge : brittle;
            if (!breaking && breakable && e.amount >= 5000 && me.hasAura(me.self, shell))
            {
                breaking = true;
                me.deathPrevention(on: true);
                steps.after(Step.shatterNow, 1.msecs);
            }
        }

        void on(ref CreatureContext me, const ref Died e)
        {
            if (forge)
                me.signal(forge, shattered);
        }

        void on(ref CreatureContext me, const ref Reset e)
        {
            if (me.askDungeon(ignisState) != EncounterState.inProgress)
                dormant(me);
        }

        private void dormant(ref CreatureContext me)
        {
            active = liquid = breakable = breaking = false;
            temperature = 0;
            steps.clear();
            me.deathPrevention(on: false);
            me.removeAura(me.self, heat);
            me.removeAura(me.self, molten);
            me.removeAura(me.self, brittle);
            me.removeAura(me.self, brittleLarge);
            me.unitFlags(UnitFlag.notAttackable | UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc);
            me.reactState(Reaction.passive);
        }
    }

    /// Scorch, the cone's and the burning ground's: not for the one in the Slag Pot.
    @spell("spell_wrath_ignis_scorch") @spellIds(62_553, 63_473, 62_549, 63_475)
    struct ScorchBlast
    {
        void on(ref SpellContext s, const ref TargetChecked e)
        {
            if (s.hasAura(e.target, slagPot) || s.hasAura(e.target, slagPotLarge))
                s.exclude();
        }
    }

    @creature("npc_wrath_scorch")
    struct GroundScorch
    {
        enum Step : ubyte { pulse }
        Schedule!Step steps;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.unitFlags(UnitFlag.notAttackable | UnitFlag.uninteractible);
            steps.every(Step.pulse, 1.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            me.castSelf(me.askDungeon(raidMode) & 1 ? 63_475 : 62_549, triggered: true);
            EntityRef[16] constructs;
            foreach (actor; constructs[0 .. me.creaturesNearby(ironConstruct, 6, constructs[])])
                me.signal(actor, heated);
        }
    }
}
