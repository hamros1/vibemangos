/// Auriaya, the Sanctum Sentry pack, and the Feral Defender's lives.
module dmangos.content.ulduarauriaya;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;
import core.time : Duration;

static if (isWotlk)
{
    import dmangos.content.ulduar : raidMode;
    import dmangos.content.ulduarkologarn : kologarnState;

    package enum uint auriayaEntry = 33_515;
    package enum Tag auriayaState = tag!"ulduar.auriaya";
    private enum Tag engagePack = tag!"ulduar.sentry_engage", dismissPack = tag!"ulduar.sentry_reset";
    private enum uint sentry = 34_014, defender = 34_035, swarm = 34_034, essence = 34_098;
    private enum uint terror = 64_386, pack = 64_381, feralEssence = 64_455, berserk = 26_662;
    private enum uint[2] sonic = [64_422, 64_688], sentinelBlast = [64_389, 64_678];
    private enum uint[2] pounce = [64_666, 64_374], defenderPounce = [64_478, 64_669], rush = [64_496, 64_674];
    private enum uint[2] seeping = [64_458, 64_676];
    private enum uint ripFlesh = 64_375;

    immutable VoiceRule[] voiceRules = [
        VoiceRule(auriayaEntry, aggro: [34_341], kill: [34_354, 34_355]),
    ];

    immutable SpellRule[] spellRules = [
        SpellRule(sentinelBlast[0], pulsesOnCreature: true), SpellRule(sentinelBlast[1], pulsesOnCreature: true),
        SpellRule(seeping[0], pulsesOnCreature: true), SpellRule(seeping[1], pulsesOnCreature: true),
        SpellRule(pack, explicitTargetEffects: 1),
    ];

    @creature("boss_wrath_auriaya")
    struct Auriaya
    {
        enum Step : ubyte { screech, fear, blast, callDefender, swarm, berserk }
        Schedule!Step steps;
        EntityRef guardian;
        EntityRef[] cats;
        ubyte mode;

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            if (me.askDungeon(kologarnState) != EncounterState.done)
            {
                me.evade();
                return;
            }
            mode = cast(ubyte)(me.askDungeon(raidMode) & 1);
            me.signalDungeon(auriayaState, EncounterState.inProgress);
            me.zoneCombat();
            EntityRef[4] pack;
            foreach (cat; pack[0 .. me.creaturesNearby(sentry, 45, pack[])])
                me.signal(cat, engagePack, cast(int) e.enemy.guid);
            steps.every(Step.screech, 8.seconds, 24.seconds);
            steps.every(Step.fear, 27.seconds, 35.seconds);
            steps.every(Step.swarm, 22.seconds, 40.seconds);
            steps.after(Step.callDefender, 60.seconds);
            steps.after(Step.berserk, 600.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.screech: announce(me, step, sonic[mode], 24.seconds); break;
            case Step.fear:
                if (announce(me, step, terror, 35.seconds))
                {
                    me.sayText(34_450); // "%s begins to cast Terrifying Screech."
                    steps.after(Step.blast, 2100.msecs); // as the fear's cast ends: hers to interrupt
                }
                break;
            case Step.blast: announce(me, step, sentinelBlast[mode]); break;
            case Step.callDefender:
                me.sayText(34_162); // "%s begins to activate the Feral Defender!"
                guardian = me.summon(defender, me.location, 0, me.victim);
                break;
            case Step.swarm:
                callSwarm(me);
                break;
            case Step.berserk:
                me.sayText(34_358); // "You waste my time!"
                me.castSelf(berserk, triggered: true);
                break;
            }
        }

        /// A cast with its cast bar, half a second later if another is under way; then each `interval`, if it has one.
        private bool announce(ref CreatureContext me, Step step, uint spell, Duration interval = Duration.zero)
        {
            const begun = !me.casting && me.castSelf(spell) == ActionResult.ok;
            if (!begun && interval > Duration.zero)
                steps.every(step, 500.msecs, interval);
            else if (!begun)
                steps.after(step, 500.msecs);
            return begun;
        }

        private void callSwarm(ref CreatureContext me)
        {
            Location at;
            const target = me.selectTarget(Pick.random, PickFilter.player | PickFilter.notVictim);
            if (!target || !me.locationOf(target, at))
                return;
            foreach (i; 0 .. (mode ? 8 : 5))
            {
                at.x += (i & 1) ? 2 : -1;
                at.y += (i & 2) ? -2 : 1;
                if (const cat = me.summon(swarm, at, 25_000, target))
                    cats ~= cat;
            }
        }

        void on(ref CreatureContext me, const ref Reset e)
        {
            clearBattle(me);
            me.signalDungeon(auriayaState, EncounterState.notStarted);
            EntityRef[4] pack;
            foreach (cat; pack[0 .. me.creaturesNearby(sentry, 90, pack[])])
                me.signal(cat, dismissPack);
        }

        void on(ref CreatureContext me, const ref Died e)
        {
            clearBattle(me);
            me.signalDungeon(auriayaState, EncounterState.done);
        }

        private void clearBattle(ref CreatureContext me)
        {
            steps.clear();
            if (guardian)
                me.despawn(guardian);
            guardian = EntityRef.init;
            foreach (cat; cats)
                me.despawn(cat);
            cats = null;
        }
    }

    @creature("boss_wrath_sanctum_sentry")
    struct Sentry
    {
        enum Step : ubyte { pack, pounce, rip }
        Schedule!Step steps;

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.from.entry != auriayaEntry)
                return;
            if (e.id == engagePack)
                me.attack(EntityRef(cast(uint) e.value));
            else if (e.id == dismissPack && me.inCombat)
                me.evade();
        }

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            steps.every(Step.pack, 2.seconds);
            steps.every(Step.pounce, 1.seconds, 21.seconds);
            steps.every(Step.rip, 5.seconds, 12.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            if (step == Step.pounce)
            {
                if (me.victim && me.distanceTo(me.victim) > 8)
                    me.castSpell(pounce[me.askDungeon(raidMode) != 0], me.victim);
            }
            else if (step == Step.rip)
                me.castSpell(ripFlesh);
            else
            {
                EntityRef[4] nearby;
                foreach (cat; nearby[0 .. me.creaturesNearby(sentry, 20, nearby[])])
                    me.castSpell(pack, cat, triggered: true);
            }
        }

        void on(ref CreatureContext me, const ref Reset e) { steps.clear(); }
    }

    @creature("boss_wrath_feral_defender")
    struct FeralDefender
    {
        enum Step : ubyte { pounce, rush, fall, revive }
        Schedule!Step steps;
        ubyte lives = 9, mode;
        bool fallen;

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            mode = cast(ubyte)(me.askDungeon(raidMode) & 1);
            me.zoneCombat();
            for (ubyte i; i < lives; ++i)
                me.castSelf(feralEssence, triggered: true);
            attackTimers();
        }

        private void attackTimers()
        {
            steps.every(Step.pounce, 3.seconds, 15.seconds);
            steps.every(Step.rush, 8.seconds, 12.seconds);
        }

        void on(ref CreatureContext me, const ref Damaged e)
        {
            if (e.after != 0 || lives <= 1 || fallen)
                return;
            fallen = true;
            me.deathPrevention(on: true);
            steps.after(Step.fall, 1.msecs);
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.pounce: attackRaid(me, defenderPounce[mode]); break;
            case Step.rush: attackRaid(me, rush[mode]); break;
            case Step.fall:
                --lives;
                steps.clear();
                me.unitFlags(UnitFlag.notAttackable | UnitFlag.uninteractible);
                me.combatMovement(on: false);
                me.melee(on: false);
                me.summon(essence, me.location, 0);
                steps.after(Step.revive, 30.seconds);
                break;
            case Step.revive:
                me.removeAura(me.self, feralEssence);
                for (ubyte i; i < lives; ++i)
                    me.castSelf(feralEssence, triggered: true);
                me.setHealthPercent(100);
                me.unitFlags(UnitFlag.notAttackable | UnitFlag.uninteractible, set: false);
                me.deathPrevention(on: false);
                me.combatMovement(on: true);
                me.melee(on: true);
                fallen = false;
                attackTimers();
                break;
            }
        }

        private void attackRaid(ref CreatureContext me, uint spell)
        {
            if (const target = me.selectTarget(Pick.random, PickFilter.player))
                me.castSpell(spell, target, triggered: true);
        }

        void on(ref CreatureContext me, const ref Died e)
        {
            me.summon(essence, me.location, 0);
        }
    }

    @creature("npc_wrath_auriaya_seeping_essence_stalker")
    struct SeepingEssence
    {
        enum Step : ubyte { cleanup }
        Schedule!Step steps;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.unitFlags(UnitFlag.notAttackable | UnitFlag.uninteractible);
            me.castSelf(seeping[me.askDungeon(raidMode) != 0], triggered: true);
            steps.every(Step.cleanup, 2.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            if (me.askDungeon(auriayaState) != EncounterState.inProgress)
                me.despawn(1);
        }
    }

    @spell("spell_ulduar_sonic_screech")
    @spellIds(sonic[0], sonic[1])
    struct SonicScreech
    {
        void on(ref SpellContext s, const ref TargetChecked e)
        {
            if (!e.target.isPlayer)
                s.exclude();
        }

        void on(ref SpellContext s, const ref EffectDamage e)
        {
            if (e.targets > 1)
                s.setAmount(e.value / cast(int) e.targets);
        }
    }
}
