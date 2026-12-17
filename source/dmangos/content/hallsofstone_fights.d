/// The Halls of Stone's stone guardian, afflicted Maiden, and iron forge.
module dmangos.content.hallsofstone_fights;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    import dmangos.content.northrend_feats : featHolds, featLost, timeFeat;
    private enum uint ironDwarf = 27_982, trogg = 27_979, ooze = 27_981, earthen = 27_980, sludge = 28_165;
    private enum Tag approachForge = tag!"halls_of_stone.ooze_approach";
    private enum uint stone = 50_812, shatter = 50_810, shatterBurst = 50_811;
    private immutable Location[2] pipes = [Location(1293.96, 735.12, 196.38, 4.71),
        Location(1293.96, 598.71, 196.38, 1.57)];
    private immutable Location forgeCenter = Location(1293.88, 666.94, 189.61, 0);

    immutable SpellRule[] spellRules = [SpellRule(stone, explicitTargetEffects: 1),
        SpellRule(shatter, effectChances: [0, 0, 0]), SpellRule(50_840, pulsesOnCreature: true),
        SpellRule(51_849, pulsesOnCreature: true)];

    @creature("npc_wrath_krystallus")
    struct Krystallus
    {
        enum Step : ubyte { boulder, spike, stomp, slam, harden, shatter }
        Schedule!Step steps;
        EntityRef[5] caught;

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            me.zoneCombat();
            steps.every(Step.boulder, 5.seconds, 12.seconds);
            steps.every(Step.stomp, 14.seconds, 17.seconds);
            steps.every(Step.slam, 24.seconds, 31.seconds);
            if (me.heroic)
                steps.every(Step.spike, 8.seconds, 13.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.boulder:
            case Step.spike:
                if (const player = me.selectTarget(Pick.random, PickFilter.player))
                    me.castSpell(step == Step.boulder ? 50_843 : 59_750, player);
                break;
            case Step.stomp: me.castSelf(48_131); break;
            case Step.slam:
                me.castSelf(50_827, triggered: true);
                caught = caught.init;
                me.playersNear(50, caught[]);
                steps.after(Step.harden, 2.seconds);
                steps.after(Step.shatter, 6.seconds);
                break;
            case Step.harden:
                foreach (player; caught)
                    if (me.alive(player))
                        me.castSpell(stone, player, triggered: true);
                break;
            case Step.shatter:
                me.sayText(29_559); // "Break.... you...."
                me.castSelf(shatter, triggered: true);
                foreach (player; caught)
                    if (me.alive(player) && me.hasAura(player, stone))
                    {
                        me.castAs(player, shatterBurst, player, triggered: true);
                        me.removeAura(player, stone);
                    }
                caught = caught.init;
                break;
            }
        }

        private void clear(ref CreatureContext me)
        {
            steps.clear();
            foreach (player; caught)
                if (player)
                    me.removeAura(player, stone);
            caught = caught.init;
        }

        void on(ref CreatureContext me, const ref Reset e) { clear(me); }
        void on(ref CreatureContext me, const ref Died e) { clear(me); }
    }

    @spell("spell_wrath_krystallus_shatter") @spellIds(shatterBurst)
    struct ShatterFalloff
    {
        void on(ref SpellContext spell, const ref EffectDamage e)
        {
            import std.math : sqrt;

            const from = spell.location(e.caster), to = spell.location(e.target);
            const yards = sqrt(from.distanceSq2d(to) + (from.z - to.z) ^^ 2);
            spell.setAmount(yards < 20 ? cast(int)(e.value * (20 - yards) / 20) : 0);
        }
    }

    @creature("npc_wrath_maiden_of_grief")
    struct Maiden
    {
        enum Step : ubyte { storm, shock, pillar, sorrow }
        Schedule!Step steps;

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            me.zoneCombat();
            me.signalDungeon(timeFeat, 20_383); // Good Grief
            steps.every(Step.storm, 6.seconds, 17.seconds);
            steps.every(Step.shock, 12.seconds, 21.seconds);
            steps.every(Step.pillar, 8.seconds, 11.seconds);
            if (me.heroic)
                steps.every(Step.sorrow, 18.seconds, 21.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            if (step == Step.shock)
            {
                me.sayText(29_570); // "So much lost time... that you'll never get back!"
                me.castSelf(50_760);
            }
            else if (const player = me.selectTarget(Pick.random, PickFilter.player))
            {
                final switch (step)
                {
                case Step.storm: me.castSpell(50_752, player); break;
                case Step.pillar: me.castSpell(50_761, player); break;
                case Step.sorrow: me.castSpell(59_723, player); break;
                case Step.shock: break;
                }
            }
        }

        void on(ref CreatureContext me, const ref Reset e) { steps.clear(); }
    }

    @creature("npc_wrath_malformed_ooze")
    struct MalformedOoze
    {
        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.combatMovement(on: false);
        }

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id == approachForge)
                me.moveNow(forgeCenter, 1);
        }
    }

    @creature("npc_wrath_sjonnir_the_ironshaper")
    struct Sjonnir
    {
        enum uint abuseTheOoze = 7593; // the criterion: five iron sludges killed
        enum Step : ubyte { lightning, ring, shield, charge, forge, meet }
        Schedule!Step steps;
        EntityRef[] inventions;
        EntityRef[2] joining;
        ubyte stage, sludges;
        bool frenzy;

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            me.zoneCombat();
            sludges = 0;
            me.signalDungeon(featLost, abuseTheOoze);
            steps.every(Step.lightning, 3.seconds, 8.seconds);
            steps.every(Step.ring, 11.seconds, 17.seconds);
            steps.every(Step.shield, 1.seconds, 29.seconds);
            steps.every(Step.charge, 14.seconds, 18.seconds);
            steps.every(Step.forge, 7.seconds, 10.seconds);
        }

        void on(ref CreatureContext me, const ref Damaged e)
        {
            if (!e.after)
                return;
            stage = e.after <= 25 ? 3 : e.after <= 50 ? 2 : e.after <= 75 ? 1 : 0;
            if (!frenzy && e.after <= 20)
            {
                frenzy = true;
                me.sayText(1191); // "%s goes into a frenzy!"
                me.castSelf(28_747, triggered: true);
            }
        }

        void on(ref CreatureContext me, const ref SummonedDied e)
        {
            if (!e.gone && e.summoned.entry == sludge && ++sludges == 5)
                me.signalDungeon(featHolds, abuseTheOoze);
        }

        private void produce(ref CreatureContext me)
        {
            enum uint[4] crafts = [ironDwarf, trogg, ooze, earthen];
            if (stage == 2 && (joining[0] || joining[1]))
                return;
            foreach (i, at; pipes)
            {
                const creation = me.summon(crafts[stage], at, 0, stage == 2 ? EntityRef.init : me.victim);
                if (!creation)
                    continue;
                inventions ~= creation;
                if (stage == 2)
                {
                    joining[i] = creation;
                    me.signal(creation, approachForge);
                }
            }
            if (stage == 2)
                steps.every(Step.meet, 2.seconds);
        }

        private void combine(ref CreatureContext me)
        {
            if (!me.alive(joining[0]) || !me.alive(joining[1]))
            {
                foreach (actor; joining)
                    if (me.alive(actor))
                        me.attack(actor, me.victim);
                joining = joining.init;
                steps.cancel(Step.meet);
                return;
            }
            Location first, second;
            if (!me.locationOf(joining[0], first) || !me.locationOf(joining[1], second)
                || first.distanceSq2d(second) > 16)
                return;
            foreach (actor; joining)
                me.despawn(actor);
            joining = joining.init;
            if (const result = me.summon(sludge, forgeCenter, 0, me.victim))
                inventions ~= result;
            steps.cancel(Step.meet);
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.lightning: me.castSpell(50_830); break;
            case Step.ring: me.castSelf(frenzy ? 51_849 : 50_840); break;
            case Step.shield: me.castSelf(50_831); break;
            case Step.charge:
                if (const target = me.selectTarget(Pick.random, PickFilter.player))
                    me.castSpell(50_834, target);
                break;
            case Step.forge: produce(me); break;
            case Step.meet: combine(me); break;
            }
        }

        private void clear(ref CreatureContext me)
        {
            steps.clear();
            foreach (actor; inventions)
                me.despawn(actor);
            inventions = null;
            joining = joining.init;
            stage = 0;
            frenzy = false;
        }

        void on(ref CreatureContext me, const ref Reset e) { clear(me); }
        void on(ref CreatureContext me, const ref Died e) { clear(me); }
    }

    @creature("npc_wrath_iron_sludge")
    struct IronSludge
    {
        enum Step : ubyte { volley }
        Schedule!Step steps;
        void on(ref CreatureContext me, const ref Spawned e) { me.castSelf(50_777, triggered: true); }
        void on(ref CreatureContext me, const ref EnteredCombat e) { steps.every(Step.volley, 4.seconds, 6.seconds); }
        void on(ref CreatureContext me, Step step) { me.castSelf(50_838); }
        void on(ref CreatureContext me, const ref Reset e) { steps.clear(); }
    }
}
