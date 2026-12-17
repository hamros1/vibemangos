/**
 * Onyxia's Lair (map 249): the copy's script (Onyxia's encounter) and Onyxia herself, who fights on the
 * ground, takes to the air at two thirds of her health (fireballs, deep breaths across the lair, her
 * whelps pouring out of their nests) and lands at two fifths to fight to the end, roaring in fear.
 */
module dmangos.content.onyxia;

import core.time : Duration;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;
import dmangos.scripting.encounter : between, retry, where;

/// Creatures of the lair.
enum : uint
{
    npcOnyxia = 10_184,
    npcOnyxiaWhelp = 11_262,
    npcOnyxiaTrigger = 12_758, /// the middle of her lair
    npcOnyxianLairGuard = 36_561,
}

/// The copy's encounters: just hers, and when she took off.
enum OnyxiaData : uint
{
    onyxia = 0,
    liftoff = 4, /// a value of `onyxia`: she is in the air
}

/// The copy's own record of the fight: a signal.
enum Tag saveFight = tag!"onyxia.save_fight";
private enum Tag raidSize = tag!"onyxia.raid_size";
private enum Tag breathHit = tag!"onyxia.breath_hit"; /// her deep breath hurt a player

/// What the copy remembers of Onyxia's fight.
@instance("instance_onyxias_lair")
struct OnyxiasLair
{
    EncounterState onyxia;
    bool inAir; /// her phase in the air began
    @transient EntityRef dragon;
    @transient EntityRef[] pendingAdds;
    @transient bool recovering;
    static if (isWotlk)
    {
        enum LairStep : ubyte { hatched }
        @transient Schedule!LairStep steps;
        @transient uint whelps, whelpsInTime; /// since she took off; within ten seconds
        @transient bool breathedOn;           /// a player was hurt by a deep breath
    }

    void on(ref InstanceContext copy, const ref Restored e)
    {
        if (onyxia != EncounterState.inProgress)
            return;
        if (copy.entryKilled(npcOnyxia))
        {
            onyxia = EncounterState.done;
            inAir = false;
        }
        else if (copy.hasSavedCreature(npcOnyxia))
        {
            recovering = true;
            copy.waitForPlayer();
        }
    }

    void on(ref InstanceContext copy, const ref CreatureLoaded e)
    {
        if (e.creature.entry == npcOnyxia)
        {
            dragon = e.creature;
            return;
        }
        if (onyxia != EncounterState.inProgress)
            return;
        static if (isWotlk)
            if (e.creature.entry == npcOnyxiaWhelp)
                ++whelps;
        switch (e.creature.entry)
        {
        case npcOnyxianLairGuard:
            static if (isWotlk)
            {
                copy.checkpointCreature(e.creature);
                pendingAdds ~= e.creature;
            }
            break;
        case npcOnyxiaWhelp:
            pendingAdds ~= e.creature;
            break;
        default: break;
        }
    }

    void on(ref InstanceContext copy, const ref PlayerEntered e)
    {
        if (!recovering)
            return;
        recovering = false;
        if (dragon && !copy.alive(copy.victimOf(dragon)))
            copy.attack(dragon, e.player);
        foreach (add; pendingAdds)
            if (copy.alive(add) && !copy.alive(copy.victimOf(add)))
                copy.attack(add, e.player);
        pendingAdds = null;
    }

