/// Skadi's rush, Grauf's flight and frost lanes, and the harpooners in the passage.
module dmangos.content.utgardepinnacle_skadi;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    import dmangos.content.northrend_feats : featHolds, featLost, timeFeat;
    import dmangos.content.utgardepinnacle : skadi, harpoonWindow, launch, raidSize;

    private enum uint warrior = 26_690, doctor = 26_691, harpooner = 26_692, worldTrigger = 22_515;
    private enum uint graufDisplay = 27_043, cloudRight = 47_592, cloudLeft = 47_590;
    private enum uint frostRight = 47_594, frostLeft = 47_574;
    private immutable int[3] breathLines = [-3_900_002, -3_900_003, -3_900_004]; // (no broadcast texts: `script_text`)
    private immutable Location start = Location(343.02f, -507.32f, 104.57f, 0);
    private immutable Location launchEnd = Location(481.39f, -511.04f, 107.75f, 3.14f);
    private immutable Location waveDoor = Location(477.66f, -484.56f, 104.82f, 4.67f);

    immutable SpellRule[] spellRules = [
        SpellRule(48_642, explicitTargetEffects: 1), SpellRule(frostRight, explicitTargetEffects: 1),
        SpellRule(frostLeft, explicitTargetEffects: 1), SpellRule(50_228, pulsesOnCreature: true),
    ];

    immutable VoiceRule[] voiceRules = [
        VoiceRule(skadi, kill: [31_461, 31_462], death: [31_463]),
    ];

    @creature("npc_wrath_skadi_the_ruthless")
    struct Skadi
    {
        enum uint lovesToSkadi = 7595; // the criterion: Grauf brought down in one pass
        enum Phase : ubyte { idle, flight, launcher, landing, ground }
        enum Step : ubyte { pass, leave, wave, frost, land, watch, throwSpear, crush, spin }
        Schedule!Step steps;
        Phase phase;
        EntityRef[] troops, ice;
        ubyte hits, passHits, waves, frostTicks;
        bool right, heroic;

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            if (phase != Phase.idle)
                return;
            heroic = me.askDungeon(raidSize) != 0;
            me.signalDungeon(featLost, lovesToSkadi);
            me.signalDungeon(timeFeat, 17_726); // Lodi Dodi We Loves the Skadi
            phase = Phase.flight;
            me.sayText(31_454);
            me.mount(graufDisplay);
            me.flying(on: true);
            me.holdCombat(on: true);
            me.combatMovement(on: false);
            me.melee(on: false);
            me.unitFlags(UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc);
            me.moveNow(launchEnd, 1);
            me.zoneCombat();
            steps.every(Step.wave, 1.seconds, 12.seconds);
            steps.every(Step.watch, 3.seconds);
        }

        void on(ref CreatureContext me, const ref MovementDone e)
        {
            if (e.point == 1 && phase == Phase.flight)
            {
                phase = Phase.launcher;
                passHits = 0;
                me.signalDungeon(harpoonWindow, 1);
                me.sayText(27_809); // "Skadi the Ruthless is within range of the harpoon launchers!"
                steps.after(Step.leave, 10.seconds);
            }
            else if (e.point == 2 && phase == Phase.flight)
                steps.after(Step.pass, 5.seconds);
            else if (e.point == 3 && phase == Phase.landing)
                ground(me);
        }

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id != launch || phase != Phase.launcher)
                return;
            ++passHits;
            if (++hits < 3)
                return;
            if (passHits == hits)
                me.signalDungeon(featHolds, lovesToSkadi);
            fall(me);
        }

        private void fall(ref CreatureContext me)
        {
            phase = Phase.landing;
            me.sayText(31_459);
            me.signalDungeon(harpoonWindow, 0);
            foreach (step; [Step.pass, Step.leave, Step.wave, Step.frost])
                steps.cancel(step);
            foreach (actor; ice)
                me.despawn(actor);
            ice = null;
            Location at = launchEnd;
            at.z = waveDoor.z;
            me.moveNow(at, 3);
            steps.after(Step.land, 2.seconds);
        }

        private void ground(ref CreatureContext me)
        {
            steps.cancel(Step.land);
            phase = Phase.ground;
            me.mount(0);
            me.flying(on: false);
            me.unitFlags(UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc, set: false);
            me.combatMovement(on: true);
            me.melee(on: true);
            me.zoneCombat();
            if (!me.victim)
            {
                EntityRef[1] players;
                if (me.playersNear(55, players[]))
                    me.attack(players[0]);
            }
            steps.every(Step.throwSpear, 6.seconds, 12.seconds);
            steps.every(Step.crush, 9.seconds, 14.seconds);
            steps.every(Step.spin, 16.seconds, 22.seconds);
        }

        private void summonWave(ref CreatureContext me)
        {
            const count = waves ? 3 : 7;
            EntityRef[1] players;
            const target = me.victim
                ? me.victim : me.playersNear(185, players[]) ? players[0] : EntityRef.init;
            if (!target)
                return;
            foreach (i; 0 .. count)
            {
                Location at = waveDoor;
                at.x -= waves ? (i * 3) : (i * 15);
                at.y -= 24 + (i & 1) * 5;
                const entry = i == 0 || (!waves && i == 4) ? harpooner : i % 3 == 2 ? doctor : warrior;
                if (const actor = me.summon(entry, at, 0, target))
                    troops ~= actor;
            }
            if (waves < ubyte.max)
                ++waves;
        }

        private void beginBreath(ref CreatureContext me)
        {
            foreach (actor; ice)
                me.despawn(actor);
            ice = null;
            right = me.random(2) != 0;
            frostTicks = 8;
            foreach (i; 0 .. 7)
            {
                Location at = start;
                at.x += 18 * i;
                at.y = right ? -507.0f : -515.0f;
                if (const cloud = me.summon(worldTrigger, at, 8000))
                {
                    ice ~= cloud;
                    me.castAs(cloud, right ? cloudRight : cloudLeft, cloud, triggered: true);
                }
            }
            steps.every(Step.frost, 1.seconds);
        }

        private void frostLane(ref CreatureContext me)
        {
            if (!frostTicks || !--frostTicks)
            {
                steps.cancel(Step.frost);
                return;
            }
            EntityRef[5] players;
            foreach (player; players[0 .. me.playersNear(180, players[])])
            {
                Location at;
                if (me.locationOf(player, at) && at.x >= 330 && at.x <= 489 && at.y > -523 && at.y < -502
                    && (at.y >= -511) == right)
                    me.castSpell(right ? frostRight : frostLeft, player, triggered: true);
            }
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.pass:
                steps.cancel(Step.frost);
                me.moveNow(launchEnd, 1);
                break;
            case Step.leave:
                phase = Phase.flight;
                me.signalDungeon(harpoonWindow, 0);
                me.sayText(20_774); // "%s takes a deep breath!"
                me.say(breathLines[me.random(breathLines.length)]);
                beginBreath(me);
                me.moveNow(start, 2);
                break;
            case Step.wave: summonWave(me); break;
            case Step.frost: frostLane(me); break;
            case Step.land: ground(me); break;
            case Step.throwSpear:
                if (const player = me.selectTarget(Pick.random, PickFilter.player | PickFilter.notVictim))
                {
                    me.castSpell(heroic ? 59_331 : 50_255, player);
                    me.castAs(player, heroic ? 59_334 : 50_258, player, triggered: true);
                }
                break;
            case Step.crush: me.castSpell(50_234); break;
            case Step.spin: me.castSelf(50_228); break;
            case Step.watch:
                EntityRef[1] players;
                if (!me.playersNear(185, players[]))
                {
                    me.holdCombat(on: false);
                    me.evade();
                }
                break;
            }
        }

        private void clear(ref CreatureContext me)
        {
            steps.clear();
            foreach (group; [troops, ice])
                foreach (actor; group)
                    me.despawn(actor);
            troops = ice = null;
            me.signalDungeon(harpoonWindow, 0);
        }

        void on(ref CreatureContext me, const ref Reset e)
        {
            clear(me);
            phase = Phase.idle;
            hits = waves = frostTicks = 0;
            me.mount(0);
            me.flying(on: false);
            me.unitFlags(UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc, set: false);
            me.combatMovement(on: true);
            me.melee(on: true);
        }

        void on(ref CreatureContext me, const ref Died e) { clear(me); }
    }

    @creature("npc_wrath_ymirjar_warrior", "npc_wrath_ymirjar_witch_doctor", "npc_wrath_ymirjar_harpooner")
    struct Ymirjar
    {
        enum Step : ubyte { strike, slow }
        Schedule!Step steps;
        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            steps.every(Step.strike, 3.seconds, 7.seconds);
            steps.every(Step.slow, 7.seconds, 11.seconds);
        }
        void on(ref CreatureContext me, Step step)
        {
            if (me.self.entry == harpooner)
                me.castSpell(step == Step.strike && !me.inMeleeReach(me.victim) ? 49_091 : 49_092);
            else if (me.self.entry == doctor)
                me.castSpell(step == Step.strike ? 49_084 : 49_089);
            else
                me.castSpell(step == Step.strike ? 48_640 : 48_639);
        }
        void on(ref CreatureContext me, const ref Reset e) { steps.clear(); }
    }
}
