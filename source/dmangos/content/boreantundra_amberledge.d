/**
 * The Kirin Tor's quests of Amber Ledge: Prison Break, Abduction, The Art of Persuasion and Rescuing Evanor, in which
 * four mages fly with the player to the floating prison and burn its guards. Timing and lines as TrinityCore has them.
 */
module dmangos.content.boreantundra_amberledge;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    // -------------------------------------------------------------------
    // Prison Break
    // -------------------------------------------------------------------

    private immutable uint[2] arcanePrisoners = [45_446, 45_448]; // summoned at the prison that was opened

    @spell("spell_wrath_arcane_prisoner_rescue") @spellIds(45_449)
    struct ArcanePrisonerRescue
    {
        void on(ref SpellContext it, const ref EffectHit e)
        {
            it.consume();
            it.castSpell(e.caster, arcanePrisoners[it.random(arcanePrisoners.length)], e.caster);
        }
    }

    @creature("npc_wrath_arcane_prisoner")
    struct ArcanePrisoner
    {
        enum uint killCredit = 45_456, hearthstone = 45_451;
        static immutable uint[4] thanks = [24_543, 24_544, 24_545, 24_546];
        enum Step : ubyte { thank, leave }
        Schedule!Step steps;

        void on(ref CreatureContext me, const ref Spawned e) { steps.after(Step.thank, 2.seconds); }

        void on(ref CreatureContext me, Step step)
        {
            if (step == Step.leave)
            {
                me.despawn();
                return;
            }
            const rescuer = me.owner;
            me.face(rescuer);
            me.castSpell(killCredit, rescuer, triggered: true);
            me.castSelf(hearthstone);
            me.sayText(thanks[me.random(thanks.length)], rescuer);
            steps.after(Step.leave, 10.seconds);
        }
    }

    // -------------------------------------------------------------------
    // Abduction
    // -------------------------------------------------------------------

    private enum uint arcaneBinder = 45_611, capturedSorcerer = 25_474;

    /// A sorcerer bound at a quarter of its health: three seconds later it stands there chained.
    @creature("npc_wrath_beryl_sorcerer")
    struct BerylSorcerer
    {
        enum uint chainsForceCast = 45_625, frostbolt = 9672, canBeCaptured = 24_694;
        enum Step : ubyte { frostbolt, chain }
        Schedule!Step steps;
        EntityRef captor;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            captor = EntityRef.init;
            hold(me, bound: false);
        }

        void on(ref CreatureContext me, const ref Reset e) { steps.cancel(Step.frostbolt); }

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            steps.every(Step.frostbolt, 3.seconds, 4.seconds);
        }

        void on(ref CreatureContext me, const ref Damaged e)
        {
            if (e.crossed(25) && e.after && !captor)
                me.sayText(canBeCaptured);
        }

        void on(ref CreatureContext me, const ref SpellHit e)
        {
            if (e.spell != arcaneBinder || !e.caster.isPlayer || captor)
                return;
            captor = e.caster;
            hold(me, bound: true);
            me.interrupt();
            steps.cancel(Step.frostbolt);
            steps.after(Step.chain, 3.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            if (step == Step.frostbolt)
            {
                me.castSpell(frostbolt, me.victim);
                return;
            }
            me.castSpell(chainsForceCast, captor, triggered: true);
            me.killCredit(captor, capturedSorcerer);
            me.despawn(1500);
        }

        private void hold(ref CreatureContext me, bool bound)
        {
            me.reactState(bound ? Reaction.passive : Reaction.aggressive);
            me.melee(on: !bound);
            me.combatMovement(on: !bound);
            me.unitFlags(UnitFlag.pacified, set: bound);
        }
    }

    /// The captive walks behind its captor to Librarian Donathan.
    @creature("npc_wrath_captured_beryl_sorcerer")
    struct CapturedSorcerer
    {
        enum uint chainsOnPlayer = 45_632;
        enum Step : ubyte { follow }
        Schedule!Step steps;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.defensive);
            steps.after(Step.follow, 500.msecs);
        }

        void on(ref CreatureContext me, Step step)
        {
            const captor = me.owner;
            me.castSpell(chainsOnPlayer, captor, triggered: true);
            me.follow(captor);
        }
    }

    /// Handed over: the player's captive is taken away. (A scripted area effect hits its caster alone: the script
    /// looks for the captive.)
    @spell("spell_wrath_abduction_completed") @spellIds(45_651)
    struct AbductionCompleted
    {
        void on(ref SpellContext it, const ref EffectHit e)
        {
            it.consume();
            if (e.effect != 0)
                return;
            EntityRef[16] near;
            foreach (captive; near[0 .. it.creaturesNearby(e.caster, capturedSorcerer, 100, near)])
                if (it.ownerOf(captive) == e.caster)
                    it.despawn(captive);
        }
    }

    // -------------------------------------------------------------------
    // The Art of Persuasion
    // -------------------------------------------------------------------

    @creature("npc_wrath_imprisoned_beryl_sorcerer")
    struct ImprisonedSorcerer
    {
        enum uint needle = 45_634, prototype = 48_252, needleImpact = 45_702, prototypeImpact = 48_254;
        enum uint confession = 5; // the needle that breaks him
        static immutable uint[5] answers = [24_735, 24_736, 24_737, 24_738, 24_739];
        static immutable uint[3] nothingLeft = [24_740, 24_755, 24_756];
        static immutable uint[10] toPrototype = [26_307, 26_308, 26_309, 26_310, 26_311, 26_312, 26_313, 26_314, 26_315,
            26_316];

        void on(ref CreatureContext me, const ref SpellHit e)
        {
            if ((e.spell != needle && e.spell != prototype) || !e.caster.isPlayer)
                return;
            me.castSelf(e.spell == needle ? needleImpact : prototypeImpact, triggered: true);
            const pricks = me.auraStacks(e.caster, e.spell);
            if (!pricks)
                return;
            if (e.spell == prototype)
            {
                if (pricks <= toPrototype.length)
                    me.whisperText(toPrototype[pricks - 1], e.caster);
                return;
            }
            me.whisperText(pricks <= answers.length ? answers[pricks - 1] : nothingLeft[me.random(nothingLeft.length)],
                e.caster);
            if (pricks == confession)
                me.killCredit(e.caster, me.self.entry);
        }
    }

    // -------------------------------------------------------------------
    // Rescuing Evanor
    // -------------------------------------------------------------------

    private enum uint rescuingEvanor = 11_681;
    private enum uint archus = 27_888, moran = 25_727, preston = 25_732, austin = 25_733, guardian = 25_724;
    private immutable uint[4] mages = [archus, moran, preston, austin];
    private enum uint evanorPrison = 187_884, prisonMarker = 24_771;
    private enum uint fireball = 45_913, burning = 42_726, feignDeath = 29_266;
    private enum Tag takeWing = tag!"amberledge.take_wing", guardDown = tag!"amberledge.guard_down";

    @creature("npc_wrath_warmage_anzim")
    struct WarmageAnzim
    {
        enum uint flightToPrison = 45_992, takeWingLine = 24_886;
        enum Step : ubyte { mages }
        Schedule!Step steps;

        void on(ref CreatureContext me, const ref QuestAccepted e)
        {
            if (e.quest != rescuingEvanor)
                return;
            me.castSpell(flightToPrison, e.player, triggered: true);
            me.sayText(takeWingLine);
            steps.after(Step.mages, 1.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            foreach (entry; mages)
                if (const mage = me.creatureNearby(entry, 50))
                    me.signal(mage, takeWing);
        }
    }

    /// One of the four mages: flies its path to the prison and throws two balls of fire at its guards.
    @creature("npc_wrath_amber_ledge_mage")
    struct PrisonMage
    {
        private static struct Flight
        {
            uint entry, path, attackPoint;
            uint firstBall; /// milliseconds at that point before the first
        }

        static immutable Flight[4] flights = [Flight(archus, 200_223_105, 14, 0), Flight(moran, 200_205_817, 18, 2000),
            Flight(preston, 200_205_857, 15, 5000), Flight(austin, 200_205_865, 18, 3000)];
        enum uint forDalaran = 24_890;
        enum Step : ubyte { firstBall, secondBall, home }
        Schedule!Step steps;
        bool away;

        void on(ref CreatureContext me, const ref Spawned e) { away = false; }

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id != takeWing || away)
                return;
            away = true;
            me.walkTablePath(flight(me).path, run: true);
            // (the flight is over by then, whatever held it up)
            steps.after(Step.home, 150.seconds);
        }

        void on(ref CreatureContext me, const ref WaypointReached e)
        {
            const way = flight(me);
            if (!away || e.path != way.path)
                return;
            if (e.point == way.attackPoint)
            {
                if (me.self.entry == archus)
                    me.sayText(forDalaran);
                steps.after(Step.firstBall, msecs(way.firstBall));
            }
            else if (e.point == me.waypointCountOf(way.path))
                me.despawn();
        }

        void on(ref CreatureContext me, Step step)
        {
            if (step == Step.home)
            {
                me.despawn();
                return;
            }
            EntityRef[4] guards;
            foreach (guard; guards[0 .. me.creaturesNearby(guardian, 60, guards)])
                if (!me.hasAura(guard, feignDeath))
                {
                    me.castSpell(fireball, guard, triggered: true);
                    break;
                }
            if (step == Step.firstBall)
                steps.after(Step.secondBall, 6.seconds);
        }

        private static Flight flight(ref CreatureContext me)
        {
            foreach (const ref f; flights)
                if (f.entry == me.self.entry)
                    return f;
            return Flight.init;
        }
    }

    /// A guard of the floating prison: set on fire by the first ball, brought down by the second.
    @creature("npc_wrath_evanor_prison_guard")
    struct PrisonGuard
    {
        enum Step : ubyte { chain }
        enum uint chains = 45_940, chainTarget = 25_594;
        Schedule!Step steps;
        ubyte struck;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            struck = 0;
            me.reactState(Reaction.passive);
            steps.after(Step.chain, 1.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            if (const end = me.creatureNearby(chainTarget, 10))
                me.castSpell(chains, end);
        }

        void on(ref CreatureContext me, const ref SpellHit e)
        {
            if (e.spell != fireball || struck == 2)
                return;
            me.interrupt();
            if (++struck == 1)
            {
                me.castSelf(burning, triggered: true);
                me.wander(5);
                return;
            }
            me.follow(EntityRef.init); // he stands still again
            me.castSelf(feignDeath, triggered: true);
            if (const marker = me.creatureNearby(prisonMarker, 60))
                me.signal(marker, guardDown);
            me.despawn(25_000);
        }
    }

    /// The marker in the prison: with its four guards down the prison opens, and Archmage Evanor comes out.
    @creature("npc_wrath_evanor_prison")
    struct EvanorPrison
    {
        enum uint summonEvanor = 46_013;
        enum Step : ubyte { open, evanor, again }
        Schedule!Step steps;
        ubyte down;

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id == guardDown && ++down == 4)
                steps.after(Step.open, 3.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.open:
                if (const cage = me.objectNearby(evanorPrison, 20))
                    me.useObject(cage);
                steps.after(Step.evanor, 5.seconds);
                break;
            case Step.evanor:
                me.castSelf(summonEvanor);
                steps.after(Step.again, 1.seconds);
                break;
            case Step.again:
                down = 0;
                break;
            }
        }
    }

    /// Evanor, free: she takes those who came for her to the tower at Amber Ledge.
    @creature("npc_wrath_freed_archmage_evanor")
    struct FreedEvanor
    {
        enum uint teleport = 46_018, teleportVisual = 41_232, thanks = 24_995, stayClose = 24_996;
        enum Step : ubyte { hurry, leave, gone }
        Schedule!Step steps;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.sayText(thanks);
            steps.after(Step.hurry, 3.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            if (step == Step.gone)
            {
                me.despawn();
                return;
            }
            if (step == Step.hurry)
            {
                me.sayText(stayClose);
                steps.after(Step.leave, 3.seconds);
                return;
            }
            Location tower;
            if (me.spellDestination(teleport, tower))
            {
                EntityRef[40] near;
                foreach (who; near[0 .. me.playersNear(50, near)])
                {
                    const quest = me.questStatus(who, rescuingEvanor);
                    if (quest == QuestProgress.incomplete || quest == QuestProgress.complete)
                        me.teleport(who, tower);
                }
            }
            me.castSelf(teleportVisual);
            steps.after(Step.gone, 2.seconds);
        }
    }
}
