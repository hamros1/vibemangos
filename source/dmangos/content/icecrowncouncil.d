/// The Blood Prince Council, its rotating Invocation, and the Crimson Hall hazards.
module dmangos.content.icecrowncouncil;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;
import dmangos.scripting.encounter : between, retry;

static if (isWotlk)
{
    import dmangos.content.icecrown : raidMode, saurfangState;

    package enum Tag councilState = tag!"icecrown.council", councilIntro = tag!"icecrown.council_intro";
    package enum Tag orbWhispererFailed = tag!"icecrown.council.orb_whisperer_failed";
    private enum Tag awaken = tag!"icecrown.council_awaken", engage = tag!"icecrown.council_engage",
        reset = tag!"icecrown.council_reset",
        invoke = tag!"icecrown.council_invoke", dismiss = tag!"icecrown.council_dismiss",
        flamesTarget = tag!"icecrown.council_flames_target";
    package enum uint orb = 38_008, visitor = 38_004;
    package enum uint[3] princes = [37_970, 37_972, 37_973];
    private enum uint bomb = 38_454, vortex = 38_422, nucleus = 38_369, flame = 38_332, inferno = 38_451;
    private enum uint[3] invocation = [70_952, 70_981, 70_982], transfer = [71_070, 71_080, 71_081];
    private enum uint[3] invokeLine = [38_001, 38_006, 38_010], invokeEmote = [38_589, 38_588, 38_590];
    private enum uint hidden = UnitFlag.immuneToPlayer | UnitFlag.notAttackable;
    private enum uint berserk = 26_662, shadowPrison = 72_998, prisonDamage = 72_999;
    private enum uint kineticVisual = 72_054, kineticExplosion = 72_052, ordinaryVortex = 71_945;
    private enum uint empoweredVortex = 72_039, resonance = 71_943, resonanceResist = 71_822;
    private enum uint nucleusDecay = 72_980, invocationVisual = 72_100;
    private enum uint shadowLance = 71_405, empoweredLance = 71_815;
    private enum uint sparks = 71_806, sparksEffect = 71_807, conjure = 71_718, empoweredConjure = 72_040;
    private enum uint flamesVisual = 71_706, flames = 71_393;
    private enum uint flameSpawn = 55_891, flameDeath = 55_947, infernoPulse = 71_709, flameContact = 71_708;
    private enum uint[4] flamePower = [71_756, 72_782, 72_783, 72_784];
    private enum uint[4] flameStacks = [20, 25, 20, 25];

    immutable SpellRule[] spellRules = [SpellRule(ordinaryVortex, pulsesOnCreature: true),
        SpellRule(infernoPulse, pulsesOnCreature: true)];

    @areaTrigger("icecrown_council_entrance")
    struct CouncilEntrance
    {
        void on(ref AreaTriggerContext at, const ref TriggerEntered e)
        {
            if (at.askDungeon(saurfangState) == EncounterState.done)
                at.signalDungeon(councilIntro);
        }
    }

    @creature("boss_wrath_blood_orb_controller")
    struct CouncilOrb
    {
        enum Step : ubyte { rise, rotate, prison, enrage }
        Schedule!Step steps;
        EntityRef[3] council;
        ubyte[3] order;
        @transient Location[ulong] prisonPositions;
        ubyte active;
        bool introduction, fighting;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.melee(on: false);
            me.unitFlags(hidden | UnitFlag.uninteractible);
        }

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id == councilIntro && !introduction && me.askDungeon(councilState) != EncounterState.done)
            {
                foreach (i, prince; princes)
                {
                    council[i] = me.creatureNearby(prince, 55);
                    if (!council[i])
                        return;
                }
                introduction = true;
                if (auto queen = me.creatureNearby(visitor, 55))
                    me.sayAs(queen, 37_997);
                steps.after(Step.rise, 7.seconds);
            }
            else if (e.id == engage && introduction && !fighting)
                start(me, EntityRef(cast(uint) e.value));
            else if (e.id == reset && fighting)
                wipe(me);
        }

        private void start(ref CreatureContext me, EntityRef player)
        {
            if (me.askDungeon(saurfangState) != EncounterState.done || !player)
                return;
            fighting = true;
            active = 0;
            order = me.random(2) ? [0, 1, 2] : [0, 2, 1];
            me.signalDungeon(councilState, EncounterState.inProgress);
            foreach (prince; council)
                me.signal(prince, engage, cast(int) player.guid);
            me.castSpell(invocation[0], council[0], triggered: true);
            me.signal(council[0], invoke);
            steps.every(Step.rotate, 46_500.msecs);
            steps.after(Step.enrage, 600.seconds);
            if (me.askDungeon(raidMode) & 2)
            {
                checkPrison(me);
                steps.every(Step.prison, 1.seconds);
            }
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.rise:
                if (auto queen = me.creatureNearby(visitor, 55))
                {
                    me.sayAs(queen, 38_079);
                    me.despawn(queen, 3000);
                }
                foreach (prince; council)
                    me.signal(prince, awaken);
                break;
            case Step.rotate:
                const prior = order[active];
                const turn = cast(ubyte) ((active + 1) % order.length);
                const next = order[turn];
                if (me.castAs(council[prior], transfer[next], council[next], triggered: true) == ActionResult.ok)
                {
                    active = turn;
                    me.signal(council[prior], dismiss);
                    me.castSpell(invocation[next], council[next], triggered: true);
                    me.signal(council[next], invoke);
                }
                break;
            case Step.prison:
                checkPrison(me);
                break;
            case Step.enrage:
                static immutable uint[3] madness = [38_000, 13_022, 37_127];
                foreach (i, prince; council)
                {
                    me.sayAs(prince, madness[i]);
                    me.castAs(prince, berserk, prince, triggered: true);
                }
                break;
            }
        }

        private void wipe(ref CreatureContext me)
        {
            fighting = false;
            steps.clear();
            me.setHealthPercent(100);
            foreach (prince; council)
                me.signal(prince, reset);
            cleanRoom(me);
            me.signalDungeon(councilState, EncounterState.failed);
        }

        void on(ref CreatureContext me, const ref Died e)
        {
            fighting = false;
            steps.clear();
            cleanRoom(me);
        }

        private void checkPrison(ref CreatureContext me)
        {
            EntityRef[25] nearby;
            Location[ulong] current;
            foreach (player; nearby[0 .. me.playersNear(125, nearby[])])
            {
                Location where;
                if (!me.healthOf(player) || !me.locationOf(player, where))
                    continue;
                if (!me.hasAura(player, shadowPrison))
                    me.castAs(player, shadowPrison, player, triggered: true);
                else if (const last = player.guid in prisonPositions)
                    if (where.distanceSq(*last) > 0.16f)
                        me.castAs(player, prisonDamage, player, triggered: true);
                current[player.guid] = where;
            }
            prisonPositions = current;
        }

        private void cleanRoom(ref CreatureContext me)
        {
            prisonPositions = null;
            EntityRef[25] nearby;
            foreach (player; nearby[0 .. me.playersNear(125, nearby[])])
            {
                me.removeAura(player, shadowPrison);
                me.removeAura(player, prisonDamage);
            }
            foreach (entry; [bomb, vortex, nucleus, flame, inferno])
                foreach (add; nearby[0 .. me.creaturesNearby(entry, 125, nearby[])])
                {
                    if (entry == nucleus)
                        me.signal(add, reset);
                    me.despawn(add);
                }
        }
    }

    immutable VoiceRule[] voiceRules = [
        VoiceRule(37_970, kill: [37_998, 37_999], death: [-3_900_008]),
        VoiceRule(37_972, kill: [38_003, 38_004], death: [38_005]),
        VoiceRule(37_973, kill: [38_008, 38_009], death: [-3_900_009]),
    ];

    private void checkOrbWhisperer(ref CreatureContext me, const ref DirectSpellDamage e)
    {
        const limit = (me.askDungeon(raidMode) & 1) ? 25_000 : 23_000;
        if (e.target.isPlayer && e.amount > limit && me.askDungeon(councilState) == EncounterState.inProgress)
            me.signalDungeon(orbWhispererFailed, 1);
    }

    private mixin template PrinceFight(size_t position)
    {
        enum Step : ubyte { main, extra }
        Schedule!Step steps;
        EntityRef controller;
        bool empowered, ready, fighting;

        void on(ref CreatureContext me, const ref DirectSpellDamage e)
        {
            checkOrbWhisperer(me, e);
        }

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.standState(StandState.dead);
            me.unitFlags(hidden);
        }

        void on(ref CreatureContext me, const ref Signal e)
        {
            switch (e.id)
            {
            case awaken:
                controller = e.from;
                ready = true;
                me.standState(StandState.stand);
                me.unitFlags(hidden, set: false);
                me.reactState(Reaction.defensive);
                break;
            case engage:
                if (fighting)
                    break;
                fighting = true;
                me.attack(EntityRef(cast(uint) e.value));
                me.zoneCombat();
                steps.after(Step.main, position == 1 ? 2.seconds : 12.seconds);
                steps.after(Step.extra, position == 0 ? 18.seconds : 10.seconds);
                setInactive(me);
                break;
            case invoke:
                empowered = true;
                me.castSelf(invocationVisual, triggered: true);
                me.sayText(invokeLine[position]);
                me.sayText(invokeEmote[position]);
                break;
            case dismiss:
                setInactive(me);
                break;
            case reset:
                me.evade();
                break;
            default: break;
            }
        }

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            if (!ready)
                me.evade();
            else if (!fighting)
                me.signal(controller, engage, cast(int) e.enemy.guid);
        }

        private void setInactive(ref CreatureContext me)
        {
            if ((fighting && position != 0) || empowered)
                me.setHealthPercent(0); // The creature host keeps a living prince at one health.
            empowered = false;
            me.deathPrevention(on: true);
            me.removeAura(me.self, invocation[position]);
            me.removeAura(me.self, invocationVisual);
        }

        void on(ref CreatureContext me, Step step)
        {
            if (me.casting || !me.victim)
            {
                steps.after(step, retry);
                return;
            }
            static if (position == 0)
                valanar(me, step);
            else static if (position == 1)
                keleseth(me, step);
            else
                taldaram(me, step);
        }

        private void valanar(ref CreatureContext me, Step step)
        {
            auto target = me.selectTarget(Pick.random, PickFilter.player | PickFilter.notVictim);
            if (!target)
                target = me.victim;
            Location at;
            if (step == Step.main && me.locationOf(target, at))
            {
                at.z += 18;
                me.sayText(38_002);
                me.summon(bomb, at, 45_000);
                steps.after(step, between(me, 18_000, 22_000));
            }
            else if (step == Step.extra)
            {
                if (empowered)
                {
                    me.sayText(38_972);
                    me.castSelf(empoweredVortex);
                }
                else if (me.locationOf(target, at))
                    me.summon(vortex, at, 30_000);
                steps.after(step, between(me, 14_000, 18_000));
            }
        }

        private void keleseth(ref CreatureContext me, Step step)
        {
            if (step == Step.main)
            {
                me.castSpell(empowered ? empoweredLance : shadowLance, me.victim);
                steps.after(step, 2.seconds);
            }
            else
            {
                me.sayText(38_007);
                me.castSelf(resonance, triggered: true);
                steps.after(step, between(me, 10_000, 15_000));
            }
        }

        private void taldaram(ref CreatureContext me, Step step)
        {
            if (step == Step.main)
            {
                me.castSpell(sparks, me.victim);
                steps.after(step, between(me, 15_000, 20_000));
                return;
            }
            auto target = me.selectTarget(Pick.random,
                PickFilter.player | PickFilter.notVictim | PickFilter.notInMelee);
            if (!target)
                target = me.victim;
            me.sayText(38_011);
            if (empowered)
                me.sayText(38_624, target);
            me.castSelf(empowered ? empoweredConjure : conjure, triggered: true);
            if (auto ball = me.summon(empowered ? inferno : flame, me.location, 25_000))
                me.signal(ball, flamesTarget, cast(int) target.guid);
            steps.after(step, between(me, 20_000, 24_000));
        }

        void on(ref CreatureContext me, const ref Reset e)
        {
            if (!fighting)
                return;
            fighting = false;
            empowered = false;
            steps.clear();
            me.removeAura(me.self, invocation[position]);
            me.removeAura(me.self, invocationVisual);
            me.removeAura(me.self, berserk);
            me.signal(controller, reset);
        }

        void on(ref CreatureContext me, const ref Died e)
        {
            steps.clear();
        }
    }

    @creature("boss_wrath_prince_valanar")
    struct Valanar { mixin PrinceFight!0; }
    @creature("boss_wrath_prince_keleseth")
    struct Keleseth { mixin PrinceFight!1; }
    @creature("boss_wrath_prince_taldaram")
    struct Taldaram { mixin PrinceFight!2; }

    @spell("spell_icecrown_invocation_health")
    @spellIds(invocation[0], invocation[1], invocation[2])
    struct InvocationHealth
    {
        void on(ref SpellContext s, const ref AuraApplied e)
        {
            if (e.effect == 0 && e.caster.entry == orb)
                s.setHealth(e.target, s.health(e.caster));
        }
    }

    @spell("spell_icecrown_invocation_transfer")
    @spellIds(transfer[0], transfer[1], transfer[2])
    struct TransferInvocation
    {
        void on(ref SpellContext s, const ref EffectHit e)
        {
            if (e.target.isCreature && e.target != e.caster)
                s.setHealth(e.target, s.health(e.caster));
        }
    }

    @creature("npc_wrath_kinetic_bomb")
    struct KineticBomb
    {
        enum Step : ubyte { fall }
        Schedule!Step steps;
        Location at;
        float ground, height;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            at = me.location;
            ground = at.z - 18;
            height = 18;
            me.deathPrevention(on: true);
            me.reactState(Reaction.passive);
            me.melee(on: false);
            me.flying(on: true);
            me.castSelf(kineticVisual, triggered: true);
            steps.every(Step.fall, 1.seconds);
        }

        void on(ref CreatureContext me, const ref Damaged e)
        {
            import std.algorithm.comparison : min;

            if (e.amount && e.attacker.isPlayer)
                height = min(24.0f, height + 4);
        }

        void on(ref CreatureContext me, Step step)
        {
            if (me.askDungeon(councilState) != EncounterState.inProgress)
            {
                me.despawn();
                return;
            }
            height -= me.askDungeon(raidMode) & 2 ? 2.4f : 1.4f;
            if (height <= 0)
            {
                me.castSelf(kineticExplosion, triggered: true);
                me.despawn(500);
                steps.clear();
                return;
            }
            at.z = ground + height;
            me.moveNow(at, 1);
        }
    }

    @creature("npc_wrath_council_shock_vortex")
    struct ShockVortex
    {
        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.castSelf(ordinaryVortex, triggered: true);
        }
    }

    @creature("npc_wrath_dark_nucleus")
    struct DarkNucleus
    {
        enum Step : ubyte { resonate }
        Schedule!Step steps;
        EntityRef anchor, resonating;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.melee(on: false);
            me.castSelf(nucleusDecay, triggered: true);
            steps.every(Step.resonate, 1.seconds);
        }

        void on(ref CreatureContext me, const ref Damaged e)
        {
            if (!e.attacker.isPlayer || !e.amount || e.attacker == anchor)
                return;
            anchor = e.attacker;
            me.follow(anchor, 2, 0);
        }

        void on(ref CreatureContext me, Step step)
        {
            Location at;
            if (me.askDungeon(councilState) != EncounterState.inProgress)
            {
                clearResonance(me);
                me.despawn();
                return;
            }
            const inRange = me.healthOf(anchor) && me.locationOf(anchor, at) && me.location.distanceSq(at) <= 144;
            if (resonating && (resonating != anchor || !inRange))
                clearResonance(me);
            if (!resonating && inRange && me.castSpell(resonanceResist, anchor, triggered: true) == ActionResult.ok)
                resonating = anchor;
        }

        private void clearResonance(ref CreatureContext me)
        {
            if (resonating)
                me.removeOwnAura(resonating, resonanceResist);
            resonating = EntityRef.init;
        }

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id == reset)
                clearResonance(me);
        }

        void on(ref CreatureContext me, const ref Died e) { clearResonance(me); }
    }

    @creature("npc_wrath_ball_of_flame")
    struct BallOfFlame
    {
        enum Step : ubyte { ignite, pursue, extinguish }
        Schedule!Step steps;
        EntityRef target;

        void on(ref CreatureContext me, const ref DirectSpellDamage e)
        {
            checkOrbWhisperer(me, e);
        }

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.castSelf(flamesVisual, triggered: true);
            me.castSelf(flameSpawn, triggered: true);
        }

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id == flamesTarget)
            {
                target = EntityRef(cast(uint) e.value);
                steps.after(Step.ignite, 1.seconds);
            }
        }

        void on(ref CreatureContext me, Step step)
        {
            if (!me.healthOf(target) || me.askDungeon(councilState) != EncounterState.inProgress)
            {
                me.despawn();
                return;
            }
            final switch (step)
            {
            case Step.ignite:
                if (me.self.entry == inferno)
                {
                    me.castSelf(flamePower[0], triggered: true);
                    me.castSelf(infernoPulse, triggered: true);
                }
                me.follow(target, 0.8f, 0);
                steps.every(Step.pursue, 250.msecs);
                break;
            case Step.pursue:
                if (me.inMeleeReach(target))
                {
                    me.follow(EntityRef.init);
                    me.removeAura(me.self, infernoPulse);
                    me.castSelf(flames, triggered: true);
                    steps.cancel(step);
                    steps.after(Step.extinguish, 2.seconds);
                }
                break;
            case Step.extinguish:
                me.castSelf(flameDeath, triggered: true);
                me.despawn(1000);
                break;
            }
        }
    }

    @spell("spell_icecrown_inferno_flame_power")
    @spellIds(flamePower[0], flamePower[1], flamePower[2], flamePower[3])
    struct InfernoPower
    {
        void on(ref SpellContext s, const ref AuraApplied e)
        {
            if (e.effect == 0)
                foreach (i, spell; flamePower)
                    if (s.spellId == spell)
                        s.setAuraStacks(e.target, spell, flameStacks[i]);
        }
    }

    @spell("spell_icecrown_inferno_flame_contact")
    @spellIds(flameContact)
    struct InfernoContact
    {
        void on(ref SpellContext s, const ref EffectHit e)
        {
            if (!e.target.isPlayer)
                return;
            foreach (spell; flamePower)
                if (uint stacks = s.auraStacks(e.caster, spell))
                {
                    if (stacks == 1)
                        s.removeAura(e.caster, spell);
                    else
                        s.setAuraStacks(e.caster, spell, stacks - 1);
                    return;
                }
        }
    }

    @spell("spell_icecrown_shadow_prison_damage")
    @spellIds(prisonDamage)
    struct ShadowPrisonDamage
    {
        void on(ref SpellContext s, const ref EffectDamage e)
        {
            if (e.effect == 0)
                s.setAmount(e.value + s.effectValue(1) * cast(int) s.auraStacks(e.target, prisonDamage));
        }
    }

    @spell("spell_icecrown_glittering_sparks")
    @spellIds(sparks)
    struct GlitteringSparks
    {
        void on(ref SpellContext s, const ref EffectHit e)
        {
            if (e.target.isPlayer)
                s.castSpell(e.caster, sparksEffect, e.target);
        }
    }
}
