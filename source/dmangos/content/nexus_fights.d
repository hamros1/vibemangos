/// The Nexus encounters and the spells that drive their split, rifts, spikes, and cold.
module dmangos.content.nexus_fights;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    import dmangos.content.northrend_feats : featHolds, featLost, timeFeat;
    import dmangos.content.nexus : anomalus, openSphere, usedSpheres;
    import std.math : cos, sin;

    private enum uint[3] echoes = [26_928, 26_929, 26_930];
    private enum uint rift = 26_918, wraith = 26_746, spike = 27_079, tangler = 32_665;
    private enum uint iceNova = 47_772, firebomb = 47_773, gravity = 47_756;
    private enum uint shield = 47_748, cold = 48_095;
    private enum Tag chargedRift = tag!"nexus.rift_charge";

    immutable SpellRule[] spellRules = [
        SpellRule(gravity, pulsesOnCreature: true), SpellRule(47_747, explicitTargetEffects: 1),
        SpellRule(47_941, pulsesOnCreature: true), SpellRule(cold, explicitTargetEffects: 1),
        SpellRule(48_094, effectChances: [0, 0, 0]),
        // (a rift's bursts and wraiths come by its script)
        SpellRule(47_687, pulsesOnCreature: false), SpellRule(47_732, pulsesOnCreature: false),
    ];

    immutable VoiceRule[] voiceRules = [
        VoiceRule(26_731, aggro: [29_593], kill: [29_597], death: [29_598]), // Grand Magus Telestra
        VoiceRule(anomalus, aggro: [29_599], death: [29_604]),
        VoiceRule(26_794, aggro: [29_605], kill: [29_607], death: [29_608]), // Ormorok the Tree-Shaper
        VoiceRule(26_723, aggro: [26_176], kill: [29_620], death: [29_621]), // Keristrasza
    ];

    @creature("npc_wrath_grand_magus_telestra")
    struct Telestra
    {
        enum uint splitPersonality = 7577; // the criterion: her images dead within five seconds, both times
        enum Step : ubyte { ice, fire, lift, divide, watch, tooLate }
        Schedule!Step steps;
        EntityRef[3] copies;
        ubyte nextHealth, aliveCopies, quickKills;
        bool split, heroic;

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            heroic = me.heroic;
            nextHealth = 50; // and on heroic again at fifteen
            me.zoneCombat();
            quickKills = 0;
            me.signalDungeon(featLost, splitPersonality);
            rotations();
        }

        private void rotations()
        {
            steps.every(Step.ice, 5.seconds, 12.seconds);
            steps.every(Step.fire, 8.seconds, 9.seconds);
            steps.every(Step.lift, 17.seconds, 24.seconds);
        }

        void on(ref CreatureContext me, const ref Damaged e)
        {
            if (!split && nextHealth && e.after && e.after <= nextHealth)
            {
                split = true;
                steps.after(Step.divide, 1.msecs);
            }
        }

        private void divide(ref CreatureContext me)
        {
            me.sayOneOf(29_594, 29_595);
            nextHealth = heroic && nextHealth == 50 ? 15 : 0;
            steps.clear();
            me.interrupt();
            me.holdCombat(on: true);
            me.melee(on: false);
            me.combatMovement(on: false);
            me.unitFlags(UnitFlag.uninteractible | UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc);
            foreach (i, ref actor; copies)
            {
                const angle = cast(float) i * 2.0943951f;
                Location at = me.location;
                at.x += 8 * cos(angle);
                at.y += 8 * sin(angle);
                actor = me.summon(echoes[i], at, 0, me.victim);
                if (actor)
                    ++aliveCopies;
            }
            if (!aliveCopies)
                reunite(me);
            else
                steps.every(Step.watch, 3.seconds);
        }

        private void reunite(ref CreatureContext me)
        {
            steps.cancel(Step.watch);
            me.unitFlags(UnitFlag.uninteractible | UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc, set: false);
            me.holdCombat(on: false);
            me.melee(on: true);
            me.combatMovement(on: true);
            me.castSelf(47_714, triggered: true);
            me.sayText(29_596);
            me.zoneCombat();
            split = false;
            rotations();
        }

        void on(ref CreatureContext me, const ref SummonedDied e)
        {
            foreach (ref actor; copies)
                if (actor == e.summoned && actor)
                {
                    actor = EntityRef.init;
                    if (aliveCopies == copies.length && !e.gone)
                        steps.after(Step.tooLate, 5.seconds);
                    if (--aliveCopies == 0)
                    {
                        if (steps.pending(Step.tooLate) && ++quickKills == 2)
                            me.signalDungeon(featHolds, splitPersonality);
                        steps.cancel(Step.tooLate);
                        reunite(me);
                    }
                    return;
                }
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.ice: me.castSelf(iceNova); break;
            case Step.fire:
                if (const player = me.selectTarget(Pick.random, PickFilter.player))
                    me.castSpell(firebomb, player);
                break;
            case Step.lift: me.castSelf(gravity); break;
            case Step.divide: divide(me); break;
            case Step.tooLate: break;
            case Step.watch:
                EntityRef[1] players;
                if (!me.playersNear(75, players[]))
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
            foreach (actor; copies)
                if (actor)
                    me.despawn(actor);
            copies = copies.init;
            aliveCopies = 0;
            split = false;
        }

        void on(ref CreatureContext me, const ref Died e) { clear(me); }
        void on(ref CreatureContext me, const ref Reset e)
        {
            clear(me);
            me.unitFlags(UnitFlag.uninteractible | UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc, set: false);
            me.melee(on: true);
            me.combatMovement(on: true);
        }
    }

    @creature("npc_wrath_telestra_echo")
    struct TelestraEcho
    {
        enum Step : ubyte { attack }
        Schedule!Step steps;
        void on(ref CreatureContext me, const ref EnteredCombat e) { steps.every(Step.attack, 2.seconds, 5.seconds); }
        void on(ref CreatureContext me, Step step)
        {
            if (me.self.entry == echoes[0])
                me.castSelf(gravity);
            else if (me.self.entry == echoes[1])
                me.castSpell(firebomb);
            else
                me.castSelf(iceNova);
        }
        void on(ref CreatureContext me, const ref Reset e) { steps.clear(); }
    }

    @creature("npc_wrath_anomalus")
    struct Anomalus
    {
        enum uint chaosTheory = 7316; // the criterion: no rift destroyed
        enum Step : ubyte { spark, open, close }
        Schedule!Step steps;
        EntityRef[] tears;
        EntityRef charged;
        bool chargeNext = true;

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            me.zoneCombat();
            me.signalDungeon(featHolds, chaosTheory);
            steps.every(Step.spark, 4.seconds, 8.seconds);
            steps.every(Step.open, 13.seconds, 21.seconds);
        }

        private EntityRef openRift(ref CreatureContext me)
        {
            Location at = me.location;
            const angle = me.random(8) * 0.7853982f;
            at.x += 11 * cos(angle);
            at.y += 11 * sin(angle);
            const tear = me.summon(rift, at, 0);
            if (tear)
            {
                tears ~= tear;
                me.sayText(29_601);
                me.sayText(27_362); // "%s opens a Chaotic Rift!"
                if (const target = me.selectTarget(Pick.random, PickFilter.player))
                    me.attack(tear, target);
            }
            return tear;
        }

        /// Below half his health every second rift, the first among them, is one he feeds from behind a shield.
        private void openCharged(ref CreatureContext me)
        {
            charged = openRift(me);
            if (!charged)
                return;
            me.castSelf(shield, triggered: true);
            me.sayText(29_602);
            me.sayText(27_363); // "%s shields himself and diverts his power to the rifts!"
            me.castSpell(47_747, charged, triggered: true);
            me.signal(charged, chargedRift);
            me.melee(on: false);
            steps.after(Step.close, 45.seconds);
        }

        void on(ref CreatureContext me, const ref SummonedDied e)
        {
            if (!e.gone && e.summoned.entry == rift)
                me.signalDungeon(featLost, chaosTheory);
            if (e.summoned == charged)
                endShield(me);
        }

        private void endShield(ref CreatureContext me)
        {
            charged = EntityRef.init;
            steps.cancel(Step.close);
            me.removeAura(me.self, shield);
            me.melee(on: true);
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.spark:
                if (!charged)
                    if (const player = me.selectTarget(Pick.random, PickFilter.player))
                        me.castSpell(47_751, player);
                break;
            case Step.open:
                if (charged)
                    break;
                if (me.healthPercent > 50)
                    openRift(me);
                else
                {
                    if (chargeNext)
                        openCharged(me);
                    else
                        openRift(me);
                    chargeNext = !chargeNext;
                }
                break;
            case Step.close: endShield(me); break;
            }
        }

        private void clear(ref CreatureContext me)
        {
            steps.clear();
            endShield(me);
            foreach (tear; tears)
                me.despawn(tear);
            tears = null;
            chargeNext = true;
        }

        void on(ref CreatureContext me, const ref Reset e) { clear(me); }
        void on(ref CreatureContext me, const ref Died e) { clear(me); }
    }

    @creature("npc_wrath_chaotic_rift")
    struct ChaoticRift
    {
        enum Step : ubyte { burst, add }
        Schedule!Step steps;
        EntityRef[] wraiths;
        bool charged;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.castSelf(48_019, triggered: true);
            me.combatMovement(on: false);
            me.melee(on: false);
        }
        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            steps.every(Step.burst, 2.seconds, 5.seconds);
            steps.every(Step.add, 8.seconds, 12.seconds);
        }
        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id == chargedRift && e.from.entry == anomalus)
                charged = true;
        }
        void on(ref CreatureContext me, Step step)
        {
            if (step == Step.burst)
                me.castSpell(charged ? 47_737 : 47_688);
            else if (const actor = me.summon(wraith, me.location, 20_000, me.victim))
                wraiths ~= actor;
        }
        private void clear(ref CreatureContext me)
        {
            steps.clear();
            foreach (actor; wraiths)
                me.despawn(actor);
            wraiths = null;
            charged = false;
        }
        void on(ref CreatureContext me, const ref Died e) { clear(me); }
        void on(ref CreatureContext me, const ref Unsummoned e) { clear(me); }
        void on(ref CreatureContext me, const ref Reset e) { clear(me); }
    }

    @creature("npc_wrath_ormorok_the_tree_shaper")
    struct Ormorok
    {
        enum Step : ubyte { trample, reflection, beginSpikes, extend, tangle }
        Schedule!Step steps;
        EntityRef[] spikes;
        Location origin;
        ubyte distance;
        bool frenzied;

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            me.zoneCombat();
            steps.every(Step.trample, 8.seconds, 14.seconds);
            steps.every(Step.reflection, 12.seconds, 24.seconds);
            steps.every(Step.beginSpikes, 16.seconds, 21.seconds);
            if (me.heroic)
                steps.every(Step.tangle, 13.seconds, 18.seconds);
        }
        void on(ref CreatureContext me, const ref Damaged e)
        {
            if (!frenzied && e.after && e.after <= 25)
            {
                frenzied = true;
                me.castSelf(48_017, triggered: true);
                me.sayText(38_630); // "%s goes into a frenzy!"
            }
        }
        private void extend(ref CreatureContext me)
        {
            foreach (i; 0 .. 4)
            {
                const angle = origin.orientation + i * 1.5707963f;
                Location at = origin;
                at.x += distance * cos(angle);
                at.y += distance * sin(angle);
                if (const actor = me.summon(spike, at, 7000))
                    spikes ~= actor;
            }
            distance += 5;
            if (distance > 35)
                steps.cancel(Step.extend);
        }
        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.trample: me.castSelf(48_016); break;
            case Step.reflection:
                me.sayText(29_609);
                me.castSelf(47_981);
                break;
            case Step.beginSpikes:
                foreach (actor; spikes)
                    me.despawn(actor);
                spikes = null;
                me.sayText(29_610);
                origin = me.location;
                distance = 4;
                steps.every(Step.extend, 350.msecs);
                break;
            case Step.extend: extend(me); break;
            case Step.tangle:
                if (const player = me.selectTarget(Pick.random, PickFilter.player | PickFilter.manaUser))
                    me.summon(tangler, me.location, 25_000, player);
                break;
            }
        }
        private void clear(ref CreatureContext me)
        {
            steps.clear();
            foreach (actor; spikes)
                me.despawn(actor);
            spikes = null;
            frenzied = false;
        }
        void on(ref CreatureContext me, const ref Died e) { clear(me); }
        void on(ref CreatureContext me, const ref Reset e) { clear(me); }
    }

    @creature("npc_wrath_crystal_spike_trigger")
    struct CrystalSpike
    {
        enum Step : ubyte { erupt }
        Schedule!Step steps;
        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.castSelf(47_941, triggered: true);
            steps.after(Step.erupt, 2.seconds);
        }
        void on(ref CreatureContext me, Step step) { me.castSelf(47_944, triggered: true); }
    }

    @creature("npc_wrath_keristrasza")
    struct Keristrasza
    {
        enum uint intenseCold = 7315; // the criterion: no one with more than two stacks of it
        enum Step : ubyte { breath, tails, prison, freezing }
        Schedule!Step steps;
        @transient Location[ulong] last;
        bool enraged;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            if (me.askDungeon(usedSpheres) != 7)
                me.reactState(Reaction.passive);
        }

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id == openSphere)
                me.reactState(Reaction.aggressive);
        }

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            me.zoneCombat();
            me.signalDungeon(featHolds, intenseCold);
            me.signalDungeon(timeFeat, 20_542); // Intense Cold: failed by its third stack
            me.castSelf(48_094, triggered: true);
            steps.every(Step.freezing, 1.seconds);
            steps.every(Step.breath, 7.seconds, 14.seconds);
            steps.every(Step.tails, 10.seconds, 12.seconds);
            steps.every(Step.prison, 14.seconds, 19.seconds);
        }

        private void freezeRaid(ref CreatureContext me)
        {
            EntityRef[5] players;
            foreach (player; players[0 .. me.playersNear(70, players[])])
            {
                Location at;
                if (!me.locationOf(player, at))
                    continue;
                if (const old = player.guid in last)
                {
                    if (old.distanceSq2d(at) > 0.2f || (old.z - at.z) ^^ 2 > 0.2f)
                        me.removeAura(player, cold);
                    else
                        me.castSpell(cold, player, triggered: true);
                    if (me.auraStacks(player, cold) > 2)
                        me.signalDungeon(featLost, intenseCold);
                }
                last[player.guid] = at;
            }
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.breath: me.castSpell(48_096); break;
            case Step.tails: me.castSelf(50_155); break;
            case Step.prison:
                me.sayText(29_618);
                if (me.heroic)
                    me.castSelf(48_179);
                else if (const player = me.selectTarget(Pick.random, PickFilter.player))
                    me.castSpell(50_997, player);
                break;
            case Step.freezing: freezeRaid(me); break;
            }
        }
        void on(ref CreatureContext me, const ref Damaged e)
        {
            if (!enraged && e.after && e.after <= 25)
            {
                enraged = true;
                me.castSelf(8599, triggered: true);
                me.sayText(29_619);
                me.sayText(38_630); // "%s goes into a frenzy!"
            }
        }

        private void clear(ref CreatureContext me)
        {
            steps.clear();
            foreach (guid, _; last)
                me.removeOwnAura(EntityRef(guid), cold);
            last = null;
            enraged = false;
        }
        void on(ref CreatureContext me, const ref Reset e)
        {
            clear(me);
            if (me.askDungeon(usedSpheres) != 7)
            {
                me.reactState(Reaction.passive);
                me.castSelf(47_854, triggered: true);
            }
        }
        void on(ref CreatureContext me, const ref Died e) { clear(me); }
    }
}