    void on(ref InstanceContext copy, const ref Signal e)
    {
        if (e.id == saveFight)
        {
            if (onyxia == EncounterState.inProgress)
                checkpointFight(copy, e.from);
            return;
        }
        static if (isWotlk)
            if (e.id == breathHit)
                breathedOn = true;
        if (e.id != OnyxiaData.onyxia)
            return;
        static if (isWotlk)
        {
            if (e.value == EncounterState.inProgress)
            {
                copy.startTimedAchievements(6601);
                whelpsInTime = 0;
                breathedOn = false;
            }
            else if (e.value == OnyxiaData.liftoff)
            {
                whelps = 0;
                steps.after(LairStep.hatched, 10.seconds);
            }
        }
        if (e.value == OnyxiaData.liftoff)
        {
            inAir = true;
            checkpointFight(copy, e.from);
            return;
        }
        onyxia = cast(EncounterState) e.value;
        inAir = false;
        if (onyxia == EncounterState.inProgress)
            checkpointFight(copy, e.from);
        else
        {
            pendingAdds = null;
            copy.checkpoint();
        }
        if (onyxia == EncounterState.done)
        {
            copy.log("Onyxia is slain");
            static if (isWotlk)
            {
                copy.completeEncounter(0);
                copy.bindPlayers();
            }
        }
    }

    static if (isWotlk)
    {
        void on(ref InstanceContext copy, LairStep step) { whelpsInTime = whelps; }

        void on(ref InstanceContext copy, const ref InstanceCondition e)
        {
            if (e.id == 12_565 || e.id == 12_568) // Many Whelps! Handle It!, with 10 and 25 players
                copy.answer(whelpsInTime >= 50);
            else if (e.id == 12_566 || e.id == 12_569) // She Deep Breaths More
                copy.answer(!breathedOn);
        }
    }

    private void checkpointFight(ref InstanceContext copy, EntityRef boss)
    {
        if (boss)
            copy.checkpointCreature(boss);
        foreach (add; pendingAdds)
            copy.checkpointCreature(add);
        pendingAdds = null;
    }

    void on(ref InstanceContext copy, const ref Asked e)
    {
        if (e.id == OnyxiaData.onyxia)
            copy.answer(inAir ? OnyxiaData.liftoff : onyxia);
        else if (e.id == raidSize)
            copy.answer(copy.difficulty);
    }
}

/**
 * Onyxia. Phase one, on the ground: flame breath, cleave, tail sweep, wing buffet, knock away, and a deep
 * breath down the entrance if she is drawn out of her lair. At 65% she flies: fireballs at random, and
 * every so often a deep breath across the lair or a flight to a neighbouring spot, while whelps come.
 * At 40% she lands, and adds Bellowing Roar.
 */
@creature("boss_onyxia")
struct Onyxia
{
    enum : int
    {
        sayAggro = -1_249_000,
        sayKill = -1_249_001,
        sayPhase2 = -1_249_002,
        sayPhase3 = -1_249_003,
        emoteBreath = -1_249_004,
        sayKite = -1_249_005,
    }
    enum : uint
    {
        wingBuffet = 18_500,
        flameBreath = 18_435,
        cleave = isWotlk ? 68_868 : 19_983,
        tailSweep = isWotlk ? 68_867 : 15_847,
        knockAway = 19_633,
        fireball = 18_392,
        dragonHover = 18_430,
        pacifySelf = 19_951,
        breathEntrance = 21_131,
        bellowingRoar = 18_431,
        heatedGround = 22_191,
    }

    /// Where she flies, and the deep breath she breathes from there (across to the point opposite).
    static struct Spot
    {
        uint breath;
        Location at;
    }

    static immutable Spot[8] spots = [
        Spot(17_086, Location(24.16332f, -216.0808f, -58.98009f)),   // north
        Spot(18_617, Location(10.2191f, -247.912f, -60.896f)),       // north-east
        Spot(18_576, Location(-15.00505f, -244.4841f, -60.40087f)),  // east
        Spot(18_564, Location(-63.5156f, -240.096f, -60.477f)),      // south-east
        Spot(18_351, Location(-66.3589f, -215.928f, -64.23904f)),    // south
        Spot(18_596, Location(-58.2509f, -189.020f, -60.790f)),      // south-west
        Spot(18_609, Location(-16.70134f, -181.4501f, -61.98513f)),  // west
        Spot(18_584, Location(12.26687f, -181.1084f, -60.23914f)),   // north-west
    ];
    enum ubyte north = 0, south = 4;
    static immutable landAt = Location(-1.060547f, -229.9293f, -86.14094f);
    static immutable liftoffAt = Location(-66.3589f, -215.928f, -84.25523f, 6.248279f);
    static immutable Location[2] whelpNests = [
        Location(-30.127f, -254.463f, -89.440f), Location(-30.817f, -177.106f, -89.258f)];

