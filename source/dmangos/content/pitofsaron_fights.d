/// The two forge phases, Krick's barrage and Rimefang's support above the quarry.
module dmangos.content.pitofsaron_fights;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    import dmangos.content.northrend_feats : featHolds, featLost;
    import dmangos.content.pitofsaron : icicleStruck, jaina, krick, sylvanas, dropRock, clearRocks, permafrost,
        krickSlain, ruleRimefang, markRimefang, readyTyrannus, tauntPlayers;

    private enum uint thrown = 68_788, coldBlade = 68_774, heroicBlade = 70_334, frozenMace = 68_785;
    private enum uint orb = 36_610, brand = 69_172, mark = 69_275;
    private enum Tag brandedDamage = tag!"pit_of_saron.branded_damage";
    private enum Tag showBarrage = tag!"pit_of_saron.show_barrage", stopBarrage = tag!"pit_of_saron.stop_barrage";
    private immutable Location northForge = Location(722.56, -234.16, 527.18, 2.16);
    private immutable Location southForge = Location(639.26, -210.12, 529.02, 0.52);
    private immutable Location ledge = Location(1017.30, 168.97, 642.93, 5.27);
    private immutable Location[8] circle = [Location(1047.87, 126.49, 665.05, 0.46),
        Location(1069.83, 138.38, 665.05, 1.86), Location(1063.04, 164.52, 665.05, 2.35),
        Location(1031.16, 195.14, 665.05, 3.01), Location(1019.09, 197.80, 665.05, 3.57),
        Location(967.62, 168.97, 665.05, 4.65), Location(969.12, 140.47, 665.05, 5.19),
        Location(1012.60, 142.50, 665.05, 0.23)];

    immutable SpellRule[] spellRules = [
        SpellRule(68_786, explicitTargetEffects: 7), SpellRule(70_336, explicitTargetEffects: 7),
        SpellRule(68_789, effectChances: [100, 0, 100]), SpellRule(70_851, effectChances: [100, 0, 100]),
        SpellRule(68_989, areaSeenFromCenter: true), SpellRule(70_434, areaSeenFromCenter: true),
        SpellRule(69_019, areaSeenFromCenter: true), SpellRule(69_425, areaSeenFromCenter: true),
        SpellRule(70_433, areaSeenFromCenter: true), SpellRule(70_827, areaSeenFromCenter: true),
        SpellRule(brand, observesCombatOutput: true), SpellRule(69_189, explicitTargetEffects: 1),
        SpellRule(69_190, explicitTargetEffects: 1),
    ];

    @creature("npc_wrath_forgemaster_garfrost")
    struct Garfrost
    {
        enum uint notToEleven = 12_993; // the criterion: no one with eleven stacks of Permafrost
        enum uint[2] chill = [68_786, 70_336];
        enum Step : ubyte { cold, throwRock, wave, freeze, forge }
        Schedule!Step steps;
        ubyte nextHealth, phase;
        bool reforging;

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            nextHealth = 66;
            me.zoneCombat();
            me.signalDungeon(featHolds, notToEleven);
            steps.every(Step.cold, 2.seconds, 3.seconds);
            steps.every(Step.throwRock, 8.seconds, 15.seconds);
        }

        void on(ref CreatureContext me, const ref Damaged e)
        {
            if (!nextHealth || !e.after || e.after > nextHealth || reforging)
                return;
            reforging = true;
            nextHealth -= 33;
            ++phase;
            me.interrupt();
            // "Axe too weak. Garfrost make better and crush you!" and "Garfrost tired of puny mortals. ..."
            me.sayText(phase == 1 ? 36_445 : 36_444);
            me.castSelf(68_771, triggered: true);
            me.melee(on: false);
            me.combatMovement(on: false);
            me.moveNow(phase == 1 ? northForge : southForge, 1);
            steps.after(Step.forge, 10.seconds);
        }

        void on(ref CreatureContext me, const ref MovementDone e)
        {
            if (reforging && e.point == 1)
                steps.after(Step.forge, 850.msecs);
        }

        void on(ref CreatureContext me, const ref CreatureCastFinished e)
        {
            if (e.spell == thrown && e.target.isPlayer)
                me.signalDungeon(dropRock, cast(int)e.target.guid);
        }

        private void forgeWeapon(ref CreatureContext me)
        {
            reforging = false;
            me.removeAura(me.self, me.heroic ? heroicBlade : coldBlade);
            if (phase == 1)
            {
                me.equip(49_345);
                me.castSelf(me.heroic ? heroicBlade : coldBlade, triggered: true);
                steps.every(Step.wave, 5.seconds, 11.seconds);
            }
            else
            {
                me.equip(49_344);
                me.castSelf(frozenMace, triggered: true);
                steps.cancel(Step.wave);
                steps.every(Step.freeze, 5.seconds, 13.seconds);
            }
            me.melee(on: true);
            me.combatMovement(on: true);
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.cold:
                me.signalDungeon(permafrost);
                EntityRef[5] players;
                foreach (player; players[0 .. me.playersNear(200, players[])])
                    foreach (spell; chill)
                        if (me.auraStacks(player, spell) >= 11)
                            me.signalDungeon(featLost, notToEleven);
                break;
            case Step.throwRock:
                if (!reforging)
                    if (const target = me.selectTarget(Pick.random, PickFilter.player))
                    {
                        me.sayText(37_438, target); // "%s hurls a massive saronite boulder at you!"
                        me.castSpell(thrown, target);
                    }
                break;
            case Step.wave: me.castSpell(68_778); break;
            case Step.freeze:
                if (const target = me.selectTarget(Pick.random, PickFilter.player))
                {
                    me.sayText(37_260, target); // "%s casts Deep Freeze at $n."
                    me.castSpell(70_381, target);
                }
                break;
            case Step.forge: forgeWeapon(me); break;
            }
        }

        private void clear(ref CreatureContext me)
        {
            steps.clear();
            me.signalDungeon(clearRocks);
            me.removeAura(me.self, me.heroic ? heroicBlade : coldBlade);
            me.removeAura(me.self, frozenMace);
            me.restoreEquipment();
            reforging = false;
            phase = nextHealth = 0;
        }

        void on(ref CreatureContext me, const ref Reset e) { clear(me); }
        void on(ref CreatureContext me, const ref Died e) { clear(me); }
    }

    @creature("npc_wrath_ick")
    struct Ick
    {
        enum Step : ubyte { kick, poison, pursuit, endPursuit, barrage, burst, resume }
        Schedule!Step steps;
        EntityRef rider, runner;
        EntityRef[] bombs;
        ubyte bursts;

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            rider = me.creatureNearby(krick, 45);
            me.zoneCombat();
            riderSays(me, 37_222); // "Our work must not be interrupted! Ick, take care of them!"
            steps.every(Step.kick, 5.seconds, 9.seconds);
            steps.every(Step.poison, 18.seconds, 29.seconds);
            steps.every(Step.pursuit, 30.seconds, 49.seconds);
            steps.every(Step.barrage, 44.seconds, 57.seconds);
            if (rider)
                me.attack(rider, e.enemy);
        }

        private void riderSays(ref CreatureContext me, const uint[] texts...)
        {
            if (rider)
                me.sayAs(rider, texts[me.random(cast(uint)texts.length)]);
        }

        void on(ref CreatureContext me, const ref KilledUnit e)
        {
            if (e.victim.isPlayer) // "We could probably use these parts." and "Arms and legs are in short supply! ..."
                riderSays(me, 37_223, 37_224);
        }

        private void beginBarrage(ref CreatureContext me)
        {
            riderSays(me, 36_538); // "Enough moving around! Hold still while I blow them all up!"
            riderSays(me, 36_550); // "%s begins rapidly conjuring explosive mines!"
            me.fixate(EntityRef.init);
            me.interrupt();
            me.melee(on: false);
            me.combatMovement(on: false);
            me.castSelf(69_263, triggered: true);
            if (rider)
                me.signal(rider, showBarrage);
            bursts = 4;
            steps.every(Step.burst, 500.msecs, 1500.msecs);
            steps.after(Step.resume, 9.seconds);
        }

        private void sendOrbs(ref CreatureContext me)
        {
            EntityRef[5] players;
            foreach (player; players[0 .. me.playersNear(75, players[])])
            {
                Location at;
                if (me.locationOf(player, at))
                {
                    at.x += cast(int)me.random(9) - 4;
                    at.y += cast(int)me.random(9) - 4;
                    if (const bomb = me.summon(orb, at, 9000))
                        bombs ~= bomb;
                }
            }
            if (!--bursts)
                steps.cancel(Step.burst);
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.kick:
                if (!bursts)
                    me.castSpell(69_021);
                break;
            case Step.poison:
                if (!bursts)
                {
                    riderSays(me, 36_537); // "Quickly! Poison them all while they're still close!"
                    me.sayText(36_531);    // "%s begins to unleash a toxic poison cloud!"
                    me.castSelf(68_989);
                }
                break;
            case Step.pursuit:
                runner = me.selectTarget(Pick.random, PickFilter.player | PickFilter.notVictim);
                if (runner)
                {
                    // "No, that one! That one! Get that one!", "I've changed my mind, ..." and "What are you attacking ..."
                    riderSays(me, 36_536, 37_225, 37_226);
                    me.sayText(36_529, runner); // "%s is chasing you. Run!"
                    me.castSpell(68_987, runner, triggered: true);
                    me.fixate(runner);
                    steps.after(Step.endPursuit, 10.seconds);
                }
                break;
            case Step.endPursuit:
                runner = EntityRef.init;
                me.fixate(EntityRef.init);
                break;
            case Step.barrage: beginBarrage(me); break;
            case Step.burst: sendOrbs(me); break;
            case Step.resume:
                me.removeAura(me.self, 69_263);
                me.melee(on: true);
                me.combatMovement(on: true);
                if (rider)
                    me.signal(rider, stopBarrage);
                break;
            }
        }

        private void clear(ref CreatureContext me)
        {
            steps.clear();
            foreach (bomb; bombs)
                me.despawn(bomb);
            bombs = null;
            me.fixate(EntityRef.init);
            me.combatMovement(on: true);
            me.melee(on: true);
            runner = EntityRef.init;
            bursts = 0;
        }

        void on(ref CreatureContext me, const ref Reset e)
        {
            clear(me);
            if (rider)
                me.signal(rider, stopBarrage);
        }

        void on(ref CreatureContext me, const ref Died e)
        {
            clear(me);
            if (rider)
                me.signal(rider, tag!"pit_of_saron.ick_defeated");
        }
    }

    @creature("npc_wrath_krick")
    struct Krick
    {
        enum Step : ubyte { bolt, waste }
        Schedule!Step steps;
        bool throwing;
        /// He pleads for his life; the leader who questions him is the one of the party's side, the other not there.
        static immutable Beat[] plea = [
            { at: 0, text: 36_841 },                    // "Wait! Stop! Don't kill me, please! I'll tell you everything!"
            { at: 7000, text: 36_845, by: sylvanas },   // "Why should the Banshee Queen spare your miserable life?"
            { at: 7000, text: 36_854, by: jaina },      // "I'm not so naive as to believe your appeal for clemency, ..."
            { at: 12_000, text: 36_842 },               // "What you seek is in the master's lair, ..."
            { at: 30_000, text: 36_846, by: sylvanas }, // "Frostmourne? The Lich King is never without his blade. ..."
            { at: 30_000, text: 36_856, by: jaina },    // "Frostmourne lies unguarded? Impossible!"
            { at: 35_000, text: 36_843 },               // "I swear it is true! Please, don't kill me!!"
            { at: 41_000, signal: tauntPlayers },
            { at: 46_000, spell: 69_413 },
            { at: 48_000, text: 36_844 },               // "Urg... no!!"
            { at: 51_000, signal: krickSlain, call: "perish" },
        ];
        Sequence!(plea, "plea") confession;

        void perish(ref CreatureContext me)
        {
            me.castSelf(71_308, triggered: true);
            me.despawn();
        }

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            steps.every(Step.bolt, 4.seconds, 6.seconds);
            steps.every(Step.waste, 11.seconds, 13.seconds);
        }

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id == showBarrage)
            {
                throwing = true;
                me.castSelf(69_012, triggered: true);
            }
            else if (e.id == stopBarrage)
            {
                throwing = false;
                me.removeAura(me.self, 69_012);
            }
            else if (e.id == tag!"pit_of_saron.ick_defeated")
            {
                steps.clear();
                me.interrupt();
                me.unitFlags(UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc);
                me.reactState(Reaction.passive);
                me.melee(on: false);
                me.combatMovement(on: false);
                confession.start();
            }
        }

        void on(ref CreatureContext me, Step step)
        {
            if (!throwing)
            {
                if (const target = me.selectTarget(Pick.random, PickFilter.player))
                    me.castSpell(step == Step.bolt ? 69_028 : 69_024, target);
            }
        }

        void on(ref CreatureContext me, const ref Reset e) { steps.clear(); }
    }

    @creature("npc_wrath_pit_of_saron_exploding_orb")
    struct ExplodingOrb
    {
        enum Step : ubyte { burst }
        Schedule!Step steps;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.unitFlags(UnitFlag.uninteractible | UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc);
            me.castSelf(69_017, triggered: true);
            me.castSelf(69_020, triggered: true);
            steps.after(Step.burst, 4700.msecs);
        }

        void on(ref CreatureContext me, Step step)
        {
            me.castSelf(69_019, triggered: true);
            me.despawn(750);
        }
    }

    @creature("npc_wrath_collapsing_icicle")
    struct CollapsingIcicle
    {
        enum Step : ubyte { fall }
        Schedule!Step steps;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.castSelf(69_428, triggered: true);
            steps.after(Step.fall, 2600.msecs);
        }

        void on(ref CreatureContext me, Step step) { me.castSelf(69_425, triggered: true); }

        void on(ref CreatureContext me, const ref SpellHitTarget e)
        {
            if ((e.spell == 69_425 || e.spell == 70_827) && e.target.isPlayer)
                me.signalDungeon(icicleStruck);
        }
    }

    @creature("npc_wrath_scourgelord_tyrannus")
    struct Tyrannus
    {
        enum Step : ubyte { smash, unholy, brandPlayer, clearBrand, marked }
        Schedule!Step steps;
        EntityRef branded;
        bool ready;

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id == readyTyrannus)
                ready = true;
            else if (e.id == brandedDamage && e.value > 0 && me.victim)
                me.castCustom(me.self, 69_189, me.victim, [e.value, 0, 0]);
        }

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            if (!ready)
                return;
            me.zoneCombat();
            steps.every(Step.smash, 8.seconds, 13.seconds);
            steps.every(Step.unholy, 12.seconds, 21.seconds);
            steps.every(Step.brandPlayer, 6.seconds, 12.seconds);
            steps.every(Step.marked, 11.seconds, 19.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.smash: me.castSpell(69_155); break;
            case Step.unholy:
                me.sayText(38_717); // "Power... overwhelming!"
                me.sayText(36_628); // "%s roars and swells with dark might!"
                me.castSelf(69_167);
                break;
            case Step.brandPlayer:
                branded = me.selectTarget(Pick.random, PickFilter.player | PickFilter.notVictim);
                if (branded)
                {
                    me.castSpell(brand, branded, triggered: true);
                    steps.after(Step.clearBrand, 8.seconds);
                }
                break;
            case Step.clearBrand:
                if (branded)
                    me.removeAura(branded, brand);
                branded = EntityRef.init;
                break;
            case Step.marked:
                if (const target = me.selectTarget(Pick.random, PickFilter.player))
                {
                    me.sayText(36_648);         // "Rimefang, destroy this fool!"
                    me.sayText(36_649, target); // "The frostwyrm Rimefang gazes at $n and readies an icy attack!"
                    me.castSpell(mark, target, triggered: true);
                    me.signalDungeon(markRimefang, cast(int)target.guid);
                }
                break;
            }
        }

        private void clear(ref CreatureContext me)
        {
            steps.clear();
            if (branded)
                me.removeAura(branded, brand);
            branded = EntityRef.init;
        }

        void on(ref CreatureContext me, const ref Reset e) { clear(me); }
        void on(ref CreatureContext me, const ref Died e) { clear(me); }
    }

    @spell("spell_wrath_tyrannus_overlords_brand") @spellIds(brand)
    struct OverlordsBrand
    {
        void on(ref SpellContext spell, const ref AuraCombatOutput e)
        {
            if (!spell.health(e.caster))
                return;
            import std.algorithm.comparison : min;

            const amount = min(cast(ulong)e.amount, cast(ulong)int.max);
            if (e.healing)
            {
                const restored = cast(int)min(amount * 11 / 2, cast(ulong)int.max);
                spell.castCustom(e.caster, 69_190, e.caster, [restored, 0, 0]);
            }
            else
                spell.signal(e.caster, brandedDamage, cast(int)amount);
        }
    }

    @creature("npc_wrath_pit_of_saron_rimefang")
    struct Rimefang
    {
        enum Step : ubyte { flight, blast, freeze }
        Schedule!Step steps;
        EntityRef marked;
        ubyte waypoint;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.flying(on: true);
        }

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id == ruleRimefang)
            {
                steps.clear();
                if (e.value)
                {
                    steps.every(Step.flight, 500.msecs, 4200.msecs);
                    steps.every(Step.blast, 10.seconds, 13.seconds);
                }
                else
                    me.moveNow(ledge, 1);
            }
            else if (e.id == markRimefang)
            {
                marked = EntityRef(cast(uint)e.value);
                steps.after(Step.freeze, 2.seconds);
            }
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.flight:
                me.moveNow(circle[waypoint++ % circle.length], 1);
                break;
            case Step.blast:
                EntityRef[5] players;
                const count = me.playersNear(120, players[]);
                if (count)
                    me.castSpell(69_232, players[me.random(cast(uint)count)], triggered: true);
                break;
            case Step.freeze:
                if (marked)
                {
                    me.castSpell(69_246, marked, triggered: true);
                    me.removeAura(marked, mark);
                }
                marked = EntityRef.init;
                break;
            }
        }
    }
}
