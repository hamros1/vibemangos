/// Freya, her six reinforcement waves, the elders and their gifts.
module dmangos.content.ulduarfreya;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    import dmangos.content.ulduar : raidMode;
    import dmangos.content.ulduarkologarn : kologarnState;

    package enum uint freyaEntry = 32_906;
    package enum Tag freyaState = tag!"ulduar.freya", killedElders = tag!"ulduar.freya_elders";
    package enum Tag freyaHard = tag!"ulduar.freya_hard";
    package enum uint[3] elders = [32_915, 32_914, 32_913];
    private enum Tag addKilled = tag!"ulduar.freya_add_killed", giftHealed = tag!"ulduar.freya_gift_healed";
    private enum uint attuned = 62_519, tree = 33_228, spore = 33_215, lasher = 32_918, conservator = 33_203;
    private enum uint bomb = 34_129, bombObject = 194_902, sunBeam = 33_170, unstableBeam = 33_050;
    private enum uint giftVisual = 62_579, grip = 62_532;
    private enum uint[3] trio = [33_202, 32_919, 32_916];
    private enum uint[3] essence = [62_385, 62_386, 62_387];
    private enum uint[3] reduceAttunement = [62_524, 62_521, 62_525];
    private enum uint[2] touch = [62_528, 62_892], sunlight = [62_623, 62_872], tremor = [62_437, 62_859];
    private enum uint[2] fuse = [64_587, 64_650], roots = [62_438, 62_861];

    immutable SpellRule[] spellRules = [
        SpellRule(sunlight[0], explicitTargetEffects: 1), SpellRule(sunlight[1], explicitTargetEffects: 1),
        SpellRule(tremor[0], pulsesOnCreature: true), SpellRule(tremor[1], pulsesOnCreature: true),
        SpellRule(fuse[0], pulsesOnCreature: true), SpellRule(fuse[1], pulsesOnCreature: true),
        SpellRule(62_521, explicitTargetEffects: 1), SpellRule(62_524, explicitTargetEffects: 1),
        SpellRule(62_525, explicitTargetEffects: 1),
    ];

    @creature("boss_wrath_freya")
    struct Freya
    {
        enum Step
            : ubyte { wave, gift, light, beam, tremor, roots, bombs, firstTrio, secondTrio, berserk, victory, leave }
        struct Elementals
        {
            EntityRef[3] members;
            Location at;
            ubyte deadMask;
        }
        Schedule!Step steps;
        EntityRef[] adds;
        Elementals[] packs;
        ubyte mode, elderMask, waveNumber;
        ubyte[3] order;
        uint doses;
        bool finished;

        void on(ref CreatureContext me, const ref Spawned e) { me.deathPrevention(on: true); }

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            if (finished || me.askDungeon(kologarnState) != EncounterState.done)
            {
                me.evade();
                return;
            }
            mode = cast(ubyte)(me.askDungeon(raidMode) & 1);
            elderMask = cast(ubyte)(7 & ~me.askDungeon(killedElders));
            doses = 150;
            me.signalDungeon(freyaState, EncounterState.inProgress);
            me.castSelf(attuned, triggered: true);
            me.castSelf(touch[mode], triggered: true);
            foreach (i, spell; essence)
                if (elderMask & (1u << i))
                    me.castSelf(spell, triggered: true);
            chooseOrder(me);
            me.zoneCombat();
            steps.every(Step.wave, 10.seconds, 60.seconds);
            steps.every(Step.gift, 25.seconds, 26.seconds);
            steps.every(Step.light, 9.seconds, 12.seconds);
            if (elderMask & 1)
                steps.every(Step.beam, 15.seconds, 25.seconds);
            if (elderMask & 2)
                steps.every(Step.tremor, 24.seconds, 25.seconds);
            if (elderMask & 4)
                steps.every(Step.roots, 19.seconds, 24.seconds);
            steps.after(Step.berserk, 600.seconds);
        }

        private void chooseOrder(ref CreatureContext me)
        {
            order = [0, 1, 2];
            foreach (i; 0 .. 2)
            {
                const next = i + me.random(3 - i);
                const swap = order[i];
                order[i] = order[next];
                order[next] = swap;
            }
        }

        void on(ref CreatureContext me, const ref Damaged e)
        {
            if (!finished && !doses && e.after == 0 && me.inCombat)
            {
                finished = true;
                steps.clear();
                steps.after(Step.victory, 1.msecs);
            }
        }

        private void nextWave(ref CreatureContext me)
        {
            if (waveNumber == 3)
                chooseOrder(me);
            final switch (cast(Wave)order[waveNumber % 3])
            {
            case Wave.lashers:
                foreach (i; 0 .. 10)
                    bringAdd(me, lasher, nearby(me, 12));
                break;
            case Wave.conservator:
                bringAdd(me, conservator, nearby(me, 12));
                break;
            case Wave.trio:
                auto pack = Elementals(at: nearby(me, 12));
                foreach (i, entry; trio)
                {
                    auto at = pack.at;
                    at.x += (cast(int)i - 1) * 3;
                    pack.members[i] = bringAdd(me, entry, at);
                }
                packs ~= pack;
                break;
            }
            if (++waveNumber == 6)
            {
                steps.cancel(Step.wave);
                steps.every(Step.bombs, 7.seconds, 12.seconds);
            }
        }
        private enum Wave : ubyte { lashers, conservator, trio }

        private Location nearby(ref CreatureContext me, uint radius)
        {
            auto at = me.location;
            at.x += cast(int)me.random(radius * 2 + 1) - cast(int)radius;
            at.y += cast(int)me.random(radius * 2 + 1) - cast(int)radius;
            return at;
        }

        private EntityRef bringAdd(ref CreatureContext me, uint entry, Location at)
        {
            const add = me.summon(entry, at);
            if (add)
            {
                adds ~= add;
                if (const player = me.selectTarget(Pick.random, PickFilter.player))
                    me.attack(add, player);
            }
            return add;
        }

        void on(ref CreatureContext me, const ref Signal e)
        {
            import std.algorithm.searching : canFind;

            if (!me.inCombat || finished)
                return;
            if (e.id == giftHealed && e.from.entry == tree)
            {
                me.setOwnHealth(me.maxHealth);
                return;
            }
            if (e.id != addKilled || !adds.canFind(e.from))
                return;
            switch (e.from.entry)
            {
            case lasher: removeDoses(me, 0, 2); return;
            case conservator: removeDoses(me, 1, 25); return;
            default: break;
            }
            foreach (wave, ref pack; packs)
                foreach (i, add; pack.members)
                    if (add == e.from && !(pack.deadMask & (1u << i)))
                    {
                        if (!pack.deadMask)
                            steps.after(wave == 0 ? Step.firstTrio : Step.secondTrio, 12.seconds);
                        pack.deadMask |= cast(ubyte)(1u << i);
                        if (pack.deadMask == 7)
                            removeDoses(me, 2, 30);
                        return;
                    }
        }

        private void removeDoses(ref CreatureContext me, ubyte which, uint count)
        {
            doses -= count < doses ? count : doses;
            me.castCustom(me.self, reduceAttunement[which], me.self, [cast(int)doses, 0, 0]);
        }

        private void restoreTrio(ref CreatureContext me, size_t wave)
        {
            auto pack = &packs[wave];
            if (pack.deadMask == 7)
                return;
            foreach (i, entry; trio)
                if (pack.deadMask & (1u << i))
                {
                    auto at = pack.at;
                    at.x += (cast(int)i - 1) * 3;
                    pack.members[i] = bringAdd(me, entry, at);
                }
            pack.deadMask = 0;
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.wave: nextWave(me); break;
            case Step.gift:
                if (const gift = me.summon(tree, nearby(me, 20), 16_000))
                    adds ~= gift;
                break;
            case Step.light:
                if (const player = me.selectTarget(Pick.random, PickFilter.player))
                    me.castSpell(sunlight[mode], player);
                break;
            case Step.beam:
                Location at;
                if (const player = me.selectTarget(Pick.random, PickFilter.player))
                    if (me.locationOf(player, at))
                        me.summon(sunBeam, at, 10_000);
                break;
            case Step.tremor: me.castSelf(tremor[mode]); break;
            case Step.roots:
                if (const player = me.selectTarget(Pick.random, PickFilter.player))
                    me.castAs(player, roots[mode], player, triggered: true);
                break;
            case Step.bombs: placeBombs(me); break;
            case Step.firstTrio: restoreTrio(me, 0); break;
            case Step.secondTrio: restoreTrio(me, 1); break;
            case Step.berserk: me.castSelf(47_008, triggered: true); break;
            case Step.victory:
                clearWave(me);
                me.signalDungeon(freyaHard, elderMask);
                me.signalDungeon(freyaState, EncounterState.done);
                me.unitFlags(UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc);
                me.evade();
                steps.after(Step.leave, 15.seconds);
                break;
            case Step.leave: me.despawn(); break;
            }
        }

        private void placeBombs(ref CreatureContext me)
        {
            EntityRef[25] nearby;
            foreach (player; nearby[0 .. me.playersNear(75, nearby[])])
            {
                Location at;
                if (me.locationOf(player, at))
                {
                    me.summonObject(bombObject, at, 9);
                    if (const seed = me.summon(bomb, at, 10_000))
                        adds ~= seed;
                }
            }
        }

        void on(ref CreatureContext me, const ref Reset e)
        {
            if (finished)
                return;
            steps.clear();
            clearWave(me);
            foreach (spell; essence)
                me.removeAura(me.self, spell);
            me.removeAura(me.self, attuned);
            me.removeAura(me.self, touch[mode]);
            waveNumber = 0;
            me.signalDungeon(freyaState, EncounterState.notStarted);
        }

        private void clearWave(ref CreatureContext me)
        {
            foreach (add; adds)
                me.despawn(add);
            adds = null;
            packs = null;
        }
    }

    @spell("spell_ulduar_attunement")
    @spellIds(attuned, reduceAttunement[0], reduceAttunement[1], reduceAttunement[2])
    struct Attunement
    {
        void on(ref SpellContext s, const ref AuraApplied e)
        {
            if (s.spellId == attuned)
                s.setAuraStacks(e.target, attuned, 150);
        }
        void on(ref SpellContext s, const ref EffectHit e)
        {
            if (s.spellId != attuned && e.target.entry == freyaEntry)
            {
                s.consume();
                s.setAuraStacks(e.target, attuned, cast(uint)e.value);
            }
        }
    }

    private mixin template FreyaAdd(uint regular, uint secondary = 0)
    {
        enum Step : ubyte { castFirst, castSecond }
        Schedule!Step steps;

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            static if (regular)
                steps.every(Step.castFirst, 3.seconds, 7.seconds);
            static if (secondary)
                steps.every(Step.castSecond, 7.seconds, 10.seconds);
        }
        void on(ref CreatureContext me, Step step) { me.castSpell(step == Step.castFirst ? regular : secondary); }

        void on(ref CreatureContext me, const ref Died e)
        {
            static if (regular == 62_608)
                me.castSelf((me.askDungeon(raidMode) & 1) ? 62_937 : 62_598, triggered: true);
            if (const boss = me.creatureNearby(freyaEntry, 110))
                me.signal(boss, addKilled);
        }
        void on(ref CreatureContext me, const ref Reset e) { steps.clear(); }
    }

    @creature("npc_wrath_detonating_lasher")
    struct DetonatingLasher { mixin FreyaAdd!62_608; }
    @creature("npc_wrath_ancient_water_spirit")
    struct WaterSpirit { mixin FreyaAdd!62_654; }
    @creature("npc_wrath_storm_lasher")
    struct StormLasher { mixin FreyaAdd!(62_648, 62_649); }
    @creature("npc_wrath_snaplasher")
    struct Snaplasher
    {
        mixin FreyaAdd!0 common;
        alias on = common.on;
        void on(ref CreatureContext me, const ref Damaged e) { me.castSelf(62_664, triggered: true); }
    }

    @creature("npc_wrath_ancient_conservator")
    struct Conservator
    {
        mixin FreyaAdd!62_589 common;
        alias on = common.on;
        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.castSelf(grip, triggered: true);
            auto at = me.location;
            foreach (i; 0 .. 8)
            {
                at.x += cast(int)me.random(15) - 7;
                at.y += cast(int)me.random(15) - 7;
                me.summon(spore, at, 26_000);
            }
        }
    }

    @creature("npc_wrath_healthy_spore")
    struct Spore
    {
        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.castSelf(62_538, triggered: true);
            me.castSelf(64_321, triggered: true);
        }
    }

    @creature("npc_wrath_eonar_s_gift")
    struct Gift
    {
        enum Step : ubyte { bloom }
        Schedule!Step steps;
        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.castSelf(giftVisual, triggered: true);
            steps.after(Step.bloom, 12.seconds);
        }
        void on(ref CreatureContext me, Step step)
        {
            if (const boss = me.creatureNearby(freyaEntry, 110))
                me.signal(boss, giftHealed);
            me.castSelf(62_584, triggered: true);
            me.despawn(1000);
        }
    }

    private mixin template DelayedGround(uint visual, uint hit, uint delay)
    {
        enum Step : ubyte { explode }
        Schedule!Step steps;
        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            static if (visual)
                me.castSelf(visual, triggered: true);
            steps.after(Step.explode, delay.seconds);
        }
        void on(ref CreatureContext me, Step step)
        {
            me.castSelf(hit, triggered: true);
            me.despawn(1000);
        }
    }

    @creature("npc_wrath_nature_bomb")
    struct Bomb { mixin DelayedGround!(0, 64_587, 8); }
    @creature("npc_wrath_sun_beam")
    struct SunBeam { mixin DelayedGround!(62_216, 62_217, 8); }
    @creature("npc_wrath_unstable_sun_beam")
    struct UnstableBeam { mixin DelayedGround!(62_211, 62_217, 8); }

    private mixin template Elder(uint first, uint second)
    {
        enum Step : ubyte { castFirst, castSecond }
        Schedule!Step steps;
        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            steps.every(Step.castFirst, 6.seconds, 12.seconds);
            steps.every(Step.castSecond, 13.seconds, 20.seconds);
        }
        void on(ref CreatureContext me, Step step)
        {
            if (step == Step.castFirst)
                me.castSelf(first);
            else if (const player = me.selectTarget(Pick.random, PickFilter.player))
                me.castSpell(second, player);
        }
        void on(ref CreatureContext me, const ref Reset e) { steps.clear(); }
    }

    @creature("boss_wrath_elder_brightleaf")
    struct Brightleaf { mixin Elder!(62_239, 62_207); }
    @creature("boss_wrath_elder_ironbranch")
    struct Ironbranch { mixin Elder!(62_713, 62_283); }
    @creature("boss_wrath_elder_stonebark")
    struct Stonebark { mixin Elder!(62_337, 62_325); }
}