    /// Points of her `moveNow`s: the spots are 0 .. 7.
    enum : uint { pointLiftoff = 9, pointInitNorth = 10, pointLand = 11 }

    enum Phase : ubyte
    {
        start = 1,      /// on the ground, above 65%
        breath = 2,     /// in the air
        end = 3,        /// on the ground again
        breathPost = 4, /// landing
        toLiftoff = 5,  /// going to where she takes off
        breathPre = 6,  /// taking off, flying to the north end
    }

    enum Step : ubyte
    {
        checkInLair, bellowingRoar, flameBreath, cleave, tailSweep, wingBuffet, knockAway, fireball,
        movement, summonWhelps, transition, breathMove, saveFight, summonLairGuard,
    }

    Schedule!Step steps;
    Phase phase = Phase.start;
    ubyte movePoint;
    ubyte whelpsSummoned, whelpsPerWave = 20;
    bool yelledLured, firstWaveDone;
    EntityRef fireballVictim;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        rest(me);
    }

    void on(ref CreatureContext me, const ref Reset e)
    {
        rest(me);
        me.signalDungeon(OnyxiaData.onyxia, EncounterState.failed);
    }

    /// Back as she was before the fight: asleep on the ground.
    private void rest(ref CreatureContext me)
    {
        steps.clear();
        phase = Phase.start;
        movePoint = north;
        whelpsSummoned = 0;
        whelpsPerWave = 20;
        yelledLured = firstWaveDone = false;
        me.flying(false);
        me.combatMovement(on: true);
        me.melee(on: true);
        me.standState(StandState.sleep);
    }

    void on(ref CreatureContext me, const ref Evaded e)
    {
        steps.clear();
        me.flying(false);
        static if (!isWotlk)
        {
            me.removeAura(me.self, pacifySelf);
            me.removeAura(me.self, dragonHover);
        }
    }

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        me.say(sayAggro);
        me.standState(StandState.stand);
        steps.after(Step.checkInLair, 3.seconds);
        steps.after(Step.flameBreath, between(me, 10_000, 20_000));
        steps.after(Step.cleave, between(me, 2000, 5000));
        steps.after(Step.tailSweep, between(me, 15_000, 20_000));
        steps.after(Step.wingBuffet, between(me, 10_000, 20_000));
        steps.after(Step.knockAway, between(me, 20_000, 30_000));
        me.signalDungeon(OnyxiaData.onyxia, EncounterState.inProgress);
    }

    void on(ref CreatureContext me, const ref KilledUnit e)
    {
        if (e.victim.isPlayer)
            me.say(sayKill);
    }

    void on(ref CreatureContext me, const ref Died e)
    {
        steps.clear();
        me.signalDungeon(OnyxiaData.onyxia, EncounterState.done);
    }

    void on(ref CreatureContext me, const ref Damaged e)
    {
        if (phase == Phase.start && e.after <= 65)
        {
            // Up she goes: to the south end of the lair first.
            phase = Phase.toLiftoff;
            me.say(sayPhase2);
            foreach (s; [Step.checkInLair, Step.flameBreath, Step.cleave, Step.tailSweep, Step.wingBuffet,
                    Step.knockAway, Step.bellowingRoar])
                steps.cancel(s);
            me.combatMovement(on: false);
            me.melee(on: false);
            me.moveNow(liftoffAt, pointLiftoff);
            steps.after(Step.saveFight, 0.msecs);
        }
        else if (phase == Phase.breath && e.after <= 40)
        {
            // Down she comes, for the end.
            phase = Phase.breathPost;
            me.say(sayPhase3);
            steps.cancel(Step.summonWhelps);
            static if (isWotlk)
                steps.cancel(Step.summonLairGuard);
            steps.cancel(Step.fireball);
            steps.cancel(Step.movement);
            steps.cancel(Step.breathMove);
            static if (!isWotlk)
                me.removeAura(me.self, dragonHover);
            me.moveNow(landAt, pointLand);
            steps.after(Step.saveFight, 0.msecs);
        }
    }

    void on(ref CreatureContext me, const ref MovementDone e)
    {
        if (!me.inCombat)
            return;
        switch (e.point)
        {
        case pointLand:
            me.emote(293); // EMOTE_ONESHOT_LAND
            me.flying(false);
            static if (!isWotlk)
                me.removeAura(me.self, pacifySelf);
            steps.after(Step.transition, 2.seconds);
            me.signalDungeon(saveFight);
            return;
        case pointLiftoff:
            steps.after(Step.transition, 3500.msecs);
            me.flying(true);
            me.emote(254); // EMOTE_ONESHOT_LIFTOFF
            break;
        case pointInitNorth:
            phase = Phase.breath;
            static if (!isWotlk)
            {
                me.castSelf(dragonHover, triggered: true);
                me.castSelf(pacifySelf, triggered: true);
            }
            steps.after(Step.fireball, 0.msecs);
            steps.after(Step.movement, 25.seconds);
            break;
        default:
            static if (!isWotlk)
                me.castSelf(dragonHover, triggered: true);
            break;
        }
        if (const middle = me.creatureNearby(npcOnyxiaTrigger, 200))
            me.face(middle);
        me.signalDungeon(saveFight);
    }

    private void transitionPhase(ref CreatureContext me)
    {
        if (phase == Phase.toLiftoff)
        {
            phase = Phase.breathPre;
            steps.after(Step.summonWhelps, 3.seconds);
            static if (isWotlk)
            {
                whelpsPerWave = (me.askDungeon(raidSize) & 1) ? 40 : 20;
                steps.every(Step.summonLairGuard, 46.seconds, 46.seconds);
            }
            me.moveNow(spots[north].at, pointInitNorth);
            me.signalDungeon(OnyxiaData.onyxia, OnyxiaData.liftoff);
        }
        else if (phase == Phase.breathPost)
        {
            phase = Phase.end;
            me.combatMovement(on: true);
            me.melee(on: true);
            if (const victim = me.selectTarget(Pick.topThreat))
                me.attack(victim);
            steps.after(Step.bellowingRoar, 0.msecs);
            steps.after(Step.flameBreath, between(me, 10_000, 20_000));
            steps.after(Step.cleave, between(me, 2000, 5000));
            steps.after(Step.tailSweep, between(me, 15_000, 20_000));
            steps.after(Step.knockAway, between(me, 10_000, 20_000));
            steps.after(Step.checkInLair, 3.seconds);
            me.signalDungeon(OnyxiaData.onyxia, EncounterState.inProgress);
        }
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.transition: transitionPhase(me); break;
        case Step.checkInLair:
            if (me.casting)
            {
                steps.after(step, retry);
                break;
            }
            const middle = me.creatureNearby(npcOnyxiaTrigger, 300);
            if (middle && me.distanceTo(middle) > 90)
            {
                // Drawn out of her lair: she breathes down the tunnel.
                if (!yelledLured)
                {
                    yelledLured = true;
                    me.say(sayKite);
                }
                me.castSelf(breathEntrance);
            }
            else
                yelledLured = false;
            steps.after(step, 3.seconds);
            break;
        case Step.bellowingRoar:
            steps.after(step, me.castSelf(bellowingRoar) == ActionResult.ok ? between(me, 15_000, 45_000) : retry);
            break;
        case Step.flameBreath:
            steps.after(step, me.castSpell(flameBreath) == ActionResult.ok ? between(me, 10_000, 20_000) : retry);
            break;
        case Step.cleave:
            steps.after(step, me.castSpell(cleave) == ActionResult.ok ? between(me, 5000, 10_000) : retry);
            break;
        case Step.tailSweep:
            steps.after(step, me.castSelf(tailSweep) == ActionResult.ok ? between(me, 15_000, 20_000) : retry);
            break;
        case Step.wingBuffet:
            steps.after(step, me.castSelf(wingBuffet) == ActionResult.ok ? between(me, 15_000, 30_000) : retry);
            break;
        case Step.knockAway:
            steps.after(step, me.castSpell(knockAway) == ActionResult.ok ? between(me, 25_000, 40_000) : retry);
            break;
        case Step.fireball:
            const target = me.selectTarget(Pick.random, PickFilter.player);
            if (target && me.castSpell(fireball, target) == ActionResult.ok)
            {
                // Whoever she fireballs she forgets: anyone may be next.
                if (fireballVictim)
                    me.modifyThreat(fireballVictim, -100);
                fireballVictim = target;
                steps.after(step, between(me, 3000, 5000));
            }
            else
                steps.after(step, retry);
            break;
        case Step.movement:
            if (me.casting)
            {
                steps.after(step, retry);
                break;
            }
            final switch (me.random(3))
            {
            case 0: // a deep breath across the lair, flying to the far side
                me.say(emoteBreath);
                me.interrupt();
                me.castSelf(spots[movePoint].breath);
                movePoint = (movePoint + spots.length / 2) % spots.length;
                steps.after(Step.breathMove, 500.msecs);
                steps.after(step, 25.seconds);
                return;
            case 1: // to the spot on her left
                movePoint = cast(ubyte)((movePoint + spots.length - 1) % spots.length);
                break;
            case 2: // to the one on her right
                movePoint = cast(ubyte)((movePoint + 1) % spots.length);
                break;
            }
            steps.after(step, between(me, 15_000, 25_000));
            static if (!isWotlk)
                me.removeAura(me.self, dragonHover);
            me.moveNow(spots[movePoint].at, movePoint);
            break;
        case Step.breathMove:
            me.moveNow(spots[movePoint].at, movePoint);
            me.castSelf(heatedGround, triggered: true);
            break;
        case Step.summonWhelps:
            summonWhelps(me);
            me.signalDungeon(saveFight);
            break;
        case Step.summonLairGuard:
            static if (isWotlk)
            {
                enum entrance = Location(-145.95f, -212.83f, -68.66f);
                if (me.summon(npcOnyxianLairGuard, entrance, 3000, me.selectTarget(Pick.topThreat)))
                    me.signalDungeon(saveFight);
            }
            break;
        case Step.saveFight:
            // Damaged is raised before health changes. Save the new phase after the hit is applied.
            me.signalDungeon(saveFight);
            break;
        }
    }

    void on(ref CreatureContext me, const ref SummonedDied e)
    {
        if (e.summoned.entry == npcOnyxiaWhelp || (isWotlk && e.summoned.entry == npcOnyxianLairGuard))
            me.signalDungeon(saveFight);
    }

    /// A pair of whelps from the nests; after a wave, a pause until the next.
    private void summonWhelps(ref CreatureContext me)
    {
        if (whelpsSummoned >= whelpsPerWave)
        {
            static if (isWotlk)
                steps.after(Step.summonWhelps, 90.seconds);
            else
            {
                const pause = 90_000 - whelpsPerWave * (firstWaveDone ? 3000 : 1750);
                steps.after(Step.summonWhelps, (pause > 0 ? pause : 1000).msecs);
                whelpsPerWave = cast(ubyte)(4 + me.random(7));
            }
            firstWaveDone = true;
            whelpsSummoned = 0;
            return;
        }
        foreach (nest; whelpNests)
            if (me.summon(npcOnyxiaWhelp, nest, 3000, me.selectTarget(Pick.topThreat)))
                ++whelpsSummoned;
        steps.after(Step.summonWhelps, isWotlk ? 500.msecs : firstWaveDone
            ? between(me, 2000, 4000) : between(me, 1000, 2500));
    }
}

