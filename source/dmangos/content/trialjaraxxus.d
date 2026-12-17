/// Lord Jaraxxus, his portals, and the aid players need through Incinerate Flesh.
module dmangos.content.trialjaraxxus;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;
import dmangos.scripting.encounter : retry;

static if (isWotlk)
{
    import dmangos.content.trialofcrusader : mistressesLeft, trialMode, trialState;

    private enum uint jaraxxus = 34_780, volcano = 34_813, portal = 34_825, flame = 34_784;
    private enum uint infernal = 34_815, mistress = 34_826, inferno = 66_242;
    private enum uint[4] fireball = [66_532, 66_963, 66_964, 66_965], lightning = [66_528, 67_029, 67_030, 67_031];
    private enum uint[4] incinerate = [66_237, 67_049, 67_050, 67_051], power = [66_228, 67_106, 67_107, 67_108];
    private enum uint[4] legion = [66_197, 68_123, 68_124, 68_125], flameDamage = [66_877, 67_070, 67_071, 67_072];
    private enum uint[4] kisses = [66_334, 67_905, 67_906, 67_907];
    private immutable Location arena = Location(563.67f, 139.57f, 393.84f, 4.71f);

    immutable SpellRule[] spellRules = [
        SpellRule(legion[0], explicitTargetEffects: 1), SpellRule(legion[1], explicitTargetEffects: 1),
        SpellRule(legion[2], explicitTargetEffects: 1), SpellRule(legion[3], explicitTargetEffects: 1),
        SpellRule(incinerate[0], effectChances: [100, 100, 0]), SpellRule(incinerate[1], effectChances: [100, 100, 0]),
        SpellRule(incinerate[2], effectChances: [100, 100, 0]), SpellRule(incinerate[3], effectChances: [100, 100, 0]),
        // (a volcano's infernals and a portal's mistresses come by its script)
        SpellRule(66_252, pulsesOnCreature: false), SpellRule(67_067, pulsesOnCreature: false),
        SpellRule(67_068, pulsesOnCreature: false), SpellRule(67_069, pulsesOnCreature: false),
        SpellRule(66_263, pulsesOnCreature: false), SpellRule(67_103, pulsesOnCreature: false),
        SpellRule(67_104, pulsesOnCreature: false), SpellRule(67_105, pulsesOnCreature: false),
        SpellRule(inferno, pulsesOnCreature: true), SpellRule(67_059, pulsesOnCreature: true),
        SpellRule(67_060, pulsesOnCreature: true), SpellRule(67_061, pulsesOnCreature: true),
        SpellRule(66_495, pulsesOnCreature: true), SpellRule(67_045, pulsesOnCreature: true),
        SpellRule(67_046, pulsesOnCreature: true), SpellRule(67_047, pulsesOnCreature: true),
    ];

    @creature("boss_wrath_lord_jaraxxus")
    struct Jaraxxus
    {
        enum Step : ubyte { fire, lightning, incinerate, power, legion, portal, eruption, berserk }
        Schedule!Step steps;
        EntityRef[] gateways;
        ubyte mode;

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            mode = cast(ubyte)(me.askDungeon(trialMode) & 3);
            me.zoneCombat();
            steps.after(Step.fire, 5.seconds);
            steps.after(Step.lightning, 11.seconds);
            steps.after(Step.incinerate, 19.seconds);
            steps.after(Step.legion, 25.seconds);
            steps.every(Step.power, (13 + me.random(14)).seconds, 47.seconds);
            steps.every(Step.portal, 20.seconds, 120.seconds);
            steps.every(Step.eruption, 80.seconds, 120.seconds);
            steps.after(Step.berserk, 600.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.fire:
                steps.after(step, me.castSpell(fireball[mode]) == ActionResult.ok ? 12.seconds : retry);
                break;
            case Step.lightning:
                steps.after(step, castAtRaider(me, lightning[mode]) ? 12.seconds : retry);
                break;
            case Step.incinerate:
                // "$n has Incinerate Flesh! Heal $g him:her;!" and "FLESH FROM BONE!"
                const burnt = castAtRaider(me, incinerate[mode], 35_195);
                if (burnt)
                    me.sayText(35_735);
                steps.after(step, burnt ? 22.seconds : retry);
                break;
            case Step.legion: // "$n has Legion Flames!"
                steps.after(step, castAtRaider(me, legion[mode], 35_194) ? 27.seconds : retry);
                break;
            case Step.power:
                foreach (_; 0 .. ((mode & 1) ? 10 : 5))
                    me.castSelf(power[mode], triggered: true);
                break;
            case Step.portal:
                me.sayText(35_190); // "%s creates a Nether Portal!"
                me.sayText(35_736); // "Come forth, sister! Your master calls!"
                openGate(me, portal);
                break;
            case Step.eruption:
                me.sayText(35_191); // "%s creates an Infernal Volcano!"
                me.sayText(35_737); // "IN-FER-NO!"
                openGate(me, volcano);
                break;
            case Step.berserk:
                me.sayText(34_057); // "%s goes into a berserker rage!"
                me.castSelf(47_008, triggered: true);
                break;
            }
        }

        private bool castAtRaider(ref CreatureContext me, uint spell, uint warning = 0)
        {
            const ranged = me.selectTarget(Pick.random, PickFilter.player | PickFilter.notVictim);
            const player = ranged ? ranged : me.victim;
            if (!player || me.castSpell(spell, player) != ActionResult.ok)
                return false;
            if (warning)
                me.sayText(warning, player);
            return true;
        }

        private void openGate(ref CreatureContext me, uint entry)
        {
            import std.math : cos, sin;

            Location at = arena;
            const angle = me.random(360) * 0.017453293f;
            at.x += 22 * cos(angle);
            at.y += 22 * sin(angle);
            if (const gate = me.summon(entry, at))
                gateways ~= gate;
        }

        private void clean(ref CreatureContext me)
        {
            steps.clear();
            foreach (gate; gateways)
                me.despawn(gate);
            gateways = null;
            EntityRef[25] nearby;
            foreach (entry; [infernal, mistress]) // those whose gate was destroyed too
                foreach (add; nearby[0 .. me.creaturesNearby(entry, 150, nearby[])])
                    me.despawn(add);
        }
        void on(ref CreatureContext me, const ref Died e)
        {
            EntityRef[25] nearby;
            int left;
            foreach (add; nearby[0 .. me.creaturesNearby(mistress, 150, nearby[])])
                left += me.alive(add);
            me.signalDungeon(mistressesLeft, left);
            clean(me);
        }
        void on(ref CreatureContext me, const ref Reset e) { clean(me); }
        void on(ref CreatureContext me, const ref Unsummoned e) { clean(me); }
    }

    private mixin template Gateway(uint entry)
    {
        enum Step : ubyte { summon, watch }
        Schedule!Step steps;
        EntityRef[] guards;
        ubyte maximum, emitted;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            const mode = me.askDungeon(trialMode);
            const heroic = (mode & 2) != 0;
            me.reactState(Reaction.passive);
            me.unitFlags(UnitFlag.uninteractible | UnitFlag.immuneToPlayer, set: !heroic);
            static if (entry == volcano)
            {
                maximum = heroic ? 0 : 3;
                me.castSelf([66_252u, 67_067, 67_068, 67_069][mode & 3], triggered: true);
                steps.every(Step.summon, 4.seconds, 6.seconds);
            }
            else
            {
                maximum = heroic ? 0 : 1;
                me.castSelf([66_263u, 67_103, 67_104, 67_105][mode & 3], triggered: true);
                steps.every(Step.summon, 4.seconds, 15.seconds);
            }
            steps.every(Step.watch, 2.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            if (step == Step.watch)
            {
                if (me.askDungeon(trialState) != EncounterState.inProgress)
                {
                    clean(me);
                    me.despawn(1);
                }
                return;
            }
            const parent = me.creatureNearby(jaraxxus, 95);
            if (!parent)
            {
                clean(me);
                me.despawn(1);
                return;
            }
            EntityRef[25] nearby;
            const count = me.playersNear(75, nearby[]);
            const chosen = count ? nearby[me.random(cast(uint)count)] : EntityRef.init;
            if (const add = me.summon(entry == volcano ? infernal : mistress, me.location))
            {
                guards ~= add;
                if (chosen)
                    me.attack(add, chosen);
            }
            if (maximum && ++emitted >= maximum)
                steps.cancel(Step.summon);
        }

        private void clean(ref CreatureContext me)
        {
            foreach (add; guards)
                me.despawn(add);
            guards = null;
        }
        void on(ref CreatureContext me, const ref Unsummoned e) { clean(me); }
    }

    @creature("npc_wrath_infernal_volcano")
    struct Volcano { mixin Gateway!volcano; }
    @creature("npc_wrath_nether_portal")
    struct Portal { mixin Gateway!portal; }

    @creature("npc_wrath_felflame_infernal")
    struct Felflame
    {
        enum Step : ubyte { charge, fire }
        Schedule!Step steps;
        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            steps.every(Step.charge, 5.seconds, 12.seconds);
            steps.every(Step.fire, 10.seconds, 12.seconds);
        }
        void on(ref CreatureContext me, Step step)
        {
            if (step == Step.charge)
            {
                if (const player = me.selectTarget(Pick.random, PickFilter.player))
                    me.castSpell(66_493, player, triggered: true);
            }
            else
                me.castSelf(66_495);
        }
        void on(ref CreatureContext me, const ref Reset e) { steps.clear(); }
    }

    @creature("npc_wrath_mistress_of_pain")
    struct Mistress
    {
        enum Step : ubyte { slash, leap, kiss }
        Schedule!Step steps;
        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            steps.every(Step.slash, 5.seconds, 10.seconds);
            steps.every(Step.leap, 6.seconds, 11.seconds);
            if (me.askDungeon(trialMode) & 2)
                steps.every(Step.kiss, 8.seconds, 17.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.slash: me.castSpell(66_378); break;
            case Step.leap:
                if (const victim = me.selectTarget(Pick.random, PickFilter.player))
                    me.castSpell(66_316, victim);
                break;
            case Step.kiss: kiss(me); break;
            }
        }

        /// Two casters at a time with ten raiders, five with twenty-five.
        private void kiss(ref CreatureContext me)
        {
            const mode = me.askDungeon(trialMode) & 3;
            EntityRef[25] nearby;
            auto count = me.playersNear(100, nearby[]);
            for (size_t i; i < count;)
                if (me.power(nearby[i], Power.mana) > 0)
                    ++i;
                else
                    nearby[i] = nearby[--count];
            foreach (_; 0 .. (mode & 1) ? 5 : 2)
            {
                if (!count)
                    return;
                const index = me.random(cast(uint)count);
                me.castSpell(kisses[mode], nearby[index], triggered: true);
                nearby[index] = nearby[--count];
            }
        }

        void on(ref CreatureContext me, const ref Reset e) { steps.clear(); }
    }

    @creature("npc_wrath_legion_flame")
    struct LegionFire
    {
        enum Step : ubyte { burn }
        Schedule!Step steps;
        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            steps.every(Step.burn, 1.seconds);
        }
        void on(ref CreatureContext me, Step step)
        {
            if (me.askDungeon(trialState) != EncounterState.inProgress)
                me.despawn(1);
            else
                me.castSelf(flameDamage[me.askDungeon(trialMode) & 3], triggered: true);
        }
    }

    @spell("spell_trial_legion_flame")
    @spellIds(legion[0], legion[1], legion[2], legion[3])
    struct LegionFlame
    {
        void on(ref SpellContext s, const ref AuraTicked e)
        {
            if (e.effect == 0 && e.target.isPlayer)
                s.summon(flame, s.location(e.target), 16_000);
        }
    }

    @spell("spell_trial_incinerate_flesh")
    @spellIds(incinerate[0], incinerate[1], incinerate[2], incinerate[3])
    struct IncinerateFlesh
    {
        void on(ref SpellContext s, const ref AuraEnded e)
        {
            if (e.effect == 0 && e.expired && e.caster.entry == jaraxxus)
                s.castSpell(e.caster, inferno, e.caster);
        }
    }
}
