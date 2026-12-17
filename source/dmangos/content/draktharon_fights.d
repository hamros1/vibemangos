/// The consuming undead, Novos's defenders, King Dred, and Tharon'ja's two forms.
module dmangos.content.draktharon_fights;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;
import dmangos.scripting.encounter : between;

static if (isWotlk)
{
    import dmangos.content.northrend_feats : featHolds, featLost;
    import dmangos.content.draktharonkeep : trollgore, novos, shieldRaised, breakCrystal, crystalsLeft;

    private enum uint invader = 27_709, secondInvader = 27_753, handler = 26_627;
    private enum uint[3] undead = [27_597, 27_598, 27_600];
    private enum uint[2] raptors = [26_628, 26_641];
    private enum uint gift = 52_509, decay = 49_356, returnFlesh = 53_463, fleshDisplay = 27_073;
    private enum uint consume = 49_380, consumeNormal = 49_381, consumeHeroic = 59_805;
    private enum Tag consumed = tag!"draktharon.consume_victim";
    private immutable Location incoming = Location(-379.11, -817.27, 59.78, 1.61);
    private immutable Location landing = Location(-378.54, -717.40, 28.67, 4.64);
    private immutable Location[2] entrances = [Location(-252.37, -669.31, 26.72, 2.88),
        Location(-263.64, -662.14, 26.50, 2.57)];

    immutable SpellRule[] spellRules = [SpellRule(consumeNormal, explicitTargetEffects: 0b11),
        SpellRule(consumeHeroic, explicitTargetEffects: 0b11)];

    immutable VoiceRule[] voiceRules = [
        VoiceRule(trollgore, aggro: [30_041], kill: [30_042], death: [-3_900_001]),
        VoiceRule(novos, aggro: [26_932], kill: [28_035], death: [28_034]),
        VoiceRule(26_632, aggro: [29_606], kill: [29_611, 29_612], death: [29_617]), // The Prophet Tharon'ja
    ];

    @creature("npc_wrath_trollgore")
    struct Trollgore
    {
        enum uint consumption = 7579; // the criterion: Consume below ten stacks
        enum Step : ubyte { crush, infected, meal, reinforcements, corpseBurst, explode }
        Schedule!Step steps;
        EntityRef[] invaders, bodies;
        EntityRef infested;
        ubyte nextEntrance;

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            me.zoneCombat();
            me.signalDungeon(featHolds, consumption);
            steps.every(Step.crush, 5.seconds, 12.seconds);
            steps.every(Step.infected, 7.seconds, 14.seconds);
            steps.every(Step.meal, 10.seconds, 15.seconds);
            steps.every(Step.reinforcements, 3.seconds, 15.seconds);
            steps.every(Step.corpseBurst, 13.seconds, 15.seconds);
        }

        void on(ref CreatureContext me, const ref SummonedDied e)
        {
            if (!e.gone)
                bodies ~= e.summoned;
        }

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id != consumed)
                return;
            const meal = me.heroic ? consumeHeroic : consumeNormal;
            me.castSelf(meal, triggered: true);
            if (me.auraStacks(me.self, meal) >= 10)
                me.signalDungeon(featLost, consumption);
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.crush: me.castSpell(49_639); break;
            case Step.infected: me.castSpell(49_637); break;
            case Step.meal:
                me.sayText(30_043);
                me.castSelf(consume);
                break;
            case Step.reinforcements:
                if (const actor = me.summon(nextEntrance ? secondInvader : invader, entrances[nextEntrance], 0,
                    me.self))
                    invaders ~= actor;
                nextEntrance ^= 1;
                break;
            case Step.corpseBurst:
                if (bodies.length)
                {
                    me.sayText(30_044);
                    infested = bodies[$ - 1];
                    bodies.length--;
                    me.castSpell(49_555, infested, triggered: true); // three seconds' warning
                    steps.after(Step.explode, 3.seconds);
                }
                break;
            case Step.explode: me.castAs(infested, 49_618, infested, triggered: true); break;
            }
        }

        private void clear(ref CreatureContext me)
        {
            steps.clear();
            foreach (actor; invaders)
                me.despawn(actor);
            invaders = bodies = null;
            nextEntrance = 0;
        }
        void on(ref CreatureContext me, const ref Reset e) { clear(me); }
        void on(ref CreatureContext me, const ref Died e) { clear(me); }
    }

    @spell("spell_wrath_trollgore_consume") @spellIds(consume)
    struct Consume
    {
        void on(ref SpellContext spell, const ref EffectHit e)
        {
            if (e.effect == 1 && e.caster.entry == trollgore && e.target != e.caster)
                spell.signal(e.caster, consumed);
        }
    }

    @creature("npc_wrath_drak_tharon_crystal_handler")
    struct CrystalHandler
    {
        enum Step : ubyte { misery }
        Schedule!Step steps;
        void on(ref CreatureContext me, const ref EnteredCombat e) { steps.every(Step.misery, 3.seconds, 8.seconds); }
        void on(ref CreatureContext me, Step step) { me.castSpell(50_089); }
        void on(ref CreatureContext me, const ref Reset e) { steps.clear(); }
    }

    @creature("npc_wrath_novos_the_summoner")
    struct Novos
    {
        enum uint ohNovos = 7361; // the criterion: no minion off the stairs while his shield holds
        enum Step : ubyte { minions, handler, watch, stairs, bolt, blizzard, blast, misery }
        Schedule!Step steps;
        EntityRef[] minions;
        EntityRef conductor;
        bool shielded;
        ubyte nextUndead;

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            me.zoneCombat();
            me.signalDungeon(featHolds, ohNovos);
            me.combatMovement(on: false);
            me.melee(on: false);
            me.holdCombat(on: true);
            me.unitFlags(UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc);
            me.signalDungeon(shieldRaised, 1);
            me.castSelf(47_346, triggered: true);
            shielded = true;
            steps.every(Step.minions, 3.seconds, 7.seconds);
            steps.after(Step.handler, 9.seconds);
            steps.every(Step.watch, 4.seconds);
            steps.every(Step.stairs, 500.msecs);
        }

        void on(ref CreatureContext me, const ref SummonedDied e)
        {
            if (e.summoned != conductor || !shielded)
                return;
            conductor = EntityRef.init;
            if (!e.gone)
            {
                me.signalDungeon(breakCrystal);
                me.sayOneOf(27_777, 30_036);
            }
            if (me.askDungeon(crystalsLeft))
                steps.after(Step.handler, 8.seconds);
            else
                release(me);
        }

        private void release(ref CreatureContext me)
        {
            shielded = false;
            steps.cancel(Step.stairs);
            me.holdCombat(on: false);
            me.unitFlags(UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc, set: false);
            me.zoneCombat();
            me.combatMovement(on: true);
            me.melee(on: true);
            me.removeAura(me.self, 47_346);
            if (!me.heroic)
                steps.cancel(Step.minions);
            steps.every(Step.bolt, 2.seconds, 5.seconds);
            steps.every(Step.blast, 6.seconds, 12.seconds);
            steps.every(Step.blizzard, 11.seconds, 15.seconds);
            steps.every(Step.misery, 8.seconds, 13.seconds);
        }

        private void watchStairs(ref CreatureContext me)
        {
            foreach (minion; minions)
            {
                Location at;
                if (minion.entry == handler || !me.alive(minion) || !me.locationOf(minion, at) || at.z > landing.z + 1)
                    continue;
                me.signalDungeon(featLost, ohNovos);
                steps.cancel(Step.stairs);
                return;
            }
        }

        /// Whom his minions go for: his victim; while his shield holds (none: no player may touch him, so none is on
        /// his threat list) a player in his hall.
        private static EntityRef foe(ref CreatureContext me)
        {
            if (me.victim)
                return me.victim;
            EntityRef[1] players;
            return me.playersNear(75, players[]) ? players[0] : me.randomTarget();
        }

        private void callMinion(ref CreatureContext me)
        {
            const type = undead[nextUndead];
            nextUndead = cast(ubyte)((nextUndead + 1) % undead.length);
            const at = shielded ? incoming : landing;
            if (const actor = me.summon(type, at, 0, foe(me)))
                minions ~= actor;
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.minions: callMinion(me); break;
            case Step.stairs: watchStairs(me); break;
            case Step.handler:
                conductor = me.summon(handler, landing, 0, foe(me));
                if (conductor)
                {
                    me.sayText(26_933);
                    me.sayText(29_588); // "%s calls for assistance!"
                    minions ~= conductor;
                }
                else
                    steps.after(Step.handler, 3.seconds);
                break;
            case Step.watch:
                EntityRef[1] players;
                if (!me.playersNear(75, players[]))
                {
                    me.holdCombat(on: false);
                    me.evade();
                }
                break;
            case Step.bolt: me.castSpell(49_037); break;
            case Step.blast: me.castSelf(49_198); break;
            case Step.blizzard:
                if (const player = me.selectTarget(Pick.random, PickFilter.player))
                    me.castSpell(49_034, player);
                break;
            case Step.misery: me.castSpell(50_089); break;
            }
        }

        private void clear(ref CreatureContext me)
        {
            steps.clear();
            shielded = false;
            conductor = EntityRef.init;
            foreach (actor; minions)
                me.despawn(actor);
            minions = null;
            me.signalDungeon(shieldRaised, 0);
            me.removeAura(me.self, 47_346);
            me.unitFlags(UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc, set: false);
        }
        void on(ref CreatureContext me, const ref Reset e) { clear(me); }
        void on(ref CreatureContext me, const ref Died e) { clear(me); }
    }

    @creature("npc_wrath_king_dred")
    struct KingDred
    {
        enum Step : ubyte { roar, fearsome, claw, pierce, mangle, bite, call }
        Schedule!Step steps;
        EntityRef[] summoned;

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            me.zoneCombat();
            steps.every(Step.roar, 15.seconds, 31.seconds);
            steps.every(Step.fearsome, 9.seconds, 18.seconds);
            steps.after(Step.claw, between(me, 13_000, 18_000));
            steps.every(Step.call, 12.seconds, 16.seconds);
        }

        /// One blow of the chain, or again in half a second while his victim is out of his reach or he casts.
        private bool strike(ref CreatureContext me, Step step, uint spell)
        {
            if (me.castSpell(spell) == ActionResult.ok)
                return true;
            steps.after(step, 500.msecs);
            return false;
        }

        private void callRaptor(ref CreatureContext me)
        {
            import std.algorithm.searching : canFind;

            me.castSelf(59_416, triggered: true);
            EntityRef[10] found;
            foreach (entry; raptors)
                foreach (animal; found[0 .. me.creaturesNearby(entry, 55, found[])])
                    if (!summoned.canFind(animal))
                    {
                        summoned ~= animal;
                        me.attack(animal, me.victim);
                        return;
                    }
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.roar: me.castSelf(22_686); break;
            case Step.fearsome: me.castSelf(48_849); break;
            case Step.claw: // his talons up: the two slashes and the bite follow one on another
                me.sayText(26_745); // "%s raises his talons menacingly!"
                steps.after(Step.pierce, 1500.msecs);
                steps.after(step, between(me, 18_000, 35_000));
                break;
            case Step.pierce:
                if (strike(me, step, 48_878))
                    steps.after(Step.mangle, 1500.msecs);
                break;
            case Step.mangle:
                if (strike(me, step, 48_873))
                    steps.after(Step.bite, 1500.msecs);
                break;
            case Step.bite: strike(me, step, 48_920); break;
            case Step.call: callRaptor(me); break;
            }
        }
        void on(ref CreatureContext me, const ref Reset e)
        {
            steps.clear();
            foreach (animal; summoned)
                me.evadeOf(animal);
            summoned = null;
        }
    }

    @creature("npc_wrath_drakkari_scytheclaw", "npc_wrath_drakkari_gutripper")
    struct Raptor
    {
        enum Step : ubyte { bite }
        Schedule!Step steps;
        void on(ref CreatureContext me, const ref EnteredCombat e) { steps.every(Step.bite, 4.seconds, 8.seconds); }
        void on(ref CreatureContext me, Step step) { me.castSpell(me.self.entry == raptors[0] ? 13_738 : 49_710); }
        void on(ref CreatureContext me, const ref Reset e) { steps.clear(); }
    }

    @creature("npc_wrath_the_prophet_tharon_ja")
    struct Tharonja
    {
        enum Step : ubyte { curse, fire, shadow, transformation, flesh, gaze, breath, poison, restore, skeletal }
        Schedule!Step steps;
        EntityRef[5] afflicted;

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            me.zoneCombat();
            skeletal();
        }

        private void skeletal()
        {
            steps.clear();
            steps.every(Step.curse, 2.seconds, 12.seconds);
            steps.every(Step.fire, 8.seconds, 13.seconds);
            steps.every(Step.shadow, 14.seconds, 15.seconds);
            steps.after(Step.transformation, 25.seconds);
        }

        private void takeFlesh(ref CreatureContext me)
        {
            me.display(fleshDisplay);
            me.castSelf(52_582, triggered: true);
            me.castSelf(gift, triggered: true);
            me.sayOneOf(29_613, 29_614);
            afflicted = afflicted.init;
            me.playersNear(80, afflicted[]);
            steps.every(Step.gaze, 3.seconds, 11.seconds);
            steps.every(Step.breath, 5.seconds, 12.seconds);
            steps.every(Step.poison, 8.seconds, 13.seconds);
            steps.after(Step.restore, 23.seconds);
        }

        private void removeGift(ref CreatureContext me)
        {
            foreach (player; afflicted)
                if (player)
                    me.removeAura(player, gift);
            afflicted = afflicted.init;
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.curse: me.castSpell(49_527); break;
            case Step.fire:
                if (const target = me.selectTarget(Pick.random, PickFilter.player))
                    me.castSpell(49_518, target);
                break;
            case Step.shadow: me.castSelf(49_528); break;
            case Step.transformation:
                steps.clear();
                me.castSelf(decay, triggered: true);
                steps.after(Step.flesh, 4.seconds);
                break;
            case Step.flesh: takeFlesh(me); break;
            case Step.gaze:
                if (const target = me.selectTarget(Pick.random, PickFilter.player))
                    me.castSpell(49_544, target);
                break;
            case Step.breath: me.castSpell(49_537); break;
            case Step.poison:
                if (const target = me.selectTarget(Pick.random, PickFilter.player))
                    me.castSpell(49_548, target);
                break;
            case Step.restore:
                steps.clear();
                me.castSelf(returnFlesh, triggered: true);
                me.sayOneOf(29_615, 29_616);
                steps.after(Step.skeletal, 6.seconds);
                break;
            case Step.skeletal:
                me.display(0);
                removeGift(me);
                skeletal();
                break;
            }
        }

        void on(ref CreatureContext me, const ref Died e) { removeGift(me); }
        void on(ref CreatureContext me, const ref Reset e)
        {
            steps.clear();
            me.display(0);
            removeGift(me);
        }
    }
}