static if (isWotlk)
{
    @creature("npc_wrath_onyxian_lair_guard")
    struct OnyxianLairGuard
    {
        enum Step : ubyte { ignite, nova }
        Schedule!Step steps;
        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            steps.every(Step.ignite, 5.seconds, 17.seconds);
            steps.every(Step.nova, 10.seconds, 21.seconds);
        }
        void on(ref CreatureContext me, Step step)
        {
            if (step == Step.ignite)
                me.castSelf(68_959);
            else
                me.castSelf(68_958);
        }
        void on(ref CreatureContext me, const ref Reset e) { steps.clear(); }
    }
}

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

version (unittest)
{
    import std.typecons : BlackHole;
    import dmangos.scripting.registry : ScriptKind, ScriptRuntime;

    /// Onyxia as her script sees her.
    class FakeDragon : BlackHole!CreatureHost
    {
        uint[] casts;
        int[] said;
        Signal[] dungeon;
        bool fighting = true, flies, chases = true, swings = true, castingNow;
        Location[] flights;
        uint[] flightPoints;
        EntityRef[] whelps;
        StandState stand;

        override EntityRef hostSelf() { return EntityRef(0xF130_0000_0000_0001UL | (ulong(npcOnyxia) << 24)); }
        override EntityRef hostVictim() { return EntityRef(7); }
        override bool hostInCombat() { return fighting; }
        override ActionResult hostCast(uint spell, EntityRef, bool) { casts ~= spell; return ActionResult.ok; }
        override ActionResult hostSay(int text, EntityRef) { said ~= text; return ActionResult.ok; }
        override void hostSignalDungeon(uint id, int value) { dungeon ~= Signal(EntityRef.init, id, value); }
        override EntityRef hostSelectTarget(Pick, uint, uint) { return EntityRef(7); }
        override void hostFlying(bool on) { flies = on; }
        override void hostCombatMovement(bool on) { chases = on; }
        override void hostMelee(bool on) { swings = on; }
        override void hostMoveNow(Location at, uint point, bool) { flights ~= at; flightPoints ~= point; }
        override void hostStandState(StandState s) { stand = s; }
        override bool hostCasting() { return castingNow; }
        override float hostDistanceTo(EntityRef) { return 10; }
        override EntityRef hostSummon(uint entry, Location, uint, EntityRef)
        {
            whelps ~= EntityRef(0xF130_0000_0000_0000UL | (ulong(entry) << 24) | whelps.length);
            return whelps[$ - 1];
        }
    }
}

