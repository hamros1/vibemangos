/**
 * The framework tested on its own, with a fake host: registration, dispatch, schedules, stale
 * handles, persistence, compile-time checks, and dispatch that allocates nothing.
 */
module dmangos.scripting.testscripts;

version (unittest):

import dmangos.scripting;
import dmangos.scripting.registry : problemsOf, ScriptHandle, ScriptKind, ScriptRuntime;
import dmangos.scripting.rulebook : RuleBook;

/// A creature that counts what happens to it.
@creature("npc_counter", "npc_counter_alias")
struct Counter
{
    enum Step : ubyte { pulse, shout }
    Schedule!Step steps;
    uint fights, hits, pulses;
    ubyte lastAfter;
    EntityRef enemy;

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        ++fights;
        enemy = e.enemy;
        steps.every(Step.pulse, 1.seconds);
    }

    void on(ref CreatureContext me, const ref Damaged e)
    {
        ++hits;
        lastAfter = e.after;
        if (e.crossed(50))
            me.castSpell(12_345);
    }

    void on(ref CreatureContext me, Step step)
    {
        if (step == Step.pulse)
            ++pulses;
    }
}

/// A dungeon that remembers who died.
@instance("instance_counter")
struct Dungeon
{
    uint deaths;

    void on(ref InstanceContext copy, const ref CreatureDied e)
    {
        ++deaths;
    }
}

/// Not a script of this kind: `Damaged` is a creature's event.
struct Wrong
{
    void on(ref InstanceContext copy, const ref Damaged e)
    {
    }
}

/// A creature with declared abilities (dmangos.scripting.abilities).
@creature("npc_ability_user")
struct AbilityUser
{
    static immutable Ability[] abilities = [
        { label: "strike", spell: 100, heroicSpell: 101, first: span(1000), every: span(3000), heroicEvery: span(2000) },
        { label: "stomp", spell: 200, aim: Aim.self, first: span(500), every: span(5000), when: enemiesWithin(10) },
        { label: "gated", spell: 300, aim: Aim.self, first: span(0), when: check("open") },
    ];
    Abilities!abilities casts;
    bool gateOpen;
    bool open(ref CreatureContext me) { return gateOpen; }
    void on(ref CreatureContext me, const ref Damaged e) { gateOpen = true; }
}

/// A creature with phases (dmangos.scripting.phases) and an ability of one of them.
@creature("npc_phase_user")
struct PhaseUser
{
    enum Phase : ubyte { ground, air }
    static immutable Move!Phase[] moves = [
        { from: Phase.ground, to: Phase.air, when: enemiesWithin(10) },
        { from: Phase.air, to: Phase.ground, after: 2000 },
    ];
    static immutable Ability[] abilities = [
        { label: "bite", spell: 400, phases: inPhases(Phase.ground), first: span(500), every: span(1000) },
    ];
    Phases!(Phase, moves) phase;
    Abilities!abilities casts;
    uint airEntered, airLeft, groundEntered;
    void on(ref CreatureContext me, Entered!(Phase.air) e) { ++airEntered; }
    void on(ref CreatureContext me, Left!(Phase.air) e) { ++airLeft; }
    void on(ref CreatureContext me, Entered!(Phase.ground) e) { ++groundEntered; }
}

/// A creature that watches an area and plays a sequence.
@creature("npc_watcher")
struct AreaUser
{
    static immutable Area[] areas = [around("near", 10), around("hello", 30, once: true)];
    Watched!areas watched;
    static immutable Beat[] scene = [
        { at: 0, say: -1 }, { at: 1000, say: -2, by: 55 }, { at: 1000, call: "done" }, { at: 3000, say: -3 },
    ];
    Sequence!(scene, "scene") play;
    uint arrived, departed, hellos, finished;
    void on(ref CreatureContext me, Arrived!"near" e) { ++arrived; }
    void on(ref CreatureContext me, Departed!"near" e) { ++departed; }
    void on(ref CreatureContext me, Arrived!"hello" e) { ++hellos; play.start(); }
    void done(ref CreatureContext me) { ++finished; }
}

/// A schedule whose steps nobody handles.
struct Unhandled
{
    enum Step { a }
    Schedule!Step steps;
}

