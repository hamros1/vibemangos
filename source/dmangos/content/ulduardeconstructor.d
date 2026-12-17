/// XT-002, its exposed heart, and the scrapyard's repair and demolition bots.
module dmangos.content.ulduardeconstructor;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    import dmangos.content.raidfeats : featMark;
    import dmangos.content.ulduarfeats : UlduarFeat;
    import dmangos.content.ulduar : leviathanState, raidMode;

    package enum uint xtEntry = 33_293;
    package enum Tag xtState = tag!"ulduar.xt_002", xtHardMode = tag!"ulduar.xt_002_hard_mode";
    private enum Tag heartOpened = tag!"ulduar.xt_002_heart_opened", heartDamage = tag!"ulduar.xt_002_heart_damage",
        heartClosed = tag!"ulduar.xt_002_heart_closed", repairXT = tag!"ulduar.xt_002_repair",
        repairTarget = tag!"ulduar.xt_002_repair_target";
    private enum uint heartEntry = 33_329, toyPile = 33_337, scrapbot = 33_343, pummeller = 33_344, boombot = 33_346;
    private enum uint voidZone = 34_001, lifeSpark = 34_004;
    private enum uint exposedHeart = 63_849, heartOverload = 62_789, heartTether = 64_799;
    private enum uint[2] heartbreak = [65_737, 64_193];
    private enum uint tantrum = 62_776, tantrumTick = 62_775, berserk = 26_662, scrapRepair = 62_832;
    private enum uint[2] light = [63_018, 65_121], gravity = [63_024, 64_234];
    private enum uint voidVisual = 64_469, consumption = 64_208, staticCharged = 64_227, shock = 64_230;

    immutable VoiceRule[] voiceRules = [
        VoiceRule(xtEntry, aggro: [33_508], kill: [33_509, 33_510], death: [33_511]),
    ];

    immutable SpellRule[] spellRules = [
        SpellRule(tantrum, pulsesOnCreature: true),
        SpellRule(light[0], explicitTargetEffects: 0b11), SpellRule(light[1], explicitTargetEffects: 0b11),
        SpellRule(gravity[0], explicitTargetEffects: 0b101), SpellRule(gravity[1], explicitTargetEffects: 0b101),
        SpellRule(staticCharged, pulsesOnCreature: true),
    ];

    @creature("boss_wrath_xt_002_deconstructor")
    struct Deconstructor
    {
        enum Step : ubyte { light, gravity, tantrum, toys, closeHeart, berserk }
        Schedule!Step steps;
        EntityRef heart;
        EntityRef[] bots;
        uint injury;
        ubyte nextThreshold = 75, mode;
        bool open, hard, toysCalled;

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            if (me.askDungeon(leviathanState) != EncounterState.done)
            {
                me.evade();
                return;
            }
            mode = cast(ubyte)(me.askDungeon(raidMode) & 1);
            me.signalDungeon(xtState, EncounterState.inProgress);
            me.zoneCombat();
            scheduleWeapons();
            steps.after(Step.berserk, 600.seconds);
        }

        private void scheduleWeapons()
        {
            const interval = mode ? 16.seconds : 20.seconds;
            steps.every(Step.light, 9.seconds, interval);
            steps.every(Step.gravity, 16.seconds, interval);
            steps.every(Step.tantrum, 32.seconds, 60.seconds);
        }

        void on(ref CreatureContext me, const ref Damaged e)
        {
            if (!open && !hard && nextThreshold && e.after <= nextThreshold)
                expose(me);
        }

        private void expose(ref CreatureContext me)
        {
            if (!me.passengerIn(me.self, 0))
                me.refillVehicleAccessories(me.self);
            const actor = me.passengerIn(me.self, 0);
            if (actor.entry != heartEntry || me.moveVehicleAccessory(me.self, 0, 1) != ActionResult.ok)
                return;
            heart = actor;
            open = true;
            injury = 0;
            toysCalled = false;
            nextThreshold -= 25;
            me.interrupt();
            me.unitFlags(UnitFlag.notAttackable | UnitFlag.uninteractible);
            me.rooted(on: true);
            me.melee(on: false);
            me.combatMovement(on: false);
            foreach (step; [Step.light, Step.gravity, Step.tantrum])
                steps.cancel(step);
            me.signal(heart, heartOpened);
            me.sayText(33_446); // "So tired. I will rest for just a moment!"
            me.sayText(33_447); // "%s's heart is exposed and leaking energy."
            steps.every(Step.toys, 2.seconds, 12.seconds);
            steps.after(Step.closeHeart, 30.seconds);
        }

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id == heartDamage && open && e.from == heart)
                injury += cast(uint) e.value;
            else if (e.id == repairXT && e.from.entry == scrapbot && me.inCombat)
            {
                me.sayText(33_856); // "%s consumes a scrap bot to repair himself!"
                me.castSelf(scrapRepair, triggered: true);
                me.signalDungeon(featMark, UlduarFeat.repairedXT);
            }
        }

        void on(ref CreatureContext me, const ref SummonedDied e)
        {
            if (!open || e.summoned != heart)
                return;
            if (e.gone)
                close(me);
            else
            {
                hard = true;
                nextThreshold = 0;
                me.sayText(34_023); // "%s's heart is severed from his body."
                close(me);
                me.castSelf(heartbreak[mode], triggered: true);
                me.setHealthPercent(100);
                me.signalDungeon(xtHardMode, 1);
            }
        }

        private void close(ref CreatureContext me)
        {
            hideHeart(me);
            open = false;
            steps.cancel(Step.closeHeart);
            steps.cancel(Step.toys);
            me.unitFlags(UnitFlag.notAttackable | UnitFlag.uninteractible, set: false);
            me.rooted(on: false);
            me.melee(on: true);
            me.combatMovement(on: true);
            if (!hard)
                me.sayText(33_448); // "I'm ready to play!"
            if (!hard && injury)
            {
                const remaining = me.healthOf(me.self);
                me.setOwnHealth(remaining > injury ? remaining - injury : 1);
            }
            scheduleWeapons();
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.light: castOnRaidMember(me, light[mode]); break;
            case Step.gravity: castOnRaidMember(me, gravity[mode]); break;
            case Step.tantrum:
                if (me.casting || me.castSelf(tantrum) != ActionResult.ok)
                    steps.every(Step.tantrum, 500.msecs, 60.seconds);
                else
                {
                    me.sayText(33_453); // "NO! NO! NO! NO! NO!"
                    me.sayText(33_454); // "%s begins to cause the earth to quake."
                }
                break;
            case Step.toys:
                if (!toysCalled)
                    me.say(-3_900_007); // "Time for a new game! My old toys will fight my new toys!"
                toysCalled = true;
                launchBots(me);
                break;
            case Step.closeHeart: close(me); break;
            case Step.berserk:
                me.sayText(33_512); // "I'm tired of these toys. I don't want to play anymore!"
                me.castSelf(berserk, triggered: true);
                break;
            }
        }

        private void castOnRaidMember(ref CreatureContext me, uint spell)
        {
            if (const target = me.selectTarget(Pick.random, PickFilter.player | PickFilter.notVictim))
                me.castSpell(spell, target, triggered: true);
        }

        private void launchBots(ref CreatureContext me)
        {
            EntityRef[4] piles;
            const count = me.creaturesNearby(toyPile, 185, piles[]);
            if (!count)
                return;
            foreach (i; 0 .. (mode ? 4 : 2))
            {
                const pile = piles[me.random(cast(uint) count)];
                Location at;
                if (!me.locationOf(pile, at))
                    continue;
                foreach (j; 0 .. 3)
                {
                    at.x += 1.6f;
                    if (const bot = me.summon(scrapbot, at, 45_000))
                    {
                        me.signal(bot, repairTarget);
                        bots ~= bot;
                    }
                }
                at.y += 3;
                const target = me.selectTarget(Pick.random, PickFilter.player);
                if (const bot = me.summon(i & 1 ? pummeller : boombot, at, 45_000, target))
                    bots ~= bot;
            }
        }

        void on(ref CreatureContext me, const ref Reset e)
        {
            clearBattle(me);
            me.signalDungeon(xtState, EncounterState.notStarted);
            me.signalDungeon(xtHardMode, 0);
        }

        void on(ref CreatureContext me, const ref Died e)
        {
            clearBattle(me);
            me.signalDungeon(xtState, EncounterState.done);
        }

        private void clearBattle(ref CreatureContext me)
        {
            steps.clear();
            hideHeart(me);
            foreach (bot; bots)
                me.despawn(bot);
            bots = null;
            EntityRef[25] nearby;
            foreach (entry; [lifeSpark, voidZone])
                foreach (left; nearby[0 .. me.creaturesNearby(entry, 150, nearby[])])
                    me.despawn(left);
            nextThreshold = 75;
            open = hard = false;
            me.removeAura(me.self, heartbreak[mode]);
            me.rooted(on: false);
            me.melee(on: true);
            me.combatMovement(on: true);
            me.unitFlags(UnitFlag.notAttackable | UnitFlag.uninteractible, set: false);
        }

        private void hideHeart(ref CreatureContext me)
        {
            if (heart && me.alive(heart))
            {
                me.signal(heart, heartClosed);
                me.moveVehicleAccessory(me.self, 1, 0);
            }
            heart = EntityRef.init;
        }
    }

    /// "Deals $s1% damage every $t1 sec": a tenth of all its victim's health, whatever it has left.
    @spell("spell_wrath_xt_tympanic_tantrum") @spellIds(tantrumTick)
    struct TympanicTantrum
    {
        void on(ref SpellContext s, const ref EffectDamage e) { s.setAmount(s.maxHealth(e.target) / 10); }
    }

    @creature("boss_wrath_heart_of_the_deconstructor")
    struct ExposedHeart
    {
        EntityRef chassis;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.melee(on: false);
            me.rooted(on: true);
        }

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.from.entry != xtEntry)
                return;
            if (e.id == heartClosed && e.from == chassis)
            {
                chassis = EntityRef.init;
                foreach (aura; [exposedHeart, heartOverload])
                    me.removeAura(me.self, aura);
                me.removeOwnAura(e.from, heartTether);
                me.unitFlags(UnitFlag.notAttackable | UnitFlag.uninteractible);
                return;
            }
            if (e.id != heartOpened)
                return;
            chassis = e.from;
            me.setHealthPercent(100);
            me.unitFlags(UnitFlag.notAttackable | UnitFlag.uninteractible, set: false);
            me.castSelf(exposedHeart, triggered: true);
            me.castSelf(heartOverload, triggered: true);
            me.castSpell(heartTether, chassis, triggered: true);
        }

        void on(ref CreatureContext me, const ref Damaged e)
        {
            if (chassis)
                me.signal(chassis, heartDamage, cast(int) e.amount);
        }
    }

    @creature("npc_wrath_xs_013_scrapbot")
    struct Scrapbot
    {
        enum Step : ubyte { approach }
        Schedule!Step steps;
        EntityRef chassis;

        void on(ref CreatureContext me, const ref Spawned e) { me.reactState(Reaction.passive); }

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id == repairTarget && e.from.entry == xtEntry)
            {
                chassis = e.from;
                me.follow(chassis, 1, 0);
                steps.every(Step.approach, 500.msecs);
            }
        }

        void on(ref CreatureContext me, Step step)
        {
            if (!me.alive(chassis))
                me.despawn(1);
            else if (me.distanceTo(chassis) < 4)
            {
                me.signal(chassis, repairXT);
                me.despawn(1);
            }
        }
    }

    @creature("npc_wrath_xm_024_pummeller")
    struct Pummeller
    {
        enum Step : ubyte { smash, trample, uppercut }
        Schedule!Step steps;

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            steps.every(Step.smash, 3.seconds, 11.seconds);
            steps.every(Step.trample, 5.seconds, 13.seconds);
            steps.every(Step.uppercut, 9.seconds, 14.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            enum uint[3] attacks = [8374, 5568, 10_966];
            me.castSpell(attacks[step], me.victim);
        }
    }

    @creature("npc_wrath_xe_321_boombot")
    struct Boombot
    {
        enum Step : ubyte { explode }
        Schedule!Step steps;
        bool primed;

        void on(ref CreatureContext me, const ref Damaged e)
        {
            if (!primed && e.after <= 50)
            {
                primed = true;
                me.deathPrevention(on: true);
                steps.after(Step.explode, 1.msecs);
            }
        }

        void on(ref CreatureContext me, Step step)
        {
            me.signalDungeon(featMark, UlduarFeat.boombotBurst);
            me.castSelf(62_834, triggered: true);
            me.deathPrevention(on: false);
            me.die();
        }
    }

    @spell("spell_ulduar_xt_bombs")
    @spellIds(light[0], light[1], gravity[0], gravity[1])
    struct XT002Bombs
    {
        void on(ref SpellContext s, const ref AuraEnded e)
        {
            if (e.effect != 0 || !e.expired || !e.target.isPlayer || !s.inCombat(e.caster)
                || !(s.hasAura(e.caster, heartbreak[0]) || s.hasAura(e.caster, heartbreak[1])))
                return;
            const entry = s.spellId == light[0] || s.spellId == light[1] ? lifeSpark : voidZone;
            s.summon(entry, s.location(e.target), entry == lifeSpark ? 0 : 180_000);
        }
    }

    @creature("npc_wrath_life_spark")
    struct LifeSpark
    {
        enum Step : ubyte { shock }
        Schedule!Step steps;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.castSelf(staticCharged, triggered: true);
            me.zoneCombat();
            steps.every(Step.shock, 3.seconds, 8.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            if (me.victim)
                me.castSpell(shock, me.victim, triggered: true);
        }
    }

    @creature("npc_wrath_void_zone")
    struct VoidZone
    {
        enum Step : ubyte { pulse }
        Schedule!Step steps;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.unitFlags(UnitFlag.notAttackable | UnitFlag.uninteractible);
            me.castSelf(voidVisual, triggered: true);
            steps.every(Step.pulse, 1.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            if (me.askDungeon(xtState) != EncounterState.inProgress)
                me.despawn(1);
            else
                me.castSelf(consumption, triggered: true);
        }
    }
}