/// Onyxia's three phases: up at 65% (to the south end, then the north, whelps coming, fireballs), the
/// breaths and flights between spots, down at 40% (landing, then the ground fight with her roar).
unittest
{
    import std.algorithm.searching : canFind;

    alias self = dmangos.content.onyxia;
    auto runtime = ScriptRuntime.of!self();
    auto host = new FakeDragon;
    auto me = CreatureContext(host);
    auto h = runtime.create(ScriptKind.creature, "boss_onyxia");
    void run(int ms)
    {
        foreach (_; 0 .. ms / 100)
            runtime.tick(h, me, 100);
    }

    runtime.raise(h, me, Spawned());
    assert(host.stand == StandState.sleep);
    runtime.raise(h, me, EnteredCombat(EntityRef(7)));
    assert(host.said == [Onyxia.sayAggro] && host.stand == StandState.stand);
    run(20_000);
    assert(host.casts.canFind(Onyxia.cleave) && host.casts.canFind(Onyxia.flameBreath));

    // 65%: she stops fighting and goes to the south end.
    runtime.raise(h, me, Damaged(EntityRef(7), 1000, 70, 64));
    assert(host.said[$ - 1] == Onyxia.sayPhase2 && !host.chases && !host.swings);
    assert(host.flightPoints == [Onyxia.pointLiftoff]);
    const castsBefore = host.casts.length;
    run(5000);
    assert(host.casts.length == castsBefore, "no ground abilities on the way");
    runtime.raise(h, me, MovementDone(Onyxia.pointLiftoff));
    assert(host.flies);
    run(3500);
    assert(host.flightPoints[$ - 1] == Onyxia.pointInitNorth);
    assert(host.dungeon.canFind(Signal(EntityRef.init, OnyxiaData.onyxia, OnyxiaData.liftoff)));
    run(3000);
    assert(host.whelps.length == 2, "the first whelps");
    runtime.raise(h, me, MovementDone(Onyxia.pointInitNorth));
    assert(host.casts.canFind(Onyxia.pacifySelf));
    run(5000);
    assert(host.casts.canFind(Onyxia.fireball));
    run(30_000);
    assert(host.flightPoints.length > 2 || host.said.canFind(Onyxia.emoteBreath), "she moves about the lair");
    assert(host.whelps.length >= 20, "a wave of twenty");

    // 40%: she lands.
    runtime.raise(h, me, Damaged(EntityRef(7), 1000, 41, 39));
    assert(host.said[$ - 1] == Onyxia.sayPhase3 && host.flightPoints[$ - 1] == Onyxia.pointLand);
    const whelps = host.whelps.length;
    runtime.raise(h, me, MovementDone(Onyxia.pointLand));
    assert(!host.flies);
    run(2000);
    assert(host.chases && host.swings && host.casts[$ - 1] == Onyxia.bellowingRoar);
    run(10_000);
    assert(host.whelps.length == whelps, "no more whelps");

    // A wipe: home, asleep, and the copy is told.
    runtime.raise(h, me, Evaded());
    runtime.raise(h, me, Reset());
    assert(host.stand == StandState.sleep && !host.flies);
    assert(host.dungeon[$ - 1] == Signal(EntityRef.init, OnyxiaData.onyxia, EncounterState.failed));
}