final class FakeCreature : CreatureHost
{
    uint[] casts;
    EntityRef hostSelf() { return EntityRef(0xF130_0000_0100_0001); }
    EntityRef hostVictim() { return EntityRef(7); }
    EntityRef hostVehicleOf(EntityRef) { return EntityRef.init; }
    EntityRef hostPassengerIn(EntityRef, ubyte) { return EntityRef.init; }
    ActionResult hostRefillVehicleAccessories(EntityRef) { return ActionResult.notHere; }
    ActionResult hostMoveVehicleAccessory(EntityRef, ubyte, ubyte) { return ActionResult.notHere; }
    ActionResult hostBoardVehicle(EntityRef, int) { return ActionResult.notHere; }
    ActionResult hostLeaveVehicle(EntityRef) { return ActionResult.notHere; }
    void hostTemplateLetter(EntityRef, uint, uint) {}
    ubyte hostRaceOfPlayer(EntityRef) { return 0; }
    bool hostInWater() { return false; }
    ActionResult hostSetOwnHealth(uint) { return ActionResult.notHere; }
    uint hostOwnMaxHealth() { return 100; }
    void hostSuppressBodyLoot() {}
    uint hostHealthPercent() { return 100; }
    bool fighting;
    bool hostInCombat() { return fighting; }
    bool heroicCopy; /// `hostHeroic`
    uint enemiesPassing; /// `hostEnemiesMeeting`'s answer
    bool hostHeroic() { return heroicCopy; }
    bool hostUnitTest(EntityRef who, uint variable, uint op, int value) { return true; }
    uint hostEnemiesMeeting(uint variable, uint op, int value) { return enemiesPassing; }
    Location hostLocation() { return Location.init; }
    uint hostHealthPercentOf(EntityRef) { return uint.max; }
    uint hostHealthOf(EntityRef) { return 0; }
    bool hostInMeleeReach(EntityRef) { return false; }
    ActionResult castAnswer = ActionResult.ok; /// what `hostCast` answers
    ActionResult hostCast(uint spell, EntityRef, bool)
    {
        if (castAnswer == ActionResult.ok)
            casts ~= spell;
        return castAnswer;
    }
    int[] said; /// `hostSay`'s and `hostSayOther`'s lines
    ActionResult hostSay(int line, EntityRef) { said ~= line; return ActionResult.ok; }
    void hostEquip(uint, uint, uint) {}
    void hostRestoreEquipment() {}
    void hostStandState(StandState) {}
    void hostCombatMovement(bool) {}
    void hostRangedMode(bool, float) {}
    void hostMeleeSchool(uint) {}
    ActionResult hostInterruptOther(EntityRef) { return ActionResult.ok; }
    void hostFaceAngle(float) {}
    void hostHoldFacing(bool) {}
    void hostSchoolImmunity(uint, bool) {}
    void hostTauntImmunity(bool) {}
    void hostMelee(bool) {}
    EntityRef hostSummon(uint, Location, uint, EntityRef) { return EntityRef.init; }
    void hostDespawn(uint) {}
    ActionResult hostSignal(EntityRef, uint, int) { return ActionResult.notHere; }
    void hostSignalDungeon(uint, int) {}
    void hostLog(string) {}
    Location[] moves;
    bool walking;
    float distance = 5;
    string[] quests;
    void hostMoveTo(Location at, uint, bool) { moves ~= at; walking = true; }
    bool hostMoving() { return walking; }
    bool hostWaypoint(size_t i, out Waypoint w) { if (i >= 3) return false; w = Waypoint(Location(i, 0, 0), i == 1 ? 2000 : 0); return true; }
    size_t hostWaypointCount() { return 3; }
    float hostDistanceTo(EntityRef) { return distance; }
    bool hostAlive(EntityRef) { return true; }
    void hostQuestEvent(EntityRef, uint quest) { quests ~= "event"; }
    void hostFailQuest(EntityRef, uint quest) { quests ~= "failed"; }
    void hostNpcFlags(uint) {}
    void hostRestoreNpcFlags() {}
    void hostGossipMenu(EntityRef, uint) {}
    void hostCloseGossip(EntityRef) {}
    uint hostRandom(uint) { return 0; }
    EntityRef hostRandomTarget() { return EntityRef.init; }
    ActionResult hostSayBroadcast(EntityRef, uint, EntityRef) { return ActionResult.ok; }
    void hostEmote(uint) {}
    uint nearbyEntry; /// the one entry `hostCreatureNearby` finds
    EntityRef hostCreatureNearby(uint entry, float) { return entry == nearbyEntry ? EntityRef(99) : EntityRef.init; }
    ActionResult hostDespawnOther(EntityRef, uint) { return ActionResult.ok; }
    QuestProgress hostQuestStatus(EntityRef, uint) { return QuestProgress.none; }
    void hostSendGossip(EntityRef, uint, const(MenuOption)[], bool) {}

