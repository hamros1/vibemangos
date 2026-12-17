/// Sindragosa's ground and air phases, the Ice Tombs, and the two frostwyrms at her lair.
module dmangos.content.icecrownsindragosa;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;
import dmangos.scripting.encounter : between, retry;

static if (isWotlk)
{
    import dmangos.content.icecrownfeats : CitadelFeat;
    import dmangos.content.raidfeats : featMark;
    import dmangos.content.icecrown : raidMode;
    import dmangos.content.icecrowndreamwalker : dreamwalkerState;
    import dmangos.content.icecrownshadowmourne : creditInfusion, frostQuest;
    import dmangos.content.icecrownweeklies : countInfusions, infused, lifeInfusion, preservation;

    package enum Tag sindragosaState = tag!"icecrown.sindragosa", lairEntered = tag!"icecrown.sindragosa_lair";
    package enum Tag iceBlockFormed = tag!"icecrown.ice_block_formed", iceBlockMelted = tag!"icecrown.ice_block_melted";
    private enum Tag encase = tag!"icecrown.sindragosa_encase", trapped = tag!"icecrown.ice_tomb_prisoner";
    package enum uint sindragosaEntry = 36_853, rimefang = 37_533, spinestalker = 37_534;
    package enum uint iceTomb = 36_980;
    private enum uint bombActor = 37_186, berserk = 26_662, cleave = 19_983;
    private enum uint frostAura = 70_084, chill = 70_109, chilled = 70_106, breath = 69_649, tail = 71_077;
    private enum uint grip = 70_117, gripPull = 70_122, cold = 70_123, beacon = 70_126, trappedAura = 69_700;
    private enum uint tombBurst = 70_157, tombReach = 10, tombStun = 71_330, asphyxiation = 71_665;
    private enum uint bombDamage = 69_845, bombVisual = 70_022;
    private enum uint mysticBuffet = 70_128, unchained = 69_762, instability = 69_766, backlash = 69_770;
    private enum uint handler = 37_531, whelp = 37_532, focusFire = 71_350, frostBlast = 71_361;
    private enum uint[4] buffet = [70_127, 72_528, 72_529, 72_530];
    private enum uint[4] bombs = [bombDamage, 71_053, 71_054, 71_055];
    private enum uint[4] frostAuras = [frostAura, 71_050, 71_051, 71_052];
    package immutable Location arena = Location(4419.19f, 2484.57f, 203.3848f, 3.141593f);
    private immutable Location air = Location(4475.99f, 2484.43f, 247.934f, 3.141593f);

    immutable SpellRule[] spellRules = [SpellRule(mysticBuffet, pulsesOnCreature: true),
        SpellRule(chill, pulsesOnCreature: true),
        // Its stun and suffocation are the tomb's own work.
        SpellRule(tombBurst, effectChances: [100, 0, 0])];

    immutable VoiceRule[] voiceRules = [
        VoiceRule(sindragosaEntry, kill: [37_133, 37_134]),
    ];

    @areaTrigger("icecrown_sindragosa_lair")
    struct LairEntrance
    {
        void on(ref AreaTriggerContext at, const ref TriggerEntered e)
        {
            if (at.askDungeon(dreamwalkerState) == EncounterState.done)
                at.signalDungeon(lairEntered);
        }
    }

    @creature("npc_wrath_frostwarden_handler")
    struct Frostwarden
    {
        enum Step : ubyte { focus, blast, shock }
        Schedule!Step steps;

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            if (me.self.entry == handler)
            {
                steps.every(Step.focus, 3.seconds, 12.seconds);
                steps.every(Step.shock, 8.seconds, 14.seconds);
            }
            else
                steps.every(Step.blast, 4.seconds, 8.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            if (step == Step.focus)
            {
                if (auto marked = me.selectTarget(Pick.random, PickFilter.player | PickFilter.notVictim))
                    me.castSpell(focusFire, marked);
            }
            else if (step == Step.shock)
                me.castSelf(71_337); // Concussive Shock
            else
                me.castSpell(frostBlast);
        }

        void on(ref CreatureContext me, const ref Reset e) { steps.clear(); }
    }

    @spell("spell_icecrown_frostwarden_focus_fire")
    @spellIds(focusFire)
    struct FocusFire
    {
        void on(ref SpellContext s, const ref EffectHit e)
        {
            if (e.caster.entry != handler || !e.target.isPlayer)
                return;
            EntityRef[16] pack;
            foreach (who; pack[0 .. s.creaturesNearby(e.caster, whelp, 50, pack[])])
                s.attack(who, e.target);
        }
    }

    @creature("npc_wrath_icecrown_frostwing_rimefang")
    struct Rimefang
    {
        enum Step : ubyte { breath, takeoff, blast, land }
        private enum uint frostBreath = 71_386, frostAura = 71_387, icyBlast = 71_376;
        Schedule!Step steps;
        Location ground;
        ubyte blasts;

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            me.castSelf(frostAura, triggered: true);
            steps.after(Step.breath, 10.seconds);
            steps.after(Step.takeoff, 34.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.breath:
                steps.after(step, me.castSpell(frostBreath) == ActionResult.ok ? 14.seconds : retry);
                break;
            case Step.takeoff:
                ground = me.location;
                Location air = ground;
                air.z += 18;
                me.interrupt();
                me.combatMovement(on: false);
                me.melee(on: false);
                me.flying(on: true);
                me.moveNow(air, 1);
                steps.cancel(Step.breath);
                blasts = 0;
                steps.after(Step.blast, 3.seconds);
                break;
            case Step.blast:
                if (auto target = me.selectTarget(Pick.random, PickFilter.player))
                    me.castSpell(icyBlast, target, triggered: true);
                if (++blasts < 5)
                    steps.after(step, 3.seconds);
                else
                    steps.after(Step.land, 2.seconds);
                break;
            case Step.land:
                me.moveNow(ground, 2);
                break;
            }
        }

        void on(ref CreatureContext me, const ref MovementDone e)
        {
            if (e.point != 2)
                return;
            me.flying(on: false);
            me.melee(on: true);
            me.combatMovement(on: true);
            steps.after(Step.breath, 4.seconds);
            steps.after(Step.takeoff, 45.seconds);
        }

        void on(ref CreatureContext me, const ref Reset e)
        {
            steps.clear();
            me.flying(on: false);
            me.melee(on: true);
            me.combatMovement(on: true);
            me.removeAura(me.self, frostAura);
        }
    }

    @creature("npc_wrath_spinestalker")
    struct Spinestalker
    {
        enum Step : ubyte { roar, cleave, tail }
        private enum uint roar = 36_922, cleave = 40_505, tail = 71_370;
        Schedule!Step steps;

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            steps.after(Step.roar, 12.seconds);
            steps.after(Step.cleave, 5.seconds);
            steps.after(Step.tail, 9.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.roar: steps.after(step, me.castSelf(roar) == ActionResult.ok ? 23.seconds : retry); break;
            case Step.cleave:
                steps.after(step, me.castSpell(cleave) == ActionResult.ok ? between(me, 6000, 9000) : retry);
                break;
            case Step.tail: steps.after(step, me.castSelf(tail) == ActionResult.ok ? 12.seconds : retry); break;
            }
        }

        void on(ref CreatureContext me, const ref Reset e) { steps.clear(); }
    }

    @creature("npc_wrath_sindragosa")
    struct Sindragosa
    {
        enum Step
            : ubyte { cleave, breath, tail, grip, cold, unchained, depart, beacons, bombs, land, resume, tomb, berserk }
        Schedule!Step steps;
        ubyte mode, bombCount;
        bool airborne, finalPhase, fighting;

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            if (me.askDungeon(dreamwalkerState) != EncounterState.done)
            {
                me.evade();
                return;
            }
            mode = cast(ubyte) me.askDungeon(raidMode);
            fighting = true;
            me.sayText(37_511);
            me.signalDungeon(sindragosaState, EncounterState.inProgress);
            me.zoneCombat();
            me.castSelf(frostAura, triggered: true);
            me.castSelf(chill, triggered: true);
            groundTimers(me);
            steps.after(Step.depart, 50.seconds);
            steps.after(Step.berserk, 600.seconds);
        }

        private void groundTimers(ref CreatureContext me)
        {
            steps.after(Step.cleave, 10.seconds);
            steps.after(Step.breath, between(me, 8000, 12_000));
            steps.after(Step.tail, 20.seconds);
            steps.after(Step.unchained, between(me, 9000, 14_000));
            steps.after(Step.grip, 35.seconds);
        }

        void on(ref CreatureContext me, const ref Damaged e)
        {
            if (fighting && !finalPhase && !airborne && e.after <= 35)
                beginFinalPhase(me);
        }

        private void beginFinalPhase(ref CreatureContext me)
        {
            finalPhase = true;
            me.sayText(37_109);
            me.castSelf(mysticBuffet, triggered: true);
            steps.cancel(Step.depart);
            steps.after(Step.tomb, 7.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            if (step <= Step.unchained && (me.casting || airborne))
            {
                steps.after(step, retry);
                return;
            }
            final switch (step)
            {
            case Step.cleave:
                me.castSpell(cleave, me.victim);
                steps.after(step, 10.seconds);
                break;
            case Step.breath:
                me.castSelf(breath);
                steps.after(step, between(me, 20_000, 25_000));
                break;
            case Step.tail:
                me.castSelf(tail);
                steps.after(step, 20.seconds);
                break;
            case Step.grip:
                me.sayText(37_108);
                me.castSelf(grip, triggered: true);
                steps.after(Step.cold, 1000.msecs);
                steps.after(step, 67.seconds);
                break;
            case Step.cold:
                me.sayText(37_137);
                me.castSelf(cold);
                break;
            case Step.unchained:
                me.sayText(37_138);
                me.castSelf(unchained);
                steps.after(step, 30.seconds);
                break;
            case Step.depart:
                airborne = true;
                bombCount = 0;
                me.sayText(37_136);
                me.combatMovement(on: false);
                me.melee(on: false);
                me.flying(on: true);
                me.moveNow(air, 1);
                steps.after(Step.beacons, 5.seconds);
                break;
            case Step.beacons:
                markTargets(me, mode & 1 ? ((mode & 2) ? 6 : 5) : 2);
                steps.after(Step.bombs, 7.seconds);
                break;
            case Step.bombs:
                dropBomb(me);
                if (++bombCount < 4)
                    steps.after(step, 6.seconds);
                else
                    steps.after(Step.land, 6.seconds);
                break;
            case Step.land:
                me.moveNow(arena, 2);
                steps.after(Step.resume, 4.seconds);
                break;
            case Step.resume:
                airborne = false;
                me.flying(on: false);
                me.melee(on: true);
                me.combatMovement(on: true);
                groundTimers(me);
                if (me.healthPercent <= 35)
                    beginFinalPhase(me);
                else
                    steps.after(Step.depart, 60.seconds);
                break;
            case Step.tomb:
                markTargets(me, 1);
                steps.after(step, 15.seconds);
                break;
            case Step.berserk:
                me.sayText(37_140);
                me.sayText(34_057);
                me.castSelf(berserk, triggered: true);
                break;
            }
        }

        private void dropBomb(ref CreatureContext me)
        {
            Location at = arena;
            at.x += cast(int) me.random(55) - 27;
            at.y += cast(int) me.random(57) - 28;
            me.summon(bombActor, at, 10_000);
        }

        private void markTargets(ref CreatureContext me, uint wanted)
        {
            EntityRef[25] nearby, eligible;
            size_t pool;
            foreach (player; nearby[0 .. me.playersNear(150, nearby[])])
                if (player != me.victim && !me.hasAura(player, trappedAura) && !me.hasAura(player, beacon))
                    eligible[pool++] = player;
            while (wanted-- && pool)
            {
                const selected = me.random(cast(uint) pool);
                if (finalPhase) // (in the air it is plain to see whom she marks)
                    me.sayText(38_672, eligible[selected]);
                me.castSpell(beacon, eligible[selected], triggered: true);
                eligible[selected] = eligible[--pool];
            }
        }

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (!fighting)
                return;
            if (e.id == infused)
                countInfusions(me, e.value);
            if (e.id != encase)
                return;
            const marked = EntityRef(cast(uint) e.value);
            Location center;
            if (!me.locationOf(marked, center) || !me.healthOf(marked))
                return;
            // The ice takes everyone within ten yards of the beacon.
            EntityRef[25] nearby, caught;
            size_t count;
            foreach (player; nearby[0 .. me.playersNear(150, nearby[])])
            {
                Location at;
                if (!me.hasAura(player, trappedAura) && me.locationOf(player, at)
                    && (player == marked || at.distanceSq(center) <= tombReach ^^ 2))
                    caught[count++] = player;
            }
            me.castSpell(tombBurst, marked, triggered: true);
            foreach (player; caught[0 .. count])
                entomb(me, player);
        }

        private void entomb(ref CreatureContext me, EntityRef player)
        {
            Location at;
            if (!me.healthOf(player) || !me.locationOf(player, at))
                return;
            if (auto tomb = me.summon(iceTomb, at))
            {
                me.signal(tomb, trapped, cast(int) player.guid);
                me.castAs(player, trappedAura, player, triggered: true);
            }
        }

        private void cleanUp(ref CreatureContext me)
        {
            fighting = airborne = finalPhase = false;
            steps.clear();
            EntityRef[25] nearby;
            foreach (player; nearby[0 .. me.playersNear(155, nearby[])])
                foreach (debuff; [frostAuras[mode], chilled, unchained, instability, buffet[mode], beacon,
                    trappedAura, tombStun, 71_331u, asphyxiation])
                    me.removeAura(player, debuff);
            foreach (entry; [iceTomb, bombActor])
                foreach (object; nearby[0 .. me.creaturesNearby(entry, 155, nearby[])])
                    me.despawn(object);
            me.flying(on: false);
            me.melee(on: true);
            me.combatMovement(on: true);
            me.removeAura(me.self, mysticBuffet);
            me.removeAura(me.self, chill);
            me.removeAura(me.self, berserk);
            me.removeAura(me.self, lifeInfusion);
            me.removeAura(me.self, preservation);
        }

        void on(ref CreatureContext me, const ref Reset e)
        {
            cleanUp(me);
            me.signalDungeon(sindragosaState, EncounterState.failed);
        }

        void on(ref CreatureContext me, const ref Died e)
        {
            cleanUp(me);
            creditInfusion(me, frostQuest);
            me.sayText(37_139);
            me.signalDungeon(sindragosaState, EncounterState.done);
        }
    }

    @spell("spell_icecrown_frost_beacon")
    @spellIds(beacon)
    struct FrostBeacon
    {
        void on(ref SpellContext s, const ref AuraEnded e)
        {
            if (e.expired && e.effect == 0 && e.target.isPlayer)
                s.signal(e.caster, encase, cast(int) e.target.guid);
        }
    }

    @creature("npc_wrath_ice_tomb")
    struct IceTomb
    {
        enum Step : ubyte { suffocate }
        Schedule!Step steps;
        EntityRef prisoner;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.melee(on: false);
            me.rooted(on: true);
        }

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id == trapped)
            {
                prisoner = EntityRef(cast(uint) e.value);
                me.castSpell(tombStun, prisoner, triggered: true);
                me.signalDungeon(iceBlockFormed);
                steps.after(Step.suffocate, 20.seconds);
            }
        }

        void on(ref CreatureContext me, Step e)
        {
            me.castAs(prisoner, asphyxiation, prisoner, triggered: true);
        }

        void on(ref CreatureContext me, const ref Died e) { freePlayer(me); }
        void on(ref CreatureContext me, const ref Unsummoned e) { freePlayer(me); }

        private void freePlayer(ref CreatureContext me)
        {
            me.removeAura(prisoner, trappedAura);
            me.removeAura(prisoner, tombStun);
            me.removeAura(prisoner, 71_331);
            me.removeAura(prisoner, asphyxiation);
            me.signalDungeon(iceBlockMelted);
        }
    }

    @creature("npc_wrath_sindragosa_frost_bomb")
    struct FrostBomb
    {
        enum Step : ubyte { explode }
        Schedule!Step steps;
        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.castSelf(bombVisual, triggered: true);
            steps.after(Step.explode, 5500.msecs);
        }
        void on(ref CreatureContext me, Step e)
        {
            me.castSelf(bombDamage, triggered: true);
            me.despawn(1000);
        }
    }

    @spell("spell_icecrown_icy_grip")
    @spellIds(grip)
    struct IcyGrip
    {
        void on(ref SpellContext s, const ref EffectHit e)
        {
            if (e.target.isPlayer && !s.hasAura(e.target, trappedAura))
                s.castSpell(e.target, gripPull, e.caster);
        }
    }

    @spell("spell_icecrown_unchained_magic")
    @spellIds(unchained)
    struct UnchainedMagic
    {
        void on(ref SpellContext s, const ref TargetChecked e)
        {
            if (!e.target.isPlayer || e.target == s.victimOf(e.caster) || !s.maxPower(e.target, Power.mana))
                s.exclude();
            else
                s.keepAtMost(s.hasAura(e.target, frostAuras[1]) || s.hasAura(e.target, frostAuras[3]) ? 6 : 2);
        }
    }

    @spell("spell_icecrown_instability")
    @spellIds(instability)
    struct Instability
    {
        void on(ref SpellContext s, const ref AuraApplied e) { s.setAuraValue(e.target, instability, 1); }
        void on(ref SpellContext s, const ref AuraStacked e)
        {
            s.setAuraValue(e.target, instability, cast(int)e.stacks);
        }
        void on(ref SpellContext s, const ref AuraEnded e)
        {
            if (e.expired && e.value > 0)
                s.castCustom(e.target, backlash, e.target, [2000 * e.value, 0, 0]);
        }
    }

    @spell("spell_icecrown_sindragosa_cover")
    @spellIds(bombs[0], bombs[1], bombs[2], bombs[3], buffet[0], buffet[1], buffet[2], buffet[3])
    struct IceTombCover
    {
        /// "Without any member of your raid receiving more than 5 stacks of Mystic Buffet".
        void on(ref SpellContext s, const ref AuraStacked e)
        {
            import std.algorithm.searching : canFind;

            if (e.stacks > 5 && e.target.isPlayer && buffet[].canFind(s.spellId))
                s.signalDungeon(e.target, featMark, CitadelFeat.buffeted);
        }

        void on(ref SpellContext s, const ref TargetChecked e)
        {
            if (!e.target.isPlayer)
                return;
            const origin = s.location(e.caster), far = s.location(e.target);
            const dx = far.x - origin.x, dy = far.y - origin.y, length = dx * dx + dy * dy;
            if (!length)
                return;
            EntityRef[15] cover;
            foreach (tomb; cover[0 .. s.creaturesNearby(e.target, iceTomb, 90, cover[])])
            {
                const block = s.location(tomb);
                const part = ((block.x - origin.x) * dx + (block.y - origin.y) * dy) / length;
                if (part > 0 && part < 1
                    && Location(origin.x + part * dx, origin.y + part * dy, block.z).distanceSq2d(block) <= 6.25f)
                {
                    s.exclude();
                    return;
                }
            }
        }
    }
}
