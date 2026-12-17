/// Blood-Queen Lana'thel, the spreading bite, Pact, shadows, and the air phase.
module dmangos.content.icecrownbloodqueen;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;
import dmangos.scripting.encounter : between, retry;

static if (isWotlk)
{
    import dmangos.content.icecrownfeats : vampireMade;
    import dmangos.content.icecrown : raidMode;
    import dmangos.content.icecrowncouncil : councilState;
    import dmangos.content.icecrownshadowmourne : bloodQuest, creditInfusion, fedBlade, mirrorFell;

    package enum Tag bloodQueenState = tag!"icecrown.blood_queen";
    private enum Tag addVampire = tag!"icecrown.blood_queen_add_vampire", spreadBite = tag!"icecrown.spread_bite";
    package enum uint queenEntry = 37_955;
    private enum uint shroud = 70_986, queenBite = 71_726, bite = 70_946, biteAgain = 70_879;
    private enum uint mirrorDamage = 70_821, mirrorVisual = 71_510, mirrorDummy = 70_838;
    private enum uint slash = 71_623, pact = 71_340, pactPulse = 71_341, shadows = 71_264;
    private enum uint shadowTrail = 71_265, shadowSummon = 71_266, shadowPulse = 71_267, shadowEntry = 38_163;
    private enum uint bloodbolt = 71_446, whirl = 71_772, terror = 73_070, frenzy = 70_923, berserk = 26_662;
    private enum uint darkfallen = 70_995;
    private enum uint[4] boltSplash = [71_447, 71_481, 71_482, 71_483]; // what each bloodbolt does about whom it hits
    private enum uint vampireGift = 70_871, vampireHeal = 70_872;
    private enum uint[4] queenEssence = [70_867, 71_473, 71_532, 71_533];
    private enum uint[4] playerEssence = [biteAgain, 71_525, 71_530, 71_531];
    private enum uint[4] bloodthirst = [70_877, 71_474, 70_877, 71_474];
    private enum uint[4] queenBites = [queenBite, 71_727, 71_728, 71_729];
    private enum uint[4] bites = [bite, 71_475, 71_476, 71_477];
    private enum uint[4] shrouds = [shroud, 72_981, 72_982, 72_983];
    private enum uint[4] slashes = [slash, 71_624, 71_625, 71_626];
    private enum uint[4] airBolt = [71_818, 71_819, 71_820, 71_821];
    private immutable Location center = Location(4595.71f, 2769.42f, 400.637f);
    private immutable Location overhead = Location(4595.71f, 2769.42f, 422.389f);

    immutable SpellRule[] spellRules = [
        SpellRule(shrouds[0], pulsesOnCreature: true), SpellRule(shrouds[1], pulsesOnCreature: true),
        SpellRule(shrouds[2], pulsesOnCreature: true), SpellRule(shrouds[3], pulsesOnCreature: true),
        SpellRule(shadowPulse, pulsesOnCreature: true), SpellRule(shadowSummon, summonsWildCreature: true),
        SpellRule(boltSplash[0], harmsFriendsAround: true), SpellRule(boltSplash[1], harmsFriendsAround: true),
        SpellRule(boltSplash[2], harmsFriendsAround: true), SpellRule(boltSplash[3], harmsFriendsAround: true),
        SpellRule(pactPulse, harmsFriendsAround: true), SpellRule(vampireGift, observesCombatOutput: true),
        // All eight bite records trigger the 10-player normal essence. Use the copy's own difficulty instead.
        SpellRule(bites[0], effectChances: [100, 0, 100]), SpellRule(bites[1], effectChances: [100, 0, 100]),
        SpellRule(bites[2], effectChances: [100, 0, 100]), SpellRule(bites[3], effectChances: [100, 0, 100]),
        SpellRule(queenBites[0], effectChances: [100, 0, 100]), SpellRule(queenBites[1], effectChances: [100, 0, 100]),
        SpellRule(queenBites[2], effectChances: [100, 0, 100]), SpellRule(queenBites[3], effectChances: [100, 0, 100]),
    ];

    @creature("boss_wrath_icecrown_blood_queen")
    struct BloodQueen
    {
        enum Step : ubyte { mirror, bite, slash, pact, shadows, bolt, liftOff, rise, rain, land, resume, berserk }
        Schedule!Step steps;
        EntityRef tank, reflected;
        @transient EntityRef[] vampires;
        ubyte mode, volley;
        bool airborne;

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            if (me.askDungeon(councilState) != EncounterState.done)
            {
                me.evade();
                return;
            }
            mode = cast(ubyte) me.askDungeon(raidMode);
            me.sayText(38_048);
            me.signalDungeon(bloodQueenState, EncounterState.inProgress);
            me.zoneCombat();
            me.castSelf(shroud, triggered: true);
            steps.after(Step.mirror, 2500.msecs);
            steps.after(Step.bite, 15.seconds);
            steps.after(Step.slash, 20.seconds);
            steps.after(Step.pact, 15.seconds);
            steps.after(Step.shadows, 30.seconds);
            steps.after(Step.bolt, 20.seconds);
            steps.after(Step.liftOff, 125.seconds);
            steps.after(Step.berserk, 330.seconds);
        }

        void on(ref CreatureContext me, const ref Signal e)
        {
            import std.algorithm.searching : canFind;

            const player = EntityRef(cast(uint) e.value);
            if (e.id == spreadBite && e.from.isPlayer && player != e.from && me.healthOf(player)
                && me.hasAura(e.from, bloodthirst[mode]))
            {
                me.removeAura(e.from, bloodthirst[mode]);
                me.castAs(e.from, playerEssence[mode], e.from, triggered: true);
                me.castAs(player, queenEssence[mode], player, triggered: true);
                fedBlade(me, e.from);
                return;
            }
            if (e.id == addVampire && player && !vampires.canFind(player))
            {
                vampires ~= player;
                me.signalDungeon(vampireMade, cast(int) player.guid);
                if (mode & 2)
                    me.castSelf(darkfallen, triggered: true);
            }
        }

        void on(ref CreatureContext me, Step step)
        {
            if (heldDuringAir(step) && (airborne || me.casting))
            {
                steps.after(step, retry);
                return;
            }
            final switch (step)
            {
            case Step.mirror:
                mirror(me);
                steps.after(step, 2500.msecs);
                break;
            case Step.bite:
                onTargets(me, 1, (target) {
                    me.sayText(me.random(2) ? 38_053 : 38_058, target);
                    me.castSpell(queenBite, target, triggered: true);
                });
                break;
            case Step.slash:
                if (reflected)
                    me.castSpell(slash, reflected, triggered: true);
                steps.after(step, between(me, 20_000, 24_000));
                break;
            case Step.pact:
                me.sayText(38_062);
                onTargets(me, mode & 1 ? 3 : 2, (target) { me.castSpell(pact, target, triggered: true); });
                steps.after(step, 30.seconds);
                break;
            case Step.shadows:
                me.sayText(38_063);
                onTargets(me, 1, (target) {
                    me.sayText(38_619, target);
                    me.castSpell(shadows, target, triggered: true);
                });
                steps.after(step, 30.seconds);
                break;
            case Step.bolt:
                onTargets(me, mode & 1 ? 3 : 1, (target) { me.castSpell(bloodbolt, target, triggered: true); });
                steps.after(step, between(me, 18_000, 25_000));
                break;
            case Step.liftOff:
                airborne = true;
                me.melee(on: false);
                me.combatMovement(on: false);
                me.moveNow(center, 1);
                steps.after(Step.rise, 3.seconds);
                break;
            case Step.rise:
                me.sayText(38_061);
                me.castSelf(terror, triggered: true);
                me.flying(on: true);
                me.moveNow(overhead, 2);
                steps.after(Step.rain, 3.seconds);
                break;
            case Step.rain:
                if (!volley)
                    me.castSelf(whirl, triggered: true);
                onTargets(me, mode & 1 ? 8 : 4, (target) { me.castSpell(airBolt[mode], target, triggered: true); });
                if (++volley < 3)
                    steps.after(step, 2.seconds);
                else
                    steps.after(Step.land, 2.seconds);
                break;
            case Step.land:
                me.moveNow(center, 3);
                steps.after(Step.resume, 2.seconds);
                break;
            case Step.resume:
                airborne = false;
                volley = 0;
                me.flying(on: false);
                me.melee(on: true);
                me.combatMovement(on: true);
                steps.after(Step.liftOff, 125.seconds);
                break;
            case Step.berserk:
                me.sayText(38_068);
                me.sayText(34_057);
                me.castSelf(berserk, triggered: true);
                break;
            }
        }

        private static bool heldDuringAir(Step step)
        {
            return step <= Step.bolt;
        }

        private void mirror(ref CreatureContext me)
        {
            Location origin;
            const victim = me.victim;
            if (!victim || !me.locationOf(victim, origin))
                return;
            EntityRef nearest;
            EntityRef[25] nearby;
            float distance = float.max;
            foreach (player; nearby[0 .. me.playersNear(75, nearby[])])
            {
                Location at;
                if (player == victim || !me.locationOf(player, at))
                    continue;
                const candidate = origin.distanceSq(at);
                if (candidate < distance)
                {
                    nearest = player;
                    distance = candidate;
                }
            }
            if (!nearest || (nearest == reflected && victim == tank))
                return;
            clearMirror(me);
            tank = victim;
            reflected = nearest;
            me.castAs(reflected, mirrorDamage, tank, triggered: true);
            me.castAs(tank, mirrorDummy, reflected, triggered: true);
            me.castSpell(mirrorVisual, tank, triggered: true);
            mirrorFell(me, reflected);
        }

        private void onTargets(ref CreatureContext me, uint count, scope void delegate(EntityRef) use)
        {
            EntityRef[25] nearby, eligible;
            size_t pool;
            foreach (player; nearby[0 .. me.playersNear(120, nearby[])])
                if (player != me.victim && player != reflected)
                    eligible[pool++] = player;
            while (count-- && pool)
            {
                const index = me.random(cast(uint) pool);
                use(eligible[index]);
                eligible[index] = eligible[--pool];
            }
        }

        private void clearMirror(ref CreatureContext me)
        {
            if (tank)
            {
                me.removeAura(tank, mirrorDamage);
                me.removeAura(tank, mirrorVisual);
            }
            if (reflected)
                me.removeAura(reflected, mirrorDummy);
        }

        private void cleanUp(ref CreatureContext me)
        {
            steps.clear();
            vampires = null;
            airborne = false;
            volley = 0;
            clearMirror(me);
            tank = reflected = EntityRef.init;
            me.flying(on: false);
            me.melee(on: true);
            me.combatMovement(on: true);
            me.removeAura(me.self, shrouds[mode]);
            me.removeAura(me.self, darkfallen);
            me.removeAura(me.self, berserk);
            EntityRef[25] nearby;
            foreach (player; nearby[0 .. me.playersNear(120, nearby[])])
                foreach (debuff; [queenEssence[mode], playerEssence[mode], bloodthirst[mode], slashes[mode], pact,
                    shadowTrail, shadows, frenzy, vampireGift])
                    me.removeAura(player, debuff);
            foreach (trail; nearby[0 .. me.creaturesNearby(shadowEntry, 120, nearby[])])
                me.despawn(trail);
        }

        void on(ref CreatureContext me, const ref Reset e)
        {
            cleanUp(me);
            me.sayText(38_064);
            me.signalDungeon(bloodQueenState, EncounterState.failed);
        }

        void on(ref CreatureContext me, const ref Died e)
        {
            cleanUp(me);
            creditInfusion(me, bloodQuest);
            me.sayText(38_069);
            me.signalDungeon(bloodQueenState, EncounterState.done);
        }

        void on(ref CreatureContext me, const ref KilledUnit e)
        {
            if (e.victim.isPlayer)
                me.sayText(me.random(2) ? 38_066 : 38_067);
        }
    }

    @spell("spell_icecrown_vampiric_bite")
    @spellIds(bites[0], bites[1], bites[2], bites[3], queenBites[0], queenBites[1], queenBites[2], queenBites[3])
    struct VampiricBite
    {
        void on(ref SpellContext s, const ref CastChecked e)
        {
            if (!e.caster.isPlayer)
                return;
            if (!e.target.isPlayer || e.caster == e.target || vampire(s, e.target)
                || (!s.hasAura(e.caster, bloodthirst[0]) && !s.hasAura(e.caster, bloodthirst[1])))
                s.refuse();
        }

        void on(ref SpellContext s, const ref SpellFinished e)
        {
            if (!e.target.isPlayer)
                return;
            foreach (i, spell; queenBites)
                if (s.spellId == spell)
                    s.castSpell(e.target, queenEssence[i], e.target);
        }

        void on(ref SpellContext s, const ref SpellLanded e)
        {
            if (e.missed || !e.caster.isPlayer || !e.target.isPlayer)
                return;
            EntityRef[1] queen;
            if (s.creaturesNearby(e.caster, queenEntry, 120, queen[]))
                s.signal(queen[0], spreadBite, cast(int) e.target.guid);
        }

        private bool vampire(ref SpellContext s, EntityRef who)
        {
            foreach (i, spell; queenEssence)
                if (s.hasAura(who, spell) || s.hasAura(who, playerEssence[i]) || s.hasAura(who, bloodthirst[i]))
                    return true;
            return false;
        }
    }

    @spell("spell_icecrown_essence_of_the_blood_queen")
    @spellIds(queenEssence[0], queenEssence[1], queenEssence[2], queenEssence[3], playerEssence[0], playerEssence[1],
        playerEssence[2], playerEssence[3])
    struct VampireEssence
    {
        void on(ref SpellContext s, const ref AuraApplied e)
        {
            if (e.effect == 0 && e.target.isPlayer)
            {
                EntityRef[1] queen;
                if (s.creaturesNearby(e.target, queenEntry, 120, queen[]))
                    s.signal(queen[0], addVampire, cast(int) e.target.guid);
                s.castSpell(e.target, vampireGift, e.target);
            }
        }

        // The gift goes with the essence; a fed vampire's next essence brings it back.
        void on(ref SpellContext s, const ref AuraEnded e)
        {
            if (e.effect == 0 && e.target.isPlayer)
                s.removeAura(e.target, vampireGift);
        }
    }

    /// A vampire draws no threat and drinks a share of the damage it deals.
    @spell("spell_icecrown_vampire_gift")
    @spellIds(vampireGift)
    struct VampireGift
    {
        void on(ref SpellContext s, const ref AuraCombatOutput e)
        {
            if (e.healing || !e.recipient.isCreature)
                return;
            const share = s.auraAmount(e.bearer, vampireGift, 1);
            if (const health = cast(int) (cast(ulong) e.amount * share / 100))
                s.castCustom(e.bearer, vampireHeal, e.bearer, [health, 0, 0]);
        }
    }

    @spell("spell_icecrown_frenzied_bloodthirst")
    @spellIds(bloodthirst[0], bloodthirst[1])
    struct Bloodthirst
    {
        void on(ref SpellContext s, const ref AuraApplied e)
        {
            if (e.effect == 0 && e.target.isPlayer)
                if (const queen = s.creatureNearby(e.target, queenEntry, 120))
                    s.sayBroadcast(queen, 38_515, e.target);
        }

        void on(ref SpellContext s, const ref AuraEnded e)
        {
            if (e.expired && e.effect == 0 && e.target.isPlayer)
            {
                EntityRef[1] queen;
                if (s.creaturesNearby(e.target, queenEntry, 120, queen[]))
                    s.castSpell(queen[0], frenzy, e.target);
            }
        }
    }

    @spell("spell_icecrown_pact_of_the_darkfallen")
    @spellIds(pact)
    struct PactOfTheDarkfallen
    {
        void on(ref SpellContext s, const ref AuraTickEnded e)
        {
            if (e.effect != 1)
                return;
            EntityRef[25] nearby, participants;
            size_t count;
            foreach (player; nearby[0 .. s.playersNear(e.target, 120, nearby[])])
                if (s.hasAura(player, pact))
                    participants[count++] = player;
            const origin = s.location(e.target);
            foreach (linked; participants[0 .. count])
                if (origin.distanceSq(s.location(linked)) > 25)
                {
                    s.castSpell(e.target, pactPulse, e.target);
                    return;
                }
            foreach (linked; participants[0 .. count])
                s.removeAura(linked, pact);
        }
    }

    @creature("npc_wrath_blood_queen_shadows")
    struct Shadows
    {
        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.castSelf(shadowPulse, triggered: true);
            me.despawn(30_000);
        }
    }
}