    uint faction;
    void hostSetFaction(uint f) { faction = f; }
    void hostUnitFlags(uint, bool) {}
    void hostReactState(Reaction) {}
    void hostDeathPrevention(bool) {}
    void hostEvade() {}
    ActionResult hostAttackBy(EntityRef, EntityRef) { return ActionResult.ok; }
    ActionResult hostMoveOther(EntityRef, Location, uint, bool) { return ActionResult.ok; }
    void hostFace(EntityRef) {}
    void hostSheath(Sheath) {}
    void hostMount(uint) {}
    void hostAttackTimePercent(uint) {}
    int hostPowerOf(EntityRef, ubyte) { return -1; }
    int hostMaxPowerOf(EntityRef, ubyte) { return -1; }
    ActionResult hostSetPowerOf(EntityRef, ubyte, int) { return ActionResult.notHere; }
    void hostDie() {}
    void hostDieBeaten() {}
    bool hostChangeEntry(uint) { return true; }
    EntityRef hostObjectNearby(uint, float) { return EntityRef.init; }
    uint hostRespawnObjectsNear(uint, float, uint) { return 0; }
    ActionResult hostUseObject(EntityRef) { return ActionResult.ok; }
    ActionResult hostRemoveAura(EntityRef, uint) { return ActionResult.ok; }
    ActionResult hostRemoveOwnAura(EntityRef, uint) { return ActionResult.ok; }
    bool hostHasAuraType(EntityRef, uint, uint) { return false; }
    bool hostHasAura(EntityRef, uint) { return false; }
    uint hostAuraStacks(EntityRef, uint) { return 0; }
    ActionResult hostSayOther(EntityRef, int line, EntityRef) { said ~= line; return ActionResult.ok; }
    void hostMovementScript(uint) {}
    void hostRelay(int, EntityRef) {}
    // Dungeon scripts:
    EntityRef hostPlayerNearby(float) { return EntityRef.init; }
    void hostKillCredit(EntityRef, uint) {}
    ActionResult hostFactionOf(EntityRef, uint) { return ActionResult.ok; }
    ActionResult hostUnitFlagsOf(EntityRef, uint, bool) { return ActionResult.ok; }
    ActionResult hostStandStateOf(EntityRef, StandState) { return ActionResult.ok; }
    ActionResult hostWalkPathOf(EntityRef, uint, bool) { return ActionResult.ok; }
    ActionResult hostFollowOf(EntityRef, EntityRef, float, float) { return ActionResult.ok; }
    size_t hostPlayersNearby(float, EntityRef[]) { return 0; }
    void hostWalkTablePath(uint, bool) {}
    void hostWalkScriptPath(uint, bool) {}
    void hostWander(float) {}
    ActionResult hostYellToZone(EntityRef, uint) { return ActionResult.ok; }
    uint hostAreaId() { return 0; }
    ActionResult hostWalkPathFrom(EntityRef, uint, uint, bool) { return ActionResult.ok; }
    ActionResult hostPausePathOf(EntityRef, bool) { return ActionResult.ok; }
    void hostFollow(EntityRef, float, float) {}
    ActionResult hostCastAs(EntityRef, uint, EntityRef, bool) { return ActionResult.ok; }
    ActionResult hostObjectUsable(EntityRef, bool) { return ActionResult.ok; }
    uint hostEntryOf(EntityRef) { return 0; }
    void hostGroupQuestEvent(EntityRef, uint quest) { quests ~= "event"; }
    bool hostGroupNear(EntityRef, float) { return false; }
    EntityRef hostOwnerOfUnit(EntityRef) { return EntityRef.init; }
    Location[ulong] where; /// players' places, for `hostPlayersNear` and `hostLocationOf`
    bool hostSpellDestination(uint, out Location) { return false; }
    bool hostLocationOf(EntityRef who, out Location at)
    {
        if (auto p = who.guid in where) { at = *p; return true; }
        return false;
    }
    void hostEmoteState(uint) {}
    void hostPlaySound(uint, bool) {}
    void hostNoThreat(bool) {}
    void hostScriptedCharm(bool) {}
    size_t hostCreaturesNearby(uint, float, EntityRef[]) { return 0; }
    EntityRef hostOwner() { return EntityRef.init; }
    uint hostItemCount(EntityRef, uint) { return 0; }
    uint hostGiveItem(EntityRef, uint, uint) { return 0; }
    uint hostTakeItem(EntityRef, uint, uint) { return 0; }

