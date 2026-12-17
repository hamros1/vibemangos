/// The Assembly of Iron's shared pull, defeated members, and the abilities their deaths unlock.
module dmangos.content.ulduarassembly;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    import dmangos.content.ulduar : raidMode;
    import dmangos.content.ulduardeconstructor : xtState;
    import dmangos.scripting.encounter : between;

    package enum uint[3] assemblyMembers = [32_867, 32_927, 32_857];
    package enum Tag assemblyState = tag!"ulduar.assembly", assemblySurvivors = tag!"ulduar.assembly_survivors";
    private enum ubyte assemblyEncounterBit = 4;
    private enum uint assemblyCredit = 65_195;
    private enum Tag joinAssembly = tag!"ulduar.assembly_join", inspectPower = tag!"ulduar.assembly_supercharge",
        assemblyWipe = tag!"ulduar.assembly_reset", assemblyFallen = tag!"ulduar.assembly_fallen",
        assemblyPlayerDied = tag!"ulduar.assembly_player_died";
    private enum uint powerRune = 33_705, lightningElemental = 32_958, summoningRune = 33_051;
    private enum uint supercharge = 61_920, berserk = 47_008, highVoltage = 61_890;
    private enum uint[2] fusionPunch = [61_903, 63_493], staticDisruption = [61_911, 63_495];
    private enum uint[2] overwhelmingPower = [64_637, 61_888], lightningWhirl = [61_915, 63_483];
    private enum uint[2] chainLightning = [61_879, 63_479], overload = [61_869, 63_481];
    private enum uint[2] tendrils = [61_887, 63_486], runeOfDeath = [62_269, 63_490];
    private enum uint shieldOfRunes = 62_274, electricalCharge = 61_902, powerAura = 61_974;
    private enum uint summonAura = 62_019, shieldOfRunesLarger = 63_489, runicStrength = 62_277;
    private enum uint meltdown = 61_889;
    private enum uint[2] lightningBlast = [62_054, 63_491];

    immutable VoiceRule[] voiceRules = [
        VoiceRule(assemblyMembers[0], aggro: [34_321], kill: [34_322, 34_323]),
        VoiceRule(assemblyMembers[1], aggro: [34_328], kill: [34_329, 34_330]),
        VoiceRule(assemblyMembers[2], aggro: [34_314], kill: [34_315, 34_316]),
    ];

    immutable SpellRule[] spellRules = [
        SpellRule(supercharge, explicitTargetEffects: 0b111),
        SpellRule(lightningWhirl[0], pulsesOnCreature: true), SpellRule(lightningWhirl[1], pulsesOnCreature: true),
        SpellRule(tendrils[0], pulsesOnCreature: true), SpellRule(tendrils[1], pulsesOnCreature: true),
        SpellRule(powerAura, pulsesOnCreature: true), SpellRule(meltdown, harmsFriendsAround: true),
        SpellRule(overload[0], pulsesOnCreature: true), SpellRule(overload[1], pulsesOnCreature: true),
    ];

    package struct Assembly
    {
        private EntityRef[3] members;
        private EncounterState fight;
        private ubyte defeated;
        private bool resetting;
        package ubyte lastStanding = ubyte.max; /// which of the three outlived the others

        void restored(ref InstanceContext copy)
        {
            foreach (entry; assemblyMembers)
                if (!copy.entryKilled(entry))
                {
                    foreach (gone; assemblyMembers)
                        copy.respawnKilled(gone);
                    return;
                }
            defeated = 0b111;
            fight = EncounterState.done;
            copy.completeEncounter(assemblyEncounterBit);
        }

        void loaded(ref InstanceContext copy, const ref CreatureLoaded e)
        {
            if (e.summoned)
                return;
            foreach (i, entry; assemblyMembers)
                if (e.creature.entry == entry)
                    members[i] = e.creature;
        }

        bool signaled(ref InstanceContext copy, const ref Signal e)
        {
            import core.bitop : bsf, popcnt;
            import std.algorithm.searching : countUntil;

            const i = members[].countUntil(e.from);
            if (i < 0 || !e.from || fight == EncounterState.done)
                return false;
            switch (e.id)
            {
            case joinAssembly:
                if (fight == EncounterState.notStarted && !resetting)
                {
                    fight = EncounterState.inProgress;
                    foreach (member; members)
                        if (member && member != e.from)
                            copy.signal(member, joinAssembly, e.value);
                }
                return true;
            case assemblyFallen:
                if (fight != EncounterState.inProgress || defeated & (1u << i))
                    return true;
                defeated |= cast(ubyte)(1u << i);
                if (popcnt(defeated) == 2)
                    lastStanding = cast(ubyte) bsf(0b111 & ~defeated);
                if (defeated == 0b111)
                {
                    fight = EncounterState.done;
                    copy.completeEncounter(assemblyEncounterBit);
                    copy.creditSpell(assemblyCredit, e.from);
                    copy.bindPlayers();
                }
                else
                    foreach (k, member; members)
                        if (member && !(defeated & (1u << k)))
                            copy.signal(member, inspectPower);
                return true;
            case assemblyWipe:
                if (fight == EncounterState.inProgress)
                {
                    fight = EncounterState.notStarted;
                    resetting = true;
                    foreach (k, member; members)
                        if (defeated & (1u << k))
                            copy.respawnKilled(assemblyMembers[k]);
                        else if (member && member != e.from)
                            copy.signal(member, assemblyWipe);
                    defeated = 0;
                    lastStanding = ubyte.max;
                    resetting = false;
                    copy.checkpoint();
                }
                return true;
            default:
                return false;
            }
        }

        void playerDied(ref InstanceContext copy)
        {
            if (fight == EncounterState.inProgress && defeated == 0b110 && copy.alive(members[0]))
                copy.signal(members[0], assemblyPlayerDied);
        }

        bool asked(ref InstanceContext copy, const ref Asked e)
        {
            import core.bitop : popcnt;

            if (e.id == assemblyState)
                copy.answer(fight);
            else if (e.id == assemblySurvivors)
                copy.answer(3 - popcnt(defeated));
            else
                return false;
            return true;
        }

        @property bool defeatedAll() const { return fight == EncounterState.done; }
        @property bool engaged() const { return fight == EncounterState.inProgress; }
    }

    private mixin template CouncilMember(size_t index)
    {
        enum Step : ubyte { primary, secondary, third, tendrilsEnd, berserk, overloadEnd }
        Schedule!Step steps;
        EntityRef[] summons;
        ubyte empowered, mode;
        bool flying;

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            if (me.askDungeon(xtState) != EncounterState.done)
            {
                me.evade();
                return;
            }
            mode = cast(ubyte)(me.askDungeon(raidMode) & 1);
            me.signalDungeon(joinAssembly, cast(int) e.enemy.guid);
            me.zoneCombat();
            scheduleBase(me);
            steps.after(Step.berserk, 900.seconds); // (as the client's 62535 counts them)
        }

        private void scheduleBase(ref CreatureContext me)
        {
            static if (index == 0)
                me.castSelf(highVoltage, triggered: true);
            steps.after(Step.primary, index == 1 ? between(me, 16_000, 18_000) : 4.seconds);
            static if (index != 0)
                steps.after(Step.secondary, 11.seconds);
        }

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id == joinAssembly && !me.inCombat)
                me.attack(EntityRef(cast(uint) e.value));
            else if (e.id == assemblyWipe && me.inCombat)
                me.evade();
            else if (e.id == inspectPower && me.inCombat)
            {
                ++empowered;
                me.castSelf(supercharge, triggered: true);
                me.setHealthPercent(100);
                if (index == 0 || empowered == 2)
                    steps.after(empowered == 1 ? Step.secondary : Step.third, 7.seconds);
                else
                    steps.after(Step.third, 7.seconds);
            }
            static if (index == 0)
                if (e.id == assemblyPlayerDied && empowered == 2)
                {
                    me.castSelf(electricalCharge, triggered: true);
                    me.setHealthPercent(100);
                }
        }

        void on(ref CreatureContext me, Step step)
        {
            if (step == Step.berserk)
            {
                me.sayText(34_335); // "This meeting of the Assembly of Iron is adjourned!"
                me.castSelf(berserk, triggered: true);
                return;
            }
            if (me.casting && step != Step.tendrilsEnd)
            {
                steps.after(step, 500.msecs);
                return;
            }
            static if (index == 0)
                steelbreaker(me, step);
            else static if (index == 1)
                molgeim(me, step);
            else
                brundir(me, step);
        }

        private void steelbreaker(ref CreatureContext me, Step step)
        {
            switch (step)
            {
            case Step.primary:
                me.castSpell(fusionPunch[mode], me.victim);
                steps.after(step, 15.seconds);
                break;
            case Step.secondary:
                if (const target = me.selectTarget(Pick.farthest, PickFilter.player | PickFilter.notVictim))
                    me.castSpell(staticDisruption[mode], target);
                steps.after(step, 20.seconds);
                break;
            case Step.third:
                me.sayText(34_324); // "You seek the secrets of Ulduar? Then take them!"
                me.castSpell(overwhelmingPower[mode], me.victim, triggered: true);
                steps.after(step, mode ? 35.seconds : 60.seconds);
                break;
            default:
                break;
            }
        }

        private void molgeim(ref CreatureContext me, Step step)
        {
            switch (step)
            {
            case Step.primary:
                dropRune(me, powerRune, comrade(me), 37_000);
                steps.after(step, between(me, 32_000, 40_000));
                break;
            case Step.secondary:
                me.castSelf(shieldOfRunes);
                steps.after(step, 27.seconds);
                break;
            case Step.third:
                if (const target = me.selectTarget(Pick.random, PickFilter.player | PickFilter.notVictim))
                {
                    me.sayText(empowered == 1 ? 34_331 : 34_332); // "Decipher this!" or "Face the lightning's surge!"
                    if (empowered == 1)
                        me.castSpell(runeOfDeath[mode], target);
                    else
                        dropRune(me, summoningRune, target, 19_000);
                }
                steps.after(step, empowered == 1 ? 30.seconds : 20.seconds);
                break;
            default:
                break;
            }
        }

        /// One of the council still standing, himself among them.
        private EntityRef comrade(ref CreatureContext me)
        {
            EntityRef[3] standing;
            size_t count;
            foreach (entry; assemblyMembers)
            {
                const member = entry == me.self.entry ? me.self : me.creatureNearby(entry, 100);
                if (me.alive(member))
                    standing[count++] = member;
            }
            return count ? standing[me.random(cast(uint) count)] : me.self;
        }

        private void dropRune(ref CreatureContext me, uint entry, EntityRef target, uint ms)
        {
            Location at;
            if (me.locationOf(target, at))
                if (const rune = me.summon(entry, at, ms))
                    summons ~= rune;
        }

        private void brundir(ref CreatureContext me, Step step)
        {
            switch (step)
            {
            case Step.primary:
                me.castSpell(chainLightning[mode], me.victim);
                steps.after(step, between(me, 3000, 6000));
                break;
            case Step.secondary:
                me.sayText(34_004); // "%s begins to Overload!"
                me.sayText(33_962); // "Stand still and stare into the light!"
                me.castSelf(overload[mode]);
                if (me.askDungeon(assemblySurvivors) > 1)
                {
                    me.deathPrevention(on: true); // (while it gathers, and another of them lives)
                    steps.after(Step.overloadEnd, 500.msecs);
                }
                steps.after(step, 34.seconds);
                break;
            case Step.overloadEnd: me.deathPrevention(on: false); break;
            case Step.third:
                if (empowered == 1)
                {
                    me.castSelf(lightningWhirl[mode]);
                    steps.after(step, 20.seconds);
                }
                else
                    startTendrils(me);
                break;
            case Step.tendrilsEnd:
                me.removeAura(me.self, tendrils[mode]);
                me.fixate(EntityRef.init);
                me.flying(on: false);
                me.tauntImmunity(on: false);
                me.melee(on: true);
                flying = false;
                steps.after(Step.primary, 3.seconds);
                steps.after(Step.secondary, 9.seconds);
                steps.after(Step.third, 38.seconds);
                break;
            default:
                break;
            }
        }

        private void startTendrils(ref CreatureContext me)
        {
            flying = true;
            me.sayText(34_317); // "Let the storm clouds rise and rain down death from above!"
            me.flying(on: true);
            me.melee(on: false);
            me.tauntImmunity(on: true);
            me.castSelf(tendrils[mode], triggered: true);
            if (const target = me.selectTarget(Pick.random, PickFilter.player | PickFilter.notVictim))
                me.fixate(target);
            steps.cancel(Step.primary);
            steps.cancel(Step.secondary);
            steps.after(Step.tendrilsEnd, 24.seconds);
        }

        void on(ref CreatureContext me, const ref Reset e)
        {
            reset(me);
            me.signalDungeon(assemblyWipe);
        }

        void on(ref CreatureContext me, const ref Died e)
        {
            // What each says with others to carry on, and as the last of the three.
            enum uint[2][3] farewells = [[34_325, 34_326], [34_333, 34_334], [34_318, 34_319]];
            const last = me.askDungeon(assemblySurvivors) <= 1;
            me.sayText(farewells[index][last]);
            if (!last)
                me.suppressBodyLoot();
            reset(me);
            me.signalDungeon(assemblyFallen);
        }

        private void reset(ref CreatureContext me)
        {
            steps.clear();
            foreach (rune; summons)
                me.despawn(rune);
            summons = null;
            me.deathPrevention(on: false);
            empowered = 0;
            if (flying)
            {
                flying = false;
                me.flying(on: false);
                me.tauntImmunity(on: false);
                me.fixate(EntityRef.init);
                me.melee(on: true);
            }
            me.removeAura(me.self, supercharge);
        }
    }

    @creature("boss_wrath_steelbreaker")
    struct Steelbreaker { mixin CouncilMember!0; }

    @creature("boss_wrath_runemaster_molgeim")
    struct RunemasterMolgeim { mixin CouncilMember!1; }

    @creature("boss_wrath_stormcaller_brundir")
    struct StormcallerBrundir { mixin CouncilMember!2; }

    /// Shield of Runes: all its absorb used up, the damage it took makes Molgeim the stronger. Stolen or run out: not.
    @spell("spell_wrath_molgeim_shield_of_runes") @spellIds(shieldOfRunes, shieldOfRunesLarger)
    struct ShieldOfRunes
    {
        void on(ref SpellContext s, const ref AuraEnded e)
        {
            if (e.spent && s.health(e.target))
                s.castSpell(e.target, runicStrength, e.target);
        }
    }

    @creature("npc_wrath_assembly_rune_of_power")
    struct RuneOfPower
    {
        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.unitFlags(UnitFlag.notAttackable | UnitFlag.uninteractible);
            me.castSelf(powerAura, triggered: true);
        }
    }

    @creature("npc_wrath_assembly_summoning_rune")
    struct SummoningRune
    {
        enum Step : ubyte { arc }
        Schedule!Step steps;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.unitFlags(UnitFlag.notAttackable | UnitFlag.uninteractible);
            me.castSelf(summonAura, triggered: true);
            steps.every(Step.arc, 2.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            EntityRef[25] nearby;
            const count = me.playersNear(75, nearby[]);
            if (count)
                me.summon(lightningElemental, me.location, 14_000, nearby[me.random(cast(uint) count)]);
        }
    }

    @creature("npc_wrath_assembly_lightning_elemental")
    struct LightningElemental
    {
        enum Step : ubyte { contact }
        Schedule!Step steps;

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            me.melee(on: false);
            steps.every(Step.contact, 400.msecs);
        }

        void on(ref CreatureContext me, Step step)
        {
            if (me.victim && me.distanceTo(me.victim) <= 3)
            {
                me.castSelf(lightningBlast[me.askDungeon(raidMode) != 0], triggered: true);
                me.despawn(1);
            }
        }
    }
}
