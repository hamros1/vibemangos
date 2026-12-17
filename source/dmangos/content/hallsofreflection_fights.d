/// The commanders, the spirit waves and the undead who block the escape.
module dmangos.content.hallsofreflection_fights;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    private enum uint phantom = 38_567; // a mage's hallucination
    private enum uint suffering = 72_368, sufferingHeroic = 72_369;
    private enum uint scourge = 38_173, priest = 38_175, mage = 38_172, rifleman = 38_176;
    private enum uint ghoul = 36_940, witch = 36_941, reflection = 37_068;
    private enum uint hallucination = 72_342, clone = 69_828;
    private enum uint[3] hopelessness = [72_395, 72_396, 72_397];
    immutable SpellRule[] spellRules = [
        SpellRule(hopelessness[0], explicitTargetEffects: 3), SpellRule(hopelessness[1], explicitTargetEffects: 3),
        SpellRule(hopelessness[2], explicitTargetEffects: 3), SpellRule(72_373, explicitTargetEffects: 2),
        SpellRule(72_435, areaSeenFromCenter: true), SpellRule(72_452, areaSeenFromCenter: true),
        SpellRule(70_145, areaSeenFromCenter: true),
        SpellRule(69_184, explicitTargetEffects: 3), SpellRule(70_399, explicitTargetEffects: 3),
        SpellRule(70_063, areaSeenFromCenter: true), SpellRule(69_784, explicitTargetEffects: 1),
        SpellRule(70_224, explicitTargetEffects: 1), SpellRule(67_541, pulsesOnCreature: true),
        SpellRule(69_780, pulsesOnCreature: true),
        SpellRule(69_768, pulsesOnCreature: false), // (the walls of ice are the copy's script's)
    ];

    @creature("npc_wrath_falric")
    struct Falric
    {
        enum Step : ubyte { strike, despair, horror }
        Schedule!Step steps;
        ubyte fallen;
        EntityRef[5] victims;

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            me.zoneCombat();
            steps.every(Step.strike, 4.seconds, 7.seconds);
            steps.every(Step.despair, 8.seconds, 15.seconds);
            steps.every(Step.horror, 15.seconds, 26.seconds);
        }

        void on(ref CreatureContext me, const ref Damaged e)
        {
            enum ubyte[3] thresholds = [66, 33, 10];
            if (!e.after || fallen == thresholds.length || e.after > thresholds[fallen])
                return;
            const count = me.playersNear(75, victims[]);
            foreach (player; victims[0 .. count])
            {
                if (fallen)
                    me.removeAura(player, hopelessness[fallen - 1]);
                me.castSpell(hopelessness[fallen], player, triggered: true);
            }
            ++fallen;
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.strike: me.castSpell(72_422); break;
            case Step.despair:
                me.sayText(37_945); // "Despair... so delicious..."
                if (const target = me.selectTarget(Pick.random, PickFilter.player))
                    me.castSpell(72_426, target);
                break;
            case Step.horror:
                me.sayText(37_946); // "Fear... so exhilarating..."
                me.castSelf(72_435);
                break;
            }
        }

        private void clear(ref CreatureContext me)
        {
            steps.clear();
            foreach (player; victims)
                if (player)
                    foreach (spell; hopelessness)
                        me.removeAura(player, spell);
            fallen = 0;
            victims = victims.init;
        }

        void on(ref CreatureContext me, const ref Reset e) { clear(me); }
        void on(ref CreatureContext me, const ref Died e) { clear(me); }
    }

    @creature("npc_wrath_marwyn")
    struct Marwyn
    {
        enum Step : ubyte { strike, well, corruption, share }
        Schedule!Step steps;

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            me.zoneCombat();
            steps.every(Step.strike, 5.seconds, 9.seconds);
            steps.every(Step.well, 10.seconds, 16.seconds);
            steps.every(Step.corruption, 14.seconds, 22.seconds);
            steps.every(Step.share, 8.seconds, 13.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.strike: me.castSpell(72_360); break;
            case Step.well:
                if (const target = me.selectTarget(Pick.random, PickFilter.player))
                    me.castSpell(72_362, target);
                break;
            case Step.corruption:
                me.sayOneOf(37_954, 37_955); // "Your flesh shall decay before your very eyes!", "Waste away into nothingness!"
                me.castSelf(72_363);
                break;
            case Step.share:
                if (const target = me.selectTarget(Pick.random, PickFilter.player))
                    me.castSpell(suffering, target);
                break;
            }
        }

        void on(ref CreatureContext me, const ref Reset e) { steps.clear(); }
    }

    @spell("spell_wrath_reflection_shared_suffering") @spellIds(suffering, sufferingHeroic)
    struct SharedSuffering
    {
        void on(ref SpellContext spell, const ref AuraTicked e)
        {
            if (e.effect == 0)
                spell.setAuraValue(e.target, spell.spellId, e.amount * cast(int)(e.ticks - e.tick));
        }

        void on(ref SpellContext spell, const ref AuraEnded e)
        {
            if (e.effect == 0 && !e.expired && e.value > 0 && spell.health(e.target))
                spell.castCustom(e.caster, 72_373, e.target, [0, e.value, 0], 2);
        }
    }

    @creature("npc_wrath_spectral_footman", "npc_wrath_tortured_rifleman", "npc_wrath_phantom_mage",
        "npc_wrath_ghostly_priest", "npc_wrath_shadowy_mercenary", "npc_wrath_phantom_hallucination")
    struct RestlessSpirit
    {
        enum Step : ubyte { strike, special, defense, finishing }
        Schedule!Step steps;
        ubyte role;
        bool mirrored;

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            switch (me.self.entry)
            {
            case scourge: role = 0; break;
            case rifleman: role = 1; break;
            case mage: role = 2; break;
            case phantom:
                role = 2;
                mirrored = true;
                break;
            case priest: role = 3; break;
            default: role = 4; break;
            }
            if (role >= 1 && role <= 3)
                me.rangedMode(on: true, distance: 18);
            steps.every(Step.strike, 3.seconds, 6.seconds);
            steps.every(Step.special, 7.seconds, 11.seconds);
            steps.every(Step.defense, 9.seconds, 14.seconds);
            steps.every(Step.finishing, 13.seconds, 17.seconds);
        }

        void on(ref CreatureContext me, const ref Died e)
        {
            if (me.self.entry == phantom)
                me.castSelf(72_344, triggered: true); // it bursts
        }

        private void mend(ref CreatureContext me)
        {
            EntityRef weakest = me.self;
            foreach (entry; [scourge, rifleman, mage, priest, 38_177u])
            {
                EntityRef[6] peers;
                foreach (soldier; peers[0 .. me.creaturesNearby(entry, 30, peers[])])
                    if (me.healthPercentOf(soldier) < me.healthPercentOf(weakest))
                        weakest = soldier;
            }
            if (me.healthPercentOf(weakest) < 85)
                me.castSpell(72_322, weakest);
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.strike:
                enum uint[5] primary = [72_198, 72_208, 72_163, 72_318, 72_329];
                me.castSpell(primary[role]);
                break;
            case Step.special:
                enum uint[5] bonus = [72_194, 72_222, 72_166, 72_320, 72_326];
                if (const target = me.selectTarget(Pick.random, PickFilter.player))
                    me.castSpell(bonus[role], target);
                break;
            case Step.defense:
                if (role == 0 || role == 1)
                    me.castSelf(role == 0 ? 72_203 : 72_215);
                else if (role == 3)
                    mend(me);
                else
                    me.castSpell(role == 2 ? 72_169 : 72_335);
                break;
            case Step.finishing:
                if (role == 2 && !mirrored)
                {
                    mirrored = true;
                    me.castSelf(hallucination, triggered: true);
                }
                else if (role)
                {
                    enum uint[5] finisher = [0, 72_268, 72_171, 72_321, 72_333];
                    if (const target = me.selectTarget(Pick.random, PickFilter.player))
                        me.castSpell(finisher[role], target);
                }
                break;
            }
        }

        void on(ref CreatureContext me, const ref Reset e)
        {
            steps.clear();
            mirrored = false;
        }
    }

    @creature("npc_wrath_frostsworn_general")
    struct FrostswornGeneral
    {
        enum Step : ubyte { shield, spikes, reflect }
        Schedule!Step steps;
        EntityRef[] doubles;

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            me.zoneCombat();
            steps.every(Step.shield, 6.seconds, 12.seconds);
            steps.every(Step.spikes, 10.seconds, 14.seconds);
            steps.every(Step.reflect, 14.seconds, 28.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.shield:
                if (const target = me.selectTarget(Pick.farthest, PickFilter.player | PickFilter.notInMelee))
                    if (me.castSpell(69_222, target) == ActionResult.ok)
                        me.castSelf(69_241, triggered: true); // (without it till it comes back)
                break;
            case Step.spikes:
                if (const target = me.selectTarget(Pick.random, PickFilter.player))
                    me.castSpell(69_184, target);
                break;
            case Step.reflect:
                me.castSelf(69_223, triggered: true);
                EntityRef[5] players;
                foreach (original; players[0 .. me.playersNear(70, players[])])
                {
                    Location at;
                    if (me.locationOf(original, at))
                    {
                        at.x += 6;
                        if (const copy = me.summon(reflection, at, 26_000, original))
                        {
                            doubles ~= copy;
                            me.castAs(original, clone, copy, triggered: true);
                        }
                    }
                }
                break;
            }
        }

        private void clear(ref CreatureContext me)
        {
            steps.clear();
            foreach (copy; doubles)
                me.despawn(copy);
            doubles = null;
        }
        void on(ref CreatureContext me, const ref Reset e) { clear(me); }
        void on(ref CreatureContext me, const ref Died e) { clear(me); }
    }

    @creature("npc_wrath_spiritual_reflection")
    struct ReflectionSoul
    {
        enum Step : ubyte { strike }
        Schedule!Step steps;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.unitFlags(UnitFlag.immuneToPlayer, set: false);
            me.castSelf(69_861, triggered: true);
        }

        void on(ref CreatureContext me, const ref EnteredCombat e) { steps.every(Step.strike, 3.seconds, 5.seconds); }
        void on(ref CreatureContext me, Step step) { me.castSpell(69_933); }
        void on(ref CreatureContext me, const ref Died e) { me.castSelf(69_900, triggered: true); }
    }

    @creature("npc_wrath_quel_delar")
    struct QuelDelar
    {
        enum Step : ubyte { strike, whirlwind }
        Schedule!Step steps;

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            me.zoneCombat();
            steps.every(Step.strike, 4.seconds, 7.seconds);
            steps.every(Step.whirlwind, 7.seconds, 13.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            if (step == Step.strike)
                me.castSpell(29_426);
            else
                me.castSelf(67_541);
        }

        void on(ref CreatureContext me, const ref Reset e) { steps.clear(); }
    }

    @creature("boss_wrath_reflection_lich_king_pursuer")
    struct LichKingPursuer
    {
        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.melee(on: false);
            me.combatMovement(on: false);
        }
    }

    @creature("npc_wrath_raging_ghoul", "npc_wrath_risen_witch_doctor", "npc_wrath_lumbering_abomination")
    struct EscapeAttacker
    {
        enum Step : ubyte { strike, special }
        Schedule!Step steps;

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            if (me.self.entry != ghoul)
                steps.every(Step.special, 7.seconds, 12.seconds);
            else
                me.castSpell(70_150, e.enemy, triggered: true);
            steps.every(Step.strike, 4.seconds, 8.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            if (me.self.entry == witch)
                me.castSpell(step == Step.strike ? 70_080 : 70_144);
            else if (me.self.entry == ghoul)
                me.castSpell(40_505);
            else if (step == Step.strike)
                me.castSpell(40_505);
            else
                me.castSpell(70_176);
        }

        void on(ref CreatureContext me, const ref Reset e) { steps.clear(); }
    }
}