    int hostAskDungeon(uint) { return 0; }
    EntityRef hostSelectTarget(Pick, uint, uint) { return EntityRef.init; }
    size_t hostThreatList(EntityRef[]) { return 0; }
    ActionResult hostModifyThreat(EntityRef, int) { return ActionResult.ok; }
    size_t hostPlayersNear(float range, EntityRef[] into)
    {
        size_t n;
        foreach (guid, at; where)
            if (at.distanceSq(Location.init) <= range * range && n < into.length)
                into[n++] = EntityRef(guid);
        return n;
    }
    void hostTeleport(Location) {}
    void hostZoneCombat() {}
    void hostHoldCombat(bool) {}
    bool hostCasting() { return false; }
    void hostInterrupt() {}
    void hostFlying(bool) {}
    void hostDisplay(uint) {}
    void hostArmor(uint) {}
    void hostFixate(EntityRef) {}
    ActionResult hostAddThreatOf(EntityRef, EntityRef, float) { return ActionResult.notHere; }
    ActionResult hostCastCustomBy(EntityRef, uint, EntityRef, int[3], ubyte) { return ActionResult.notHere; }
    void hostSetHealthPercent(EntityRef, uint) {}
    void hostRooted(bool) {}
    void hostAddThreat(EntityRef, float) {}
    void hostMoveNow(Location, uint, bool) {}
    void hostPauseSpellList(bool) {}
    void hostSpellList(uint) {}
    ubyte hostClassOf(EntityRef) { return 0; }

    ActionResult hostTeleportPlayer(EntityRef, Location) { return ActionResult.ok; }
    ActionResult hostMovementScriptOf(EntityRef, uint) { return ActionResult.ok; }
    float hostThreatOf(EntityRef) { return 0; }

