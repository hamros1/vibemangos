/// The general's stances, Volkhan's forge, Ionar's sparks and Loken's shockwave.
module dmangos.content.hallsoflightning_fights;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;
import dmangos.scripting.encounter : between;

static if (isWotlk)
{
    import dmangos.content.northrend_feats : featHolds, featLost, timeFeat;
    import dmangos.content.hallsoflightning : bjarngrim, ionar, ionarVisibility;
    import std.math : cos, sin;

    private enum uint lieutenant = 29_240, anvil = 28_823, molten = 28_695, brittle = 28_681, spark = 28_926;
    private enum uint moltenStun = 59_123, shockwave = 52_961, shockwaveDamage = 52_942;
    private enum Tag golemBroke = tag!"halls_of_lightning.golem_broke";
    private enum Tag hammerFall = tag!"halls_of_lightning.shatter_brittle",
        sparkReturn = tag!"halls_of_lightning.spark_return";
    private immutable Location forge = Location(1322.23, -89.25, 61.33, 5.83);
    private enum uint[3] stances = [53_792, 53_790, 53_791];
    private enum uint[3] stanceAuras = [41_106, 41_105, 41_107];
    private enum uint[3] stanceNamed = [29_832, 29_834, 29_833], stanceLines = [31_409, 31_408, 31_410];

    immutable SpellRule[] spellRules = [SpellRule(52_027, pulsesOnCreature: true),
        SpellRule(52_092, pulsesOnCreature: true), SpellRule(52_774, explicitTargetEffects: 1),
        SpellRule(52_238, explicitTargetEffects: 1), SpellRule(52_387, explicitTargetEffects: 1),
        SpellRule(52_667, pulsesOnCreature: true), SpellRule(shockwave, pulsesOnCreature: true)];

    immutable VoiceRule[] voiceRules = [
        VoiceRule(bjarngrim, aggro: [31_407], kill: [31_411, 31_412, 31_413], death: [31_414]),
        VoiceRule(28_587, aggro: [31_415], kill: [31_420, 31_421, 31_422], death: [31_423]), // Volkhan
        VoiceRule(ionar, aggro: [30_528], kill: [30_531, 30_532, 30_533], death: [30_534]),
        VoiceRule(28_923, aggro: [30_535], kill: [30_541, 30_542, 30_543], death: [30_544]), // Loken
    ];

    @creature("npc_wrath_general_bjarngrim")
    struct Bjarngrim
    {
        enum Step : ubyte { charge, stance, primary, secondary, cleave }
        Schedule!Step steps;
        ubyte stance;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            steps.every(Step.charge, 4.seconds, 21.seconds);
        }

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            me.zoneCombat();
            EntityRef[2] aids;
            foreach (actor; aids[0 .. me.creaturesNearby(lieutenant, 45, aids[])])
                me.attack(actor, e.enemy);
            steps.cancel(Step.charge);
            changeStance(me, 0);
            steps.every(Step.stance, 20.seconds);
            steps.every(Step.primary, 4.seconds, 9.seconds);
            steps.every(Step.secondary, 7.seconds, 11.seconds);
            steps.every(Step.cleave, 11.seconds, 15.seconds);
        }

        private void changeStance(ref CreatureContext me, ubyte next)
        {
            me.removeAura(me.self, stances[stance]);
            me.removeAura(me.self, stanceAuras[stance]);
            stance = next;
            me.castSelf(stances[stance], triggered: true);
            me.castSelf(stanceAuras[stance], triggered: true);
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.charge:
                me.castSelf(52_098, triggered: true);
                me.castSelf(52_092, triggered: true);
                break;
            case Step.stance:
                changeStance(me, cast(ubyte)((stance + 1) % stances.length));
                me.sayText(stanceNamed[stance]);
                me.sayText(stanceLines[stance]);
                break;
            case Step.primary:
                if (stance == 0)
                    me.castSpell(16_856);
                else
                    me.castSelf(stance == 1 ? 52_029 : 52_027);
                break;
            case Step.secondary:
                if (stance == 0)
                    me.castSpell(52_026);
                else if (stance == 1)
                    me.castSelf(36_096);
                else if (const player = me.selectTarget(Pick.random, PickFilter.player | PickFilter.notVictim))
                    me.castSpell(58_769, player);
                break;
            case Step.cleave: me.castSpell(15_284); break;
            }
        }

        void on(ref CreatureContext me, const ref Reset e)
        {
            steps.clear();
            changeStance(me, 0);
            steps.every(Step.charge, 7.seconds, 21.seconds);
        }
    }

    @creature("npc_wrath_stormforged_lieutenant")
    struct Lieutenant
    {
        enum Step : ubyte { repair, weld }
        Schedule!Step steps;
        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            steps.every(Step.repair, 7.seconds, 13.seconds);
            steps.every(Step.weld, 5.seconds, 10.seconds);
        }
        void on(ref CreatureContext me, Step step)
        {
            if (step == Step.weld)
                me.castSpell(59_085);
            else if (const lord = me.creatureNearby(bjarngrim, 55))
                me.castSpell(52_774, lord);
        }
        void on(ref CreatureContext me, const ref Reset e) { steps.clear(); }
    }

    @creature("npc_wrath_volkhan")
    struct Volkhan
    {
        enum uint shatterResistant = 7321; // the criterion: no more than four golems shattered
        enum Step : ubyte { run, forge, resume, stomp, shatter }
        Schedule!Step steps;
        EntityRef[] golems;
        bool tempering, shattering;
        ubyte broken;

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            me.zoneCombat();
            broken = 0;
            me.signalDungeon(featHolds, shatterResistant);
            steps.after(Step.run, between(me, 9000, 14_000));
        }

        void on(ref CreatureContext me, const ref Damaged e)
        {
            if (!e.after)
                return;
            if (!shattering && e.after <= 25 && !tempering)
            {
                shattering = true;
                steps.every(Step.stomp, 3.seconds, 10.seconds);
            }
        }

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id == golemBroke && ++broken == 5)
                me.signalDungeon(featLost, shatterResistant);
        }

        private void runToAnvil(ref CreatureContext me)
        {
            tempering = true;
            me.interrupt();
            me.melee(on: false);
            me.combatMovement(on: false);
            me.sayText(32_214); // "%s runs to his anvil!"
            me.sayOneOf(31_416, 31_417);
            me.moveNow(forge, 1);
            steps.after(Step.forge, 4.seconds);
            steps.after(Step.run, between(me, 30_000, 36_000));
        }

        private void makeGolems(ref CreatureContext me)
        {
            if (const smithy = me.creatureNearby(anvil, 25))
                me.castSpell(52_238, smithy, triggered: true);
            foreach (i; 0 .. 2)
            {
                Location at = forge;
                at.x += i == 0 ? -3 : 3;
                at.y += 3;
                if (const actor = me.summon(molten, at, 0, me.victim))
                    golems ~= actor;
            }
            steps.after(Step.resume, 2.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.run: runToAnvil(me); break;
            case Step.forge: makeGolems(me); break;
            case Step.resume:
                tempering = false;
                me.melee(on: true);
                me.combatMovement(on: true);
                foreach (actor; golems)
                    if (me.alive(actor))
                        me.castSpell(52_387, actor, triggered: true);
                break;
            case Step.stomp:
                me.interrupt();
                me.castSelf(me.heroic ? 59_529 : 52_237);
                me.sayOneOf(31_418, 31_419);
                me.sayText(29_823); // "%s prepares to shatter his Brittle Golems!"
                steps.after(Step.shatter, 2.seconds);
                break;
            case Step.shatter:
                foreach (golem; golems)
                    if (me.alive(golem))
                        me.signal(golem, hammerFall);
                break;
            }
        }

        private void clear(ref CreatureContext me)
        {
            steps.clear();
            foreach (actor; golems)
                me.despawn(actor);
            golems = null;
            tempering = shattering = false;
        }
        void on(ref CreatureContext me, const ref Reset e) { clear(me); }
        void on(ref CreatureContext me, const ref Died e) { clear(me); }
    }

    @creature("npc_wrath_molten_golem")
    struct MoltenGolem
    {
        enum Step : ubyte { immolate }
        Schedule!Step steps;
        bool cooled;

        void on(ref CreatureContext me, const ref Spawned e) { me.deathPrevention(on: true); }
        void on(ref CreatureContext me, const ref EnteredCombat e) { steps.every(Step.immolate, 4.seconds, 6.seconds); }
        void on(ref CreatureContext me, Step step) { me.castSpell(52_433); }

        void on(ref CreatureContext me, const ref Damaged e)
        {
            if (cooled || e.after)
                return;
            cooled = true;
            steps.clear();
            me.interrupt();
            me.changeEntry(brittle);
            me.holdCombat(on: true);
            me.combatMovement(on: false);
            me.melee(on: false);
            me.unitFlags(UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc);
            me.castSelf(moltenStun, triggered: true);
        }

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id != hammerFall || !cooled)
                return;
            me.signal(me.owner, golemBroke);
            me.removeAura(me.self, moltenStun);
            me.deathPrevention(on: false);
            me.unitFlags(UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc, set: false);
            me.castSelf(me.heroic ? 59_527 : 52_429, triggered: true);
            me.die();
        }
    }

    @creature("npc_wrath_ionar")
    struct Ionar
    {
        enum Step : ubyte { ball, staticCharge, recall, reform, watch }
        Schedule!Step steps;
        EntityRef[] sparks;
        bool split, splitOnce;

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            me.zoneCombat();
            rotation();
        }

        private void rotation()
        {
            steps.every(Step.ball, 5.seconds, 10.seconds);
            steps.every(Step.staticCharge, 9.seconds, 14.seconds);
        }

        void on(ref CreatureContext me, const ref Damaged e)
        {
            if (splitOnce || !e.after || e.after > 50)
                return;
            split = splitOnce = true;
            steps.clear();
            me.interrupt();
            me.holdCombat(on: true);
            me.combatMovement(on: false);
            me.melee(on: false);
            me.unitFlags(UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc | UnitFlag.uninteractible);
            me.castSelf(52_770, triggered: true);
            me.sayOneOf(30_529, 30_530);
            me.signalDungeon(ionarVisibility, 0);
            foreach (i; 0 .. 5)
            {
                Location at = me.location;
                const angle = i * 1.2566371f;
                at.x += 3 * cos(angle);
                at.y += 3 * sin(angle);
                if (const bolt = me.summon(spark, at, 28_000))
                    sparks ~= bolt;
            }
            steps.after(Step.recall, 18.seconds);
            steps.every(Step.watch, 3.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.ball:
            case Step.staticCharge:
                if (const player = me.selectTarget(Pick.random, PickFilter.player))
                    me.castSpell(step == Step.ball ? 52_780 : 52_658, player);
                break;
            case Step.recall:
                foreach (bolt; sparks)
                    me.signal(bolt, sparkReturn);
                steps.after(Step.reform, 6.seconds);
                break;
            case Step.reform:
                clearSparks(me);
                split = false;
                me.unitFlags(UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc | UnitFlag.uninteractible, set: false);
                me.signalDungeon(ionarVisibility, 1);
                me.holdCombat(on: false);
                me.combatMovement(on: true);
                me.melee(on: true);
                me.zoneCombat();
                rotation();
                break;
            case Step.watch:
                EntityRef[1] players;
                if (split && !me.playersNear(75, players[]))
                {
                    me.holdCombat(on: false);
                    me.evade();
                }
                break;
            }
        }

        private void clearSparks(ref CreatureContext me)
        {
            steps.clear();
            foreach (bolt; sparks)
                me.despawn(bolt);
            sparks = null;
        }
        void on(ref CreatureContext me, const ref Reset e)
        {
            clearSparks(me);
            split = splitOnce = false;
            me.unitFlags(UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc | UnitFlag.uninteractible, set: false);
            me.signalDungeon(ionarVisibility, 1);
        }
        void on(ref CreatureContext me, const ref Died e) { clearSparks(me); }
    }

    @creature("npc_wrath_spark_of_ionar")
    struct Spark
    {
        enum Step : ubyte { pursue }
        Schedule!Step steps;
        EntityRef prey;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.unitFlags(UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc | UnitFlag.uninteractible);
            me.castSelf(52_667, triggered: true);
            steps.every(Step.pursue, 1.seconds);
        }

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id != sparkReturn || e.from.entry != ionar)
                return;
            steps.clear();
            Location at;
            if (me.locationOf(e.from, at))
                me.moveTo(at, 2, run: true);
        }

        void on(ref CreatureContext me, Step step)
        {
            if (!me.alive(prey))
            {
                EntityRef[5] players;
                const count = me.playersNear(70, players[]);
                if (!count)
                    return;
                prey = players[me.random(cast(uint)count)];
            }
            Location at;
            if (me.locationOf(prey, at))
                me.moveTo(at, 1);
        }
    }

    @creature("npc_wrath_loken")
    struct Loken
    {
        enum Step : ubyte { shockwave, arc, nova, look, prologue }
        Schedule!Step steps;

        void on(ref CreatureContext me, const ref Spawned e) { steps.every(Step.look, 1.seconds); }

        void on(ref CreatureContext me, const ref Damaged e)
        {
            if (e.crossed(75))
                me.sayText(30_545);
            if (e.crossed(50))
                me.sayText(30_546);
            if (e.crossed(25) && e.after)
                me.sayText(30_547);
        }

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            me.zoneCombat();
            me.signalDungeon(timeFeat, 20_384); // Timely Death
            steps.cancel(Step.look);
            steps.cancel(Step.prologue);
            steps.after(Step.shockwave, 1.seconds);
            steps.every(Step.arc, 8.seconds, 15.seconds);
            steps.every(Step.nova, 19.seconds, 21.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.shockwave:
                me.castSelf(59_414, triggered: true);
                me.castSelf(shockwave, triggered: true);
                break;
            case Step.arc:
                if (const player = me.selectTarget(Pick.random, PickFilter.player))
                    me.castSpell(52_921, player);
                break;
            case Step.nova:
                if (me.castSelf(52_960) == ActionResult.ok)
                {
                    me.sayOneOf(30_538, 30_539, 30_540);
                    me.sayText(29_865); // "%s begins to cast Lightning Nova!"
                    me.removeAura(me.self, shockwave);
                    steps.after(Step.shockwave, (me.heroic ? 4 : 5).seconds);
                }
                break;
            case Step.look: // the first who come within forty yards hear what he has seen
                EntityRef[1] visitor;
                if (me.playersNear(40, visitor[]))
                {
                    steps.cancel(Step.look);
                    me.sayText(30_536);
                    steps.after(Step.prologue, 20.seconds);
                }
                break;
            case Step.prologue: me.sayText(30_537); break;
            }
        }

        private void clear(ref CreatureContext me)
        {
            steps.clear();
            me.removeAura(me.self, shockwave);
            EntityRef[5] players;
            foreach (player; players[0 .. me.playersNear(100, players[])])
                me.removeAura(player, 59_414);
        }
        void on(ref CreatureContext me, const ref Reset e) { clear(me); }
        void on(ref CreatureContext me, const ref Died e) { clear(me); }
    }

    @spell("spell_wrath_loken_shockwave_falloff") @spellIds(shockwaveDamage)
    struct ShockwaveFalloff
    {
        void on(ref SpellContext spell, const ref EffectDamage e)
        {
            import std.algorithm.comparison : max;
            import std.math : sqrt;

            const distance = sqrt(spell.location(e.caster).distanceSq2d(spell.location(e.target)));
            spell.setAmount(cast(int)(e.value * max(1.0f, distance)));
        }
    }
}