static if (isWotlk)
{
    /// Her deep breath, on its way across the lair ("without anyone taking damage from a Deep Breath").
    @spell("spell_onyxia_deep_breath")
    @spellIds(
        17_086, 17_087, 17_088, 17_089, 17_090, 17_091, 17_092, 17_093, 17_094, 17_095, 17_097, 18_351, 18_352,
        18_353, 18_354, 18_355, 18_356, 18_357, 18_358, 18_359, 18_360, 18_361, 18_564, 18_565, 18_566, 18_567,
        18_568, 18_569, 18_570, 18_571, 18_572, 18_573, 18_574, 18_575, 18_576, 18_578, 18_579, 18_580, 18_581,
        18_582, 18_583, 18_584, 18_585, 18_586, 18_587, 18_588, 18_589, 18_590, 18_591, 18_592, 18_593, 18_594,
        18_595, 18_596, 18_597, 18_598, 18_599, 18_600, 18_601, 18_602, 18_603, 18_604, 18_605, 18_606, 18_607,
        18_609, 18_611, 18_612, 18_613, 18_614, 18_615, 18_616, 18_617, 18_618, 18_619, 18_620, 18_621, 18_622,
        18_623, 18_624, 18_625, 18_626, 18_627, 18_628, 21_132, 21_133, 21_135, 21_136, 21_137, 21_138, 21_139,
        22_267, 22_268)
    struct DeepBreath
    {
        void on(ref SpellContext s, const ref EffectDamage e)
        {
            if (e.target.isPlayer && e.value > 0)
                s.signalDungeon(e.target, breathHit);
        }
    }
}