    uint hostLevelOf(EntityRef) { return 0; }
    uint hostSkillOf(EntityRef, uint) { return 0; }
    bool hostKnowsSpell(EntityRef, uint) { return false; }
    Standing hostStandingOf(EntityRef, uint) { return Standing.neutral; }
    bool hostWearsItemNeeding(EntityRef, uint) { return false; }
    bool hostTakeMoney(EntityRef, uint) { return false; }
    void hostUnlearnSpell(EntityRef, uint) {}
    void hostOpenWindow(EntityRef, NpcWindow) {}
    void hostZoneUnderAttack(EntityRef) {}
    void hostWalkPath(uint pathId, bool run) {}
    ActionResult hostSendHome(EntityRef) { return ActionResult.ok; }
    ActionResult hostSendAiEvent(EntityRef, uint) { return ActionResult.ok; }
    bool hostObjectActive(EntityRef) { return false; }
    void hostPlaceObject(uint, Location, uint) {}
    ActionResult hostResetObject(EntityRef) { return ActionResult.ok; }
    void hostWarEffortHandIn(uint, uint) {}
    void hostWarEffortColossus(uint) {}
    void hostSunsReachHandIn(uint, uint) {}
    void hostLearnTitle(EntityRef, uint) {}
    void hostGroupKillCredit(EntityRef, uint) {}
    void hostGroupFailQuest(EntityRef, uint) {}
    ActionResult hostFaceAngleOf(EntityRef, float) { return ActionResult.ok; }
    bool hostTableWaypoint(uint, size_t, out Waypoint) { return false; }
    size_t hostTableWaypointCount(uint) { return 0; }
    void hostWalkTablePathFrom(uint, uint, bool) {}
    size_t hostObjectsNearby(uint, float, EntityRef[]) { return 0; }
    ActionResult hostUseUpObject(EntityRef) { return ActionResult.ok; }
    ActionResult hostEmoteOf(EntityRef, uint) { return ActionResult.ok; }
    ActionResult hostEvadeOf(EntityRef) { return ActionResult.ok; }
    bool hostGameEventActive(uint, bool) { return false; }
    ubyte hostGender() { return 0; }
    ActionResult hostWhisper(uint, EntityRef) { return ActionResult.ok; }
    void hostWintergraspKill(EntityRef) {}
    RuleBook hostRules() { return null; }
    EntityRef hostWoundedFriend(float, uint) { return EntityRef.init; }
    EntityRef hostNearestUnit(float, bool, bool) { return EntityRef.init; }
    void hostEvadeHome() {}
    uint hostTemplateNpcFlags() { return 0; }
    void hostCallForHelp(float) {}
    bool hostFlee() { return false; }
    void hostNoticePlayers(EntityRef) {}
    void hostPhasesOf(EntityRef, uint) {}
    void hostHealthRegeneration(bool) {}
    void hostCorpseSeconds(uint) {}
    void hostBossFrame(bool, ubyte) {}
}

unittest
{
    import dmangos.bytes : ByteReader, ByteWriter;

    alias self = dmangos.scripting.testscripts;
    auto runtime = ScriptRuntime.of!self();
    assert(runtime.serves(ScriptKind.creature, "npc_counter") && runtime.serves(ScriptKind.creature, "npc_counter_alias"));
    assert(runtime.serves(ScriptKind.instance, "instance_counter") && !runtime.serves(ScriptKind.creature, "instance_counter"));
    assert(!runtime.create(ScriptKind.creature, "nobody"), "no such script");

    // Compile-time checks: these would not build if registered.
    static assert(problemsOf!(Wrong, ScriptKind.instance).length > 0);
    static assert(problemsOf!(Unhandled, ScriptKind.creature).length > 0);
    static assert(problemsOf!(Counter, ScriptKind.creature).length == 0);

    auto host = new FakeCreature;
    auto me = CreatureContext(host);
    auto h = runtime.create(ScriptKind.creature, "npc_counter");
    assert(h && runtime.nameOf(h) == "npc_counter" && runtime.liveScripts == 1);
    assert(runtime.handles!EnteredCombat(h) && !runtime.handles!Died(h));

    runtime.raise(h, me, EnteredCombat(EntityRef(7)));
    runtime.raise(h, me, Damaged(EntityRef(7), 10, 60, 45));
    runtime.raise(h, me, Died()); // not handled: nothing
    assert(host.casts == [12_345] && runtime.busy(h));
    InstanceContext otherKind;
    runtime.tick(h, otherKind, 100_000); // a different kind cannot advance the creature's schedule
    foreach (_; 0 .. 25)
        runtime.tick(h, me, 100);
    // State, as the pool holds it: two pulses.
    ByteWriter w;
    runtime.save(h, w);
    Counter seen;
    import dmangos.scripting.state : loadScript;
    auto r = ByteReader(w.data);
    assert(loadScript(seen, r));
    assert(seen.fights == 1 && seen.hits == 1 && seen.pulses == 2 && seen.lastAfter == 45 && seen.enemy == EntityRef(7));

    // Another node (or a reload) builds the same state from the bytes.
    auto other = runtime.create(ScriptKind.creature, "npc_counter");
    auto r2 = ByteReader(w.data);
    assert(runtime.load(other, r2));
    runtime.tick(other, me, 1000);
    ByteWriter w2;
    runtime.save(other, w2);
    auto r3 = ByteReader(w2.data);
    assert(loadScript(seen, r3) && seen.pulses == 3, "its schedule went on where it was");

    // A dead entity's script goes; its handle (and any copy) is refused from then on.
    auto copy = h;
    runtime.destroy(h);
    assert(!h && runtime.liveScripts == 1);
    runtime.raise(copy, me, Damaged(EntityRef(7), 10, 40, 5));
    assert(host.casts == [12_345], "a stale handle does nothing");
    auto reused = runtime.create(ScriptKind.creature, "npc_counter");
    assert(reused.slot == copy.slot && reused.generation != copy.generation);
    runtime.raise(copy, me, EnteredCombat(EntityRef(9)));
    assert(!runtime.load(copy, r3), "nor loads");

    // Dungeon scripts: their own events and context.
    auto d = runtime.create(ScriptKind.instance, "instance_counter");
    assert(runtime.handles!CreatureDied(d) && !runtime.handles!ObjectLoaded(d));
}

