/// The priests of Gundrak, the Colossus's two elementals, and heroic Eck.
module dmangos.content.gundrak_fights;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;
import dmangos.scripting.encounter : between;
import std.algorithm.searching : canFind;

static if (isWotlk)
{
    import dmangos.content.northrend_feats : featHolds, featLost, timeFeat;
    import dmangos.content.gundrak : colossus, elemental;

    private enum uint viper = 29_680, constrictor = 29_713, snake = 29_742, spirit = 29_791;
    private enum uint grip = 55_093, wrapped = 55_126, transformation = 55_098, frozen = 16_245;
    private enum uint mojoFrenzy = 55_163, mortalStrikes = 54_715;
    private enum uint altarRises = 31_199; // "As %s falls, the altar set into the floor begins to glow..."
    // The criteria: five impaled by Gal'darah, no Moorabi turned mammoth, no one wrapped by Slad'ran's snakes.
    private enum uint shareTheLove = 7583, lessRabi = 7319, whySnakes = 7363;
    private enum uint rhino = 55_297, impaled = 54_958;
    private enum Tag mergeOnly = tag!"gundrak.first_elemental", merge = tag!"gundrak.elemental_merge";
    private immutable Location[3] snakeHoles = [Location(1783.81, 646.64, 133.95, 3.72),
        Location(1765.66, 646.54, 134.02, 5.11), Location(1775.03, 606.59, 134.16, 1.43)];

    immutable SpellRule[] spellRules = [SpellRule(wrapped, summonsWildCreature: true),
        SpellRule(54_849, pulsesOnCreature: true), SpellRule(54_878, explicitTargetEffects: 1),
        SpellRule(55_250, pulsesOnCreature: true), SpellRule(impaled, explicitTargetEffects: 1),
        SpellRule(55_218, effectChances: [100, 0, 100])];

    immutable VoiceRule[] voiceRules = [
        VoiceRule(29_304, aggro: [31_711], kill: [31_712, 31_713, 31_714], death: [31_715]), // Slad'ran
        VoiceRule(29_305, aggro: [31_427], kill: [31_430, 31_431, 31_432], death: [31_433]), // Moorabi
        VoiceRule(29_306, aggro: [32_534], kill: [32_540, 32_541, 32_542], death: [32_543]), // Gal'darah
        VoiceRule(elemental, death: [31_226]),
    ];

    @creature("npc_wrath_slad_ran")
    struct SladRan
    {
        enum Step : ubyte { bite, bolt, nova, vipers, constrictors }
        Schedule!Step steps;
        EntityRef[] serpents;

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            me.zoneCombat();
            me.signalDungeon(featHolds, whySnakes);
            me.signalDungeon(timeFeat, 20_573); // failed by a snake wrap
            steps.every(Step.bite, 5.seconds, 12.seconds);
            steps.every(Step.bolt, 8.seconds, 11.seconds);
            steps.every(Step.nova, 14.seconds, 17.seconds);
        }

        void on(ref CreatureContext me, const ref Damaged e)
        {
            if (!e.after)
                return;
            if (e.crossed(90))
            {
                me.sayText(30_369);
                steps.every(Step.vipers, 1.seconds, 8.seconds);
            }
            if (e.crossed(me.heroic ? 75 : 50))
            {
                me.sayText(30_370);
                steps.after(Step.constrictors, 1.seconds);
            }
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.bite: me.castSpell(48_287); break;
            case Step.bolt:
                if (const player = me.selectTarget(Pick.random, PickFilter.player))
                    me.castSpell(54_970, player);
                break;
            case Step.nova:
                me.sayText(30_757); // "%s begins to cast Poison Nova!"
                me.castSelf(55_081);
                break;
            case Step.vipers:
                foreach (_; 0 .. 2)
                    callSerpent(me, viper);
                break;
            case Step.constrictors:
                callSerpent(me, constrictor);
                steps.after(step, between(me, 3000, 5000));
                break;
            }
        }

        private void callSerpent(ref CreatureContext me, uint entry)
        {
            if (const add = me.summon(entry, snakeHoles[me.random(3)], 0, me.victim))
                serpents ~= add;
        }

        private void clear(ref CreatureContext me)
        {
            steps.clear();
            foreach (actor; serpents)
                me.despawn(actor);
            serpents = null;
        }
        void on(ref CreatureContext me, const ref Reset e) { clear(me); }
        void on(ref CreatureContext me, const ref Died e)
        {
            me.sayText(altarRises);
            clear(me);
        }
    }

    @creature("npc_wrath_slad_ran_viper", "npc_wrath_slad_ran_constrictor")
    struct Serpent
    {
        enum Step : ubyte { attack }
        Schedule!Step steps;
        void on(ref CreatureContext me, const ref EnteredCombat e) { steps.every(Step.attack, 4.seconds, 5.seconds); }
        void on(ref CreatureContext me, Step step)
        {
            me.castSpell(me.self.entry == constrictor ? grip : 54_987);
        }
        void on(ref CreatureContext me, const ref Reset e) { steps.clear(); }
    }

    @spell("spell_wrath_gundrak_constrictor_grip") @spellIds(grip)
    struct ConstrictorGrip
    {
        void on(ref SpellContext spell, const ref AuraStacked e)
        {
            if (e.target.isPlayer && e.stacks >= 5 && !spell.hasAura(e.target, wrapped))
            {
                spell.removeAura(e.target, grip);
                spell.castSpell(e.target, wrapped, e.target);
            }
        }
    }

    @creature("npc_wrath_gundrak_snake_wrap")
    struct SnakeWrap
    {
        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.signalDungeon(featLost, whySnakes);
        }
        void on(ref CreatureContext me, const ref Died e) { me.removeAura(me.owner, wrapped); }
        void on(ref CreatureContext me, const ref Unsummoned e) { me.removeAura(me.owner, wrapped); }
    }

    @creature("npc_wrath_moorabi")
    struct Moorabi
    {
        enum Step : ubyte { stab, tremor, shout, attempt }
        Schedule!Step steps;
        bool mammoth;

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            me.zoneCombat();
            me.signalDungeon(featHolds, lessRabi);
            me.castSelf(mojoFrenzy, triggered: true);
            steps.every(Step.stab, 4.seconds, 8.seconds);
            steps.every(Step.tremor, 9.seconds, 13.seconds);
            steps.every(Step.shout, 14.seconds, 19.seconds);
            steps.after(Step.attempt, 11.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.stab: me.castSpell(mammoth ? 55_102 : 55_104); break;
            case Step.tremor:
                if (me.random(2))
                    me.sayText(31_429);
                me.castSelf(mammoth ? 55_101 : 55_142);
                break;
            case Step.shout: me.castSelf(mammoth ? 55_100 : 55_106); break;
            case Step.attempt:
                if (mammoth)
                    break;
                const percent = me.healthPercent;
                if (me.castSelf(transformation) == ActionResult.ok)
                {
                    me.sayText(30_385); // "%s begins to transform!"
                    me.sayText(31_428);
                }
                steps.after(Step.attempt, (percent < 50 ? 6 : 10).seconds);
                break;
            }
        }

        void on(ref CreatureContext me, const ref CreatureCastFinished e)
        {
            if (e.spell == transformation)
            {
                mammoth = true;
                me.signalDungeon(featLost, lessRabi);
                me.sayText(30_388); // "%s transforms into a Mammoth!"
                steps.cancel(Step.attempt);
            }
        }
        void on(ref CreatureContext me, const ref Reset e)
        {
            steps.clear();
            mammoth = false;
            me.removeAura(me.self, transformation);
            me.removeAura(me.self, mojoFrenzy);
        }
        void on(ref CreatureContext me, const ref Died e) { me.sayText(altarRises); }
    }

    /// Moorabi's Mojo Frenzy "increases the casting speed proportionally with the amount of damage taken": four
    /// hundredths faster for each hundredth of his health gone, so his Transformation is ever harder to interrupt.
    @spell("spell_wrath_moorabi_mojo_frenzy") @spellIds(mojoFrenzy)
    struct MojoFrenzy
    {
        enum uint castSpeed = 55_096, perHundredth = 4;

        void on(ref SpellContext s, const ref AuraTicked e)
        {
            s.consume();
            const whole = s.maxHealth(e.target);
            if (!whole)
                return;
            const lost = 100 - cast(int) (ulong(s.health(e.target)) * 100 / whole);
            if (lost)
                s.castCustom(e.target, castSpeed, e.target, [lost * perHundredth, 0, 0]);
        }
    }

    @creature("npc_wrath_drakkari_colossus")
    struct Colossus
    {
        enum Step : ubyte { blow, watch }
        Schedule!Step steps;
        EntityRef inner;
        ubyte nextHealth;

        void on(ref CreatureContext me, const ref Spawned e) { me.deathPrevention(on: true); }
        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            nextHealth = 50;
            me.zoneCombat();
            me.castSelf(mortalStrikes, triggered: true);
            steps.every(Step.blow, 6.seconds, 11.seconds);
        }

        void on(ref CreatureContext me, const ref Damaged e)
        {
            if (inner || !nextHealth || e.after > nextHealth)
                return;
            inner = me.summon(elemental, me.location, 0, e.attacker);
            if (!inner)
                return;
            const first = nextHealth == 50;
            nextHealth = first ? 5 : 0;
            me.signal(inner, mergeOnly, first);
            me.castSelf(54_850, triggered: true);
            me.castSelf(frozen, triggered: true);
            me.unitFlags(UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc);
            me.holdCombat(on: true);
            me.combatMovement(on: false);
            me.melee(on: false);
            steps.cancel(Step.blow);
            steps.every(Step.watch, 3.seconds);
        }

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id != merge || e.from != inner)
                return;
            inner = EntityRef.init;
            thaw(me);
            steps.cancel(Step.watch);
            steps.every(Step.blow, 3.seconds, 10.seconds);
            me.zoneCombat();
        }

        void on(ref CreatureContext me, Step step)
        {
            if (step == Step.blow)
                me.castSpell(54_719);
            else
            {
                EntityRef[1] players;
                if (!me.playersNear(75, players[]))
                {
                    me.holdCombat(on: false);
                    me.evade();
                }
            }
        }

        private void thaw(ref CreatureContext me)
        {
            me.holdCombat(on: false);
            me.removeAura(me.self, frozen);
            me.unitFlags(UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc, set: false);
            me.combatMovement(on: true);
            me.melee(on: true);
        }

        void on(ref CreatureContext me, const ref Reset e)
        {
            steps.clear();
            if (inner)
                me.despawn(inner);
            inner = EntityRef.init;
            thaw(me);
        }
    }

    @creature("npc_wrath_drakkari_elemental")
    struct DrakkariElemental
    {
        enum Step : ubyte { surge, melt }
        Schedule!Step steps;
        bool returning;

        void on(ref CreatureContext me, const ref Spawned e) { me.castSelf(54_888, triggered: true); }
        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            me.zoneCombat();
            me.castSelf(54_849, triggered: true);
            steps.every(Step.surge, 6.seconds, 12.seconds);
        }

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id == mergeOnly && e.from == me.owner)
            {
                returning = e.value != 0;
                me.deathPrevention(on: returning);
            }
        }

        void on(ref CreatureContext me, const ref Damaged e)
        {
            if (!returning || e.after > 50)
                return;
            returning = false;
            me.holdCombat(on: true);
            me.unitFlags(UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc);
            me.melee(on: false);
            me.combatMovement(on: false);
            steps.clear();
            me.sayText(30_717); // "%s gathers its mojo and surges forward..."
            me.castSpell(54_878, me.owner, triggered: true);
            steps.after(Step.melt, 2.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            if (step == Step.surge)
            {
                if (const target = me.selectTarget(Pick.random, PickFilter.player))
                    me.castSpell(54_801, target);
            }
            else
            {
                me.signal(me.owner, merge);
                me.despawn(1);
            }
        }
    }

    @creature("npc_wrath_eck_the_ferocious")
    struct Eck
    {
        enum Step : ubyte { bite, spit, leap, warning, frenzy }
        Schedule!Step steps;
        bool berserk;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.sayText(30_740); // "Something stirs in the pool of mojo..."
        }

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            me.zoneCombat();
            steps.every(Step.bite, 5.seconds, 10.seconds);
            steps.every(Step.spit, 9.seconds, 13.seconds);
            steps.every(Step.leap, 15.seconds, 19.seconds);
            steps.after(Step.warning, between(me, 76_000, 78_000));
            steps.after(Step.frenzy, 90.seconds);
        }
        void on(ref CreatureContext me, const ref Damaged e)
        {
            if (!berserk && e.after && e.after <= 20)
                steps.after(Step.frenzy, 1.msecs);
        }
        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.bite: me.castSpell(55_813); break;
            case Step.spit: me.castSpell(55_814); break;
            case Step.leap:
                if (const target = me.selectTarget(Pick.random, PickFilter.player | PickFilter.notVictim))
                {
                    me.resetThreat();
                    me.castSpell(55_815, target);
                    me.attack(target);
                }
                break;
            case Step.warning: me.sayText(30_727); break; // "%s grows increasingly crazed!"
            case Step.frenzy:
                berserk = true;
                me.castSelf(55_816, triggered: true);
                break;
            }
        }
        void on(ref CreatureContext me, const ref Reset e) { steps.clear(); berserk = false; }
    }

    @spell("spell_wrath_eck_residue") @spellIds(55_814)
    struct EckResidue
    {
        void on(ref SpellContext spell, const ref EffectHit e)
        {
            if (e.effect == 0 && e.target.isPlayer)
                spell.castSpell(e.target, 55_817, e.target);
        }
    }

    @creature("npc_wrath_gal_darah")
    struct GalDarah
    {
        enum Step : ubyte { change, whirlwind, stampede, stomp, puncture, charge, release }
        Schedule!Step steps;
        EntityRef[] rhinoceroses, victims;
        bool transformed;

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            me.zoneCombat();
            victims = null;
            me.signalDungeon(featLost, shareTheLove);
            trollForm(me);
        }

        private void trollForm(ref CreatureContext me)
        {
            steps.clear();
            transformed = false;
            me.removeAura(me.self, rhino);
            me.removeAura(me.self, impaled);
            steps.every(Step.whirlwind, 6.seconds, 13.seconds);
            steps.every(Step.stampede, 10.seconds, 15.seconds);
            steps.after(Step.change, 22.seconds);
        }

        private void rhinoForm(ref CreatureContext me)
        {
            steps.clear();
            transformed = true;
            me.castSelf(rhino, triggered: true);
            me.castSelf(55_285, triggered: true);
            me.sayOneOf(32_535, 32_536);
            steps.every(Step.stomp, 5.seconds, 12.seconds);
            steps.every(Step.puncture, 8.seconds, 11.seconds);
            steps.every(Step.charge, 11.seconds, 13.seconds);
            steps.after(Step.change, 31.seconds);
        }

        private void stampede(ref CreatureContext me)
        {
            const player = me.selectTarget(Pick.random, PickFilter.player);
            Location at;
            if (!player || !me.locationOf(player, at))
                return;
            me.sayOneOf(32_537, 32_538, 32_539);
            me.castSpell(55_218, player, triggered: true);
            at.x += 8;
            if (const echo = me.summon(spirit, at, 5000))
            {
                rhinoceroses ~= echo;
                me.castAs(echo, 59_823, player, triggered: true);
            }
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.change:
                if (transformed)
                    trollForm(me);
                else
                    rhinoForm(me);
                break;
            case Step.whirlwind: me.castSelf(55_250); break;
            case Step.stampede: stampede(me); break;
            case Step.stomp: me.castSelf(55_292); break;
            case Step.puncture: me.castSpell(me.heroic ? 59_826 : 55_276); break;
            case Step.charge:
                if (const player = me.selectTarget(Pick.random, PickFilter.player | PickFilter.notVictim))
                {
                    me.castSpell(54_956, player, triggered: true);
                    me.sayText(30_718, player); // "$n is impaled!"
                    me.castAs(player, impaled, me.self, triggered: true);
                    steps.after(Step.release, 4.seconds);
                    if (!victims.canFind(player))
                        victims ~= player;
                    if (victims.length == 5)
                        me.signalDungeon(featHolds, shareTheLove);
                }
                break;
            case Step.release: me.removeAura(me.self, impaled); break;
            }
        }
        private void clear(ref CreatureContext me)
        {
            steps.clear();
            foreach (actor; rhinoceroses)
                me.despawn(actor);
            rhinoceroses = null;
            transformed = false;
            me.removeAura(me.self, rhino);
            me.removeAura(me.self, impaled);
            EntityRef[5] players;
            foreach (player; players[0 .. me.playersNear(85, players[])])
            {
                me.removeAura(player, 55_276);
                me.removeAura(player, 59_826);
            }
        }
        void on(ref CreatureContext me, const ref Reset e) { clear(me); }
        void on(ref CreatureContext me, const ref Died e) { clear(me); }
    }
}
