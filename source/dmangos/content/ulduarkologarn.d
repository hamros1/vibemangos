/// Kologarn and his independent arms across the Shattered Walkway.
module dmangos.content.ulduarkologarn;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    import dmangos.content.ulduar : raidMode;
    import dmangos.content.ulduardeconstructor : xtState;

    package enum uint kologarnEntry = 32_930;
    package enum Tag kologarnState = tag!"ulduar.kologarn";
    private enum Tag gripRaid = tag!"ulduar.stone_grip", chase = tag!"ulduar.focused_eyebeam";
    private enum uint leftArm = 32_933, rightArm = 32_934, rubble = 33_768;
    private enum uint leftEye = 33_632, rightEye = 33_802, mountGrip = 46_598;
    private enum uint[2] smash = [63_356, 64_003], singleSmash = [63_573, 64_006];
    private enum uint[2] breath = [62_030, 63_980], shout = [63_716, 64_005];
    private enum uint[2] sweep = [63_783, 63_982], gripDamage = [64_290, 64_292], gripAbsorb = [64_224, 64_225];
    private enum uint[2] beams = [63_347, 63_977];
    private enum uint[2] beamVisual = [63_352, 63_702];

    immutable VoiceRule[] voiceRules = [
        VoiceRule(kologarnEntry, aggro: [34_133], kill: [34_135, 34_137], death: [34_141]),
    ];

    immutable SpellRule[] spellRules = [
        SpellRule(beams[0], pulsesOnCreature: true), SpellRule(beams[1], pulsesOnCreature: true),
        SpellRule(shout[0], explicitTargetEffects: 1, pulsesOnCreature: true),
        SpellRule(shout[1], explicitTargetEffects: 1, pulsesOnCreature: true),
        SpellRule(gripAbsorb[0], explicitTargetEffects: 1), SpellRule(gripAbsorb[1], explicitTargetEffects: 1),
    ];

    @creature("boss_wrath_kologarn")
    struct Kologarn
    {
        enum Step : ubyte { smash, sweep, grasp, eyes, leftReturn, rightReturn, berserk }
        Schedule!Step steps;
        EntityRef[] summoned;
        bool largeRaid;

        void on(ref CreatureContext me, const ref Spawned e) { me.combatMovement(on: false); }

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            me.rooted(on: true); // (till the fight ends)
            if (me.askDungeon(xtState) != EncounterState.done)
            {
                me.evade();
                return;
            }
            largeRaid = me.askDungeon(raidMode) != 0;
            me.signalDungeon(kologarnState, EncounterState.inProgress);
            me.zoneCombat();
            steps.every(Step.smash, 5.seconds, 12.seconds);
            steps.every(Step.sweep, 14.seconds, 22.seconds);
            steps.every(Step.grasp, 21.seconds, 25.seconds);
            steps.every(Step.eyes, 11.seconds, 27.seconds);
            steps.after(Step.berserk, 600.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.smash: strike(me); break;
            case Step.sweep:
                if (const arm = me.passengerIn(me.self, 0))
                {
                    me.sayText(34_140); // "OBLIVION!"
                    me.castAs(arm, sweep[largeRaid], arm, triggered: true);
                }
                break;
            case Step.grasp:
                if (const arm = me.passengerIn(me.self, 1))
                    if (me.alive(arm))
                    {
                        me.sayText(34_138); // "I will squeeze the life from you!"
                        me.sayText(33_864); // "Kologarn casts Stone Grip!"
                        me.signal(arm, gripRaid, cast(int) me.victim.guid);
                    }
                break;
            case Step.eyes: aimEyes(me); break;
            case Step.leftReturn:
            case Step.rightReturn:
                me.refillVehicleAccessories(me.self);
                me.removeAura(me.self, shout[largeRaid]);
                break;
            case Step.berserk:
                me.sayText(34_142); // "I am invincible!"
                me.castSelf(26_662, triggered: true);
                break;
            }
        }

        private void strike(ref CreatureContext me)
        {
            const victim = me.victim;
            const left = me.alive(me.passengerIn(me.self, 0)), right = me.alive(me.passengerIn(me.self, 1));
            if (!left && !right)
                me.castSpell(shout[largeRaid], victim);
            else if (!me.inMeleeReach(victim))
                me.castSpell(breath[largeRaid], victim);
            else
                me.castSpell(left && right ? smash[largeRaid] : singleSmash[largeRaid], victim, triggered: true);
        }

        private void aimEyes(ref CreatureContext me)
        {
            const target = me.selectTarget(Pick.random, PickFilter.player | PickFilter.notVictim);
            Location at;
            if (!target || !me.locationOf(target, at))
                return;
            at.y += 6;
            foreach (i, entry; [leftEye, rightEye])
            {
                if (const beam = me.summon(entry, at, 12_000))
                {
                    me.castSpell(beamVisual[i], beam, triggered: true);
                    me.signal(beam, chase, cast(int) target.guid);
                    summoned ~= beam;
                }
                at.y -= 12;
            }
        }

        void on(ref CreatureContext me, const ref SummonedDied e)
        {
            const entry = e.summoned.entry;
            if (!e.gone && me.inCombat && (entry == leftArm || entry == rightArm))
            {
                const remaining = me.healthOf(me.self);
                const loss = cast(uint)(ulong(me.maxHealth()) * 15 / 100);
                if (remaining <= loss)
                {
                    me.die();
                    return;
                }
                me.setOwnHealth(remaining - loss);
                me.sayText(entry == leftArm ? 34_143 : 34_144); // "Just a scratch!" or "Only a flesh wound!"
                Location at;
                if (me.locationOf(e.summoned, at))
                    foreach (i; 0 .. 5)
                    {
                        at.y += 2;
                        if (const stone = me.summon(rubble, at, 35_000, me.victim))
                            summoned ~= stone;
                    }
                steps.after(entry == leftArm ? Step.leftReturn : Step.rightReturn, 47.seconds);
            }
        }

        void on(ref CreatureContext me, const ref Reset e)
        {
            clearBattle(me);
            me.refillVehicleAccessories(me.self);
            me.signalDungeon(kologarnState, EncounterState.notStarted);
        }

        void on(ref CreatureContext me, const ref Died e)
        {
            foreach (ubyte slot; 0 .. 2)
                if (const arm = me.passengerIn(me.self, slot))
                    me.despawn(arm);
            clearBattle(me);
            me.signalDungeon(kologarnState, EncounterState.done);
        }

        private void clearBattle(ref CreatureContext me)
        {
            steps.clear();
            foreach (actor; summoned)
                me.despawn(actor);
            summoned = null;
            me.removeAura(me.self, shout[largeRaid]);
        }
    }

    @creature("npc_wrath_kologarn_left_arm")
    struct LeftArm
    {
        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.melee(on: false);
        }
    }

    @creature("npc_wrath_kologarn_right_arm")
    struct RightArm
    {
        EntityRef[3] seized;
        bool largeRaid;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.melee(on: false);
        }

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id != gripRaid || e.from != me.vehicleOf(me.self) || seized[0])
                return;
            largeRaid = me.askDungeon(raidMode) != 0;
            const tank = EntityRef(cast(uint) e.value);
            EntityRef[25] nearby, eligible;
            size_t count;
            foreach (player; nearby[0 .. me.playersNear(95, nearby[])])
                if (player != tank && !me.vehicleOf(player))
                    eligible[count++] = player;
            foreach (i; 0 .. (largeRaid ? seized.length : 1))
            {
                if (!count)
                    break;
                const pick = me.random(cast(uint) count);
                const player = eligible[pick];
                eligible[pick] = eligible[--count];
                if (me.castCustom(player, mountGrip, me.self, [0, 0, 0]) == ActionResult.ok)
                {
                    seized[i] = player;
                    me.castAs(player, gripDamage[largeRaid], player, triggered: true);
                }
            }
            if (seized[0])
                me.castSelf(gripAbsorb[largeRaid], triggered: true);
        }

        void on(ref CreatureContext me, const ref AuraRemoved e)
        {
            if (e.spell == gripAbsorb[largeRaid])
                release(me);
        }

        void on(ref CreatureContext me, const ref Died e) { release(me); }
        void on(ref CreatureContext me, const ref Unsummoned e) { release(me); }
        void on(ref CreatureContext me, const ref Reset e) { release(me); }

        private void release(ref CreatureContext me)
        {
            foreach (ref player; seized)
                if (player)
                {
                    me.removeAura(player, gripDamage[largeRaid]);
                    me.removeAura(me.self, mountGrip);
                    player = EntityRef.init;
                }
        }
    }

    @creature("npc_wrath_kologarn_focused_eyebeam")
    struct FocusedEyebeam
    {
        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.unitFlags(UnitFlag.notAttackable | UnitFlag.uninteractible);
            me.castSelf(beams[me.askDungeon(raidMode) != 0], triggered: true);
        }

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id == chase && e.from.entry == kologarnEntry)
                me.follow(EntityRef(cast(uint) e.value), 0.3f, 0);
        }
    }
}