/// Dispatch allocates nothing: a million events, ticks and checks.
unittest
{
    import core.memory : GC;

    alias self = dmangos.scripting.testscripts;
    auto runtime = ScriptRuntime.of!self();
    auto host = new FakeCreature;
    auto h = runtime.create(ScriptKind.creature, "npc_counter");
    auto me = CreatureContext(host);
    runtime.raise(h, me, EnteredCombat(EntityRef(7)));
    const before = GC.allocatedInCurrentThread;
    foreach (i; 0 .. 1_000_000)
    {
        runtime.raise(h, me, Damaged(EntityRef(7), 1, 90, 89));
        runtime.raise(h, me, Died());
        runtime.tick(h, me, 100);
        cast(void) runtime.busy(h);
    }
    assert(GC.allocatedInCurrentThread == before, "dispatch allocated");
}

/// A creature with a menu of its own, which leaves its fight to its database AI.
@creature("npc_greeter") @keepsDatabaseAi
struct Greeter
{
    void on(ref CreatureContext me, const ref GossipHello e) { me.consume(); }
}

/// Only a script that says so keeps its creature's database AI; a name nothing serves keeps nothing.
unittest
{
    alias self = dmangos.scripting.testscripts;
    auto runtime = ScriptRuntime.of!self();
    assert(runtime.keepsDatabaseAiOf("npc_greeter"));
    assert(!runtime.keepsDatabaseAiOf("npc_counter") && !runtime.keepsDatabaseAiOf("nobody"));
}

/// An escorted creature: walks its path with its player, waits where the path says, fails if left.
@creature("npc_escorted")
struct Escorted
{
    Escort escort;
    uint[] reachedPoints;

    void on(ref CreatureContext me, const ref QuestAccepted e)
    {
        escort.start(me, e.player, e.quest);
    }

    void on(ref CreatureContext me, const ref MovementDone e)
    {
        const point = escort.reached(me, e);
        if (point != uint.max)
            reachedPoints ~= point;
        if (point == 2)
            me.questEvent(escort.player, escort.quest);
    }
}

unittest
{
    import dmangos.bytes : ByteReader, ByteWriter;
    import dmangos.scripting.state : loadScript;

    alias self = dmangos.scripting.testscripts;
    auto runtime = ScriptRuntime.of!self();
    auto host = new FakeCreature;
    auto me = CreatureContext(host);
    auto h = runtime.create(ScriptKind.creature, "npc_escorted");
    Escorted state()
    {
        ByteWriter w;
        runtime.save(h, w);
        Escorted e;
        auto r = ByteReader(w.data);
        assert(loadScript(e, r));
        return e;
    }

    runtime.raise(h, me, QuestAccepted(EntityRef(7), 155));
    assert(host.moves.length == 1 && runtime.busy(h), "off to point 0");
    host.walking = false;
    runtime.raise(h, me, MovementDone(0));
    runtime.tick(h, me, 100); // no wait at 0: on to 1
    assert(host.moves.length == 2 && host.moves[1].x == 1);
    host.walking = false;
    runtime.raise(h, me, MovementDone(1));
    runtime.tick(h, me, 1500);
    assert(host.moves.length == 2, "waits two seconds at 1");
    runtime.tick(h, me, 600);
    assert(host.moves.length == 3);
    // Moved to another node without its movement: it is sent on again.
    host.walking = false;
    runtime.tick(h, me, 100);
    assert(host.moves.length == 4 && host.moves[3].x == 2);
    host.walking = false;
    runtime.raise(h, me, MovementDone(2));
    runtime.tick(h, me, 100);
    assert(state().reachedPoints == [0, 1, 2] && state().escort.finished && host.quests == ["event"]);
    assert(!runtime.busy(h), "done");

    // Another escort, left behind: it fails.
    auto h2 = runtime.create(ScriptKind.creature, "npc_escorted");
    runtime.raise(h2, me, QuestAccepted(EntityRef(7), 155));
    host.distance = 80;
    runtime.tick(h2, me, 100);
    assert(host.quests == ["event", "failed"] && !runtime.busy(h2));
}

unittest
{
    import dmangos.scripting.tunables : declaredTunables, setTunables;
    import std.conv : to;

    alias self = dmangos.scripting.testscripts;
    auto runtime = ScriptRuntime.of!self();
    import std.algorithm.searching : canFind;
    assert(declaredTunables.canFind!(f => f.key == "npc_ability_user.strike.every" && f.defaultValue == "3s"));
    assert(declaredTunables.canFind!(f => f.key == "npc_ability_user.strike.heroicEvery"));
    assert(!declaredTunables.canFind!(f => f.key == "npc_ability_user.stomp.heroicEvery"), "none given, none declared");

    auto host = new FakeCreature;
    auto me = CreatureContext(host);
    auto h = runtime.create(ScriptKind.creature, "npc_ability_user");
    assert(!runtime.busy(h), "out of combat its timers are still");
    host.fighting = true;
    runtime.tick(h, me, 100); // the timers start
    assert(runtime.busy(h));
    runtime.tick(h, me, 600);
    assert(host.casts == [], "stomp waits for an enemy within 10 yards; gated for its check");
    host.enemiesPassing = 1;
    runtime.tick(h, me, 400); // stomp's retry: 1000 ms in, strike due too
    assert(host.casts == [100, 200], host.casts.to!string);
    runtime.tick(h, me, 3000);
    assert(host.casts == [100, 200, 100]);

    // A refused cast is tried again soon, not after its interval.
    host.castAnswer = ActionResult.notHere;
    runtime.tick(h, me, 3000);
    host.castAnswer = ActionResult.ok;
    runtime.tick(h, me, 400);
    assert(host.casts == [100, 200, 100, 100, 200], host.casts.to!string); // stomp was refused too

    // Leaving combat stops them; heroic takes the heroic spell and interval; the database's numbers win.
    host.fighting = false;
    runtime.tick(h, me, 100);
    assert(!runtime.busy(h));
    setTunables(["npc_ability_user.strike.first": "200ms"]);
    scope (exit) setTunables(null);
    host.heroicCopy = true, host.fighting = true, host.casts = null, host.enemiesPassing = 0;
    runtime.tick(h, me, 100);
    runtime.tick(h, me, 200);
    assert(host.casts == [101], host.casts.to!string);
    runtime.tick(h, me, 2000);
    assert(host.casts == [101, 101]);

    // The check: the script's own function.
    runtime.raise(h, me, Damaged(EntityRef(7), 10, 60, 45));
    runtime.tick(h, me, 400);
    assert(host.casts == [101, 101, 300]);
    assert(runtime.inspect(h).canFind!(l => l.canFind("strike in")));
}

unittest
{
    import std.algorithm.searching : canFind;
    import std.conv : to;
    import dmangos.scripting.state : loadScript;
    import dmangos.bytes : ByteReader, ByteWriter;

    alias self = dmangos.scripting.testscripts;
    auto runtime = ScriptRuntime.of!self();
    auto host = new FakeCreature;
    auto me = CreatureContext(host);
    auto h = runtime.create(ScriptKind.creature, "npc_phase_user");
    PhaseUser seen()
    {
        ByteWriter w;
        runtime.save(h, w);
        PhaseUser state;
        auto r = ByteReader(w.data);
        assert(loadScript(state, r));
        return state;
    }

    host.fighting = true;
    runtime.tick(h, me, 100);
    runtime.tick(h, me, 500);
    assert(host.casts == [400] && seen.phase == PhaseUser.Phase.ground);
    host.enemiesPassing = 1; // an enemy within 10 yards: up it goes
    runtime.tick(h, me, 100);
    assert(seen.phase == PhaseUser.Phase.air && seen.airEntered == 1);
    host.enemiesPassing = 0;
    runtime.tick(h, me, 1500);
    assert(host.casts == [400], "bite stands still in the air");
    runtime.tick(h, me, 600); // two seconds in the air: down again
    assert(seen.phase == PhaseUser.Phase.ground && seen.airLeft == 1 && seen.groundEntered == 1);
    runtime.tick(h, me, 100); // bite starts again at its first
    runtime.tick(h, me, 500);
    assert(host.casts == [400, 400], host.casts.to!string);

    // A wipe in the air goes back to the ground through Left.
    host.enemiesPassing = 1;
    runtime.tick(h, me, 100);
    assert(seen.phase == PhaseUser.Phase.air && seen.airEntered == 2);
    host.fighting = false;
    runtime.tick(h, me, 100);
    assert(seen.phase == PhaseUser.Phase.ground && seen.airLeft == 2);
    runtime.tick(h, me, 100);
    assert(!runtime.busy(h));
    assert(runtime.inspect(h).canFind!(l => l.canFind("ground for")), runtime.inspect(h).to!string);
}

unittest
{
    import std.conv : to;
    import dmangos.scripting.state : loadScript;
    import dmangos.scripting.tunables : declaredTunables, setTunables;
    import dmangos.bytes : ByteReader, ByteWriter;
    import std.algorithm.searching : canFind;

    alias self = dmangos.scripting.testscripts;
    auto runtime = ScriptRuntime.of!self();
    assert(declaredTunables.canFind!(f => f.key == "npc_watcher.near.radius" && f.defaultValue == "10"));
    assert(declaredTunables.canFind!(f => f.key == "npc_watcher.scene.pace"));
    auto host = new FakeCreature;
    auto me = CreatureContext(host);
    auto h = runtime.create(ScriptKind.creature, "npc_watcher");
    AreaUser seen()
    {
        ByteWriter w;
        runtime.save(h, w);
        AreaUser state;
        auto r = ByteReader(w.data);
        assert(loadScript(state, r));
        return state;
    }
    assert(runtime.busy(h), "it watches out of combat");
    host.where[5] = Location(20, 0, 0); // in hello, not near
    runtime.tick(h, me, 500);
    assert(seen.hellos == 1 && seen.arrived == 0 && host.said == [-1], host.said.to!string);
    host.where[5] = Location(5, 0, 0); // near
    runtime.tick(h, me, 500);
    assert(seen.arrived == 1 && seen.hellos == 1, "hello is once");
    runtime.tick(h, me, 250); // not yet looked at again
    // The second beat's speaker is not about: skipped; the call is made.
    assert(host.said == [-1] && seen.finished == 1, host.said.to!string);
    host.where.remove(5); // gone (off the map, or dead)
    runtime.tick(h, me, 250);
    assert(seen.departed == 1);
    // At twice the pace, the last beat (1.5 s of the scene to go) comes 750 ms on.
    setTunables(["npc_watcher.scene.pace": "200"]);
    scope (exit) setTunables(null);
    runtime.tick(h, me, 700);
    assert(host.said == [-1]);
    runtime.tick(h, me, 100);
    assert(host.said == [-1, -3], host.said.to!string);
    assert(runtime.inspect(h).canFind!(l => l.canFind("near: 0 inside")), runtime.inspect(h).to!string);

    // The speaker found.
    setTunables(null);
    host.nearbyEntry = 55;
    host.said = null;
    auto h2 = runtime.create(ScriptKind.creature, "npc_watcher");
    host.where[6] = Location(1, 0, 0);
    runtime.tick(h2, me, 500);
    runtime.tick(h2, me, 1000);
    assert(host.said == [-1, -2], host.said.to!string);
}
