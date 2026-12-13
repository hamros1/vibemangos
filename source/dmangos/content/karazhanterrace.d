/// Karazhan's Master's Terrace: Nightbane, called by the Blackened Urn.
///
/// Facts from CMaNGOS-tbc's `boss_nightbane`, checked against OregonCore's, and 2.4.3's Spell.dbc (each spell below
/// is there, and in 3.3.5a's); the skeletons from 2.x guides (warcraft.wiki.gg's "Nightbane (tactics)").
/// - The urn's event (10591) wakes him: the player who burned it sees an ancient being awaken; he flies about the
///   terrace (OregonCore's path) and lands, and two seconds later fights all he finds.
/// - On the ground: Cleave on his victim, Smoldering Breath before him, Tail Sweep behind, Charred Earth under one at
///   random, Bellowing Roar.
/// - At 75%, 50% and 25% he rises (none of his threat kept, out of reach of death): three seconds up, Rain of Bones
///   on one at random, which calls five Restless Skeletons there; Distracting Ash on players, Smoking Blast on the
///   most hated, Fireball Barrage at all while any stand 60 yards off. He lands 45 to 55 seconds later, or when the
///   skeletons are dead, saying so, to fight on the ground with none of his threat kept.
/// - A wipe sends him back to his perch, to be called again; his skeletons go.
///
/// Approximations: he goes straight up to the air point (CMaNGOS's) and down to the nearer of the two landing points,
/// rather than circling; Charred Earth (30209's target-finding is in neither 3.3.5a's client nor needed) is cast at
/// a random player; the skeletons are placed about that player rather than by 30170, which no spell triggers.
module dmangos.content.karazhanterrace;

import core.time : Duration;
import dmangos.scripting;

enum : uint
{
    nightbane = 17225, restlessSkeleton = 17261,
    summonNightbaneEvent = 10591,
}

/// Where Nightbane flies when called (OregonCore's `IntroWay`): the last point is where he lands.
private immutable Location[8] introPath = [
    Location(-11053.37, -1794.48, 149), Location(-11141.07, -1841.40, 125), Location(-11187.28, -1890.23, 125),
    Location(-11189.20, -1931.25, 125), Location(-11153.76, -1948.93, 125), Location(-11128.73, -1929.75, 125),
    Location(-11140, -1915, 122), Location(-11163, -1903, 91.473)];
/// His air phase's point (CMaNGOS's `POINT_ID_AIR_PHASE`), and where he lands (the Nightbane Helper Targets below
/// 100 yards up, as the DB places them).
private immutable airPoint = Location(-11160.13, -1870.683, 97.73876);
private immutable Location[2] landings = [Location(-11118.50, -1883.92, 91.56), Location(-11167.00, -1916.78, 91.56)];
/// His perch, where he sleeps until called.
private immutable perch = Location(-11003.7, -1760.19, 140.253);

enum Tag awaken = tag!"karazhan.nightbane_awaken";

@creature("boss_nightbane")
struct Nightbane
{
    enum Phase : ubyte { ground, rising, air, landing }
    Phases!Phase phase;
    static immutable Ability[] abilities = [
        { label: "cleave", spell: 30131, aim: Aim.victim, first: span(4000, 8000), every: span(6000, 12_000),
          phases: inPhases(Phase.ground) },
        { label: "breath", spell: 30210, aim: Aim.victim, first: span(9000, 13_000), every: span(14_000, 20_000),
          phases: inPhases(Phase.ground) },
        { label: "sweep", spell: 25653, aim: Aim.self, first: span(12_000, 15_000), every: span(14_000, 20_000),
          phases: inPhases(Phase.ground) },
        { label: "charredEarth", spell: 30129, aim: Aim.randomPlayer, first: span(10_000, 15_000),
          every: span(25_000, 35_000), phases: inPhases(Phase.ground) },
        { label: "roar", spell: 36922, aim: Aim.self, first: span(55_000, 60_000), every: span(38_000, 48_000),
          phases: inPhases(Phase.ground) },
        { label: "rainOfBones", spell: 37098, aim: Aim.randomPlayer, first: span(3000), say: 20021,
          phases: inPhases(Phase.air) }, // "%s takes a deep breath."
        { label: "ash", spell: 30130, aim: Aim.randomPlayer, first: span(10_000, 12_000), every: span(7000, 13_000),
          phases: inPhases(Phase.air) },
        { label: "smokingBlast", spell: 37057, aim: Aim.topThreat, first: span(10_000, 12_000),
          every: span(1000, 3000), phases: inPhases(Phase.air) },
        { label: "barrage", spell: 30282, aim: Aim.self, first: span(10_000), every: span(3000, 6000),
          when: check("farAway"), phases: inPhases(Phase.air) },
    ];
    Abilities!abilities casts;
    // own timers: his flight from the urn, and his landing (by time, or when his skeletons are dead).
    enum Step : ubyte { fight, land }
    Schedule!Step steps;

    enum : uint { pointLanded = 20, pointAir, pointGround }
    ubyte flights;    /// his flights this fight
    ubyte pathPoint;  /// where he is in his flight from the urn
    bool called;      /// woken by the urn
    @transient EntityRef[] skeletons;

    /// Any player 60 yards off or more (CMaNGOS's Fireball Barrage at the farthest).
    bool farAway(ref CreatureContext me)
    {
        const far = me.selectTarget(Pick.farthest, PickFilter.player);
        return far && me.distanceTo(far) >= 60;
    }

    void on(ref CreatureContext me, const ref Reset e)
    {
        flights = 0;
        steps.clear();
        rest(me);
    }

    /// Asleep on his perch, out of reach until called.
    private void rest(ref CreatureContext me)
    {
        called = false;
        me.unitFlags(UnitFlag.uninteractible | UnitFlag.immuneToPlayer);
        me.flying(on: false);
        me.deathPrevention(on: false);
        me.melee(on: true);
        me.combatMovement(on: true);
    }

    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id != awaken || called || me.inCombat)
            return;
        called = true;
        pathPoint = 0;
        me.standState(StandState.stand);
        me.flying(on: true);
        me.moveNow(introPath[0], 0, run: true);
    }

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        me.sayText(13649); // "What fools! I shall bring a quick end to your suffering!"
    }

    void on(ref CreatureContext me, const ref MovementDone e)
    {
        if (e.point < introPath.length && called && !me.inCombat)
        {
            if (++pathPoint < introPath.length)
                return me.moveNow(introPath[pathPoint], pathPoint, run: true);
            touchDown(me);
            steps.after(Step.fight, 2.seconds);
        }
        else if (e.point == pointAir && phase.now == Phase.rising)
        {
            phase.go(this, me, Phase.air);
            steps.after(Step.land, (45_000 + me.random(10_001)).msecs);
        }
        else if (e.point == pointGround && phase.now == Phase.landing)
        {
            touchDown(me);
            phase.go(this, me, Phase.ground);
            me.melee(on: true);
            me.combatMovement(on: true);
            me.deathPrevention(on: false);
            me.resetThreat();
            if (const near = me.selectTarget(Pick.nearest))
                me.attack(near);
        }
    }

    private void touchDown(ref CreatureContext me)
    {
        me.emote(293); // EMOTE_ONESHOT_LAND
        me.flying(on: false);
    }

    void on(ref CreatureContext me, const ref Damaged e)
    {
        if (phase.now != Phase.ground || flights >= 3 || !e.crossed(cast(ubyte) (75 - 25 * flights)))
            return;
        ++flights;
        me.sayText(20023); // "Miserable vermin. I shall exterminate you from the air!"
        me.emote(254);     // EMOTE_ONESHOT_LIFTOFF
        me.interrupt();
        phase.go(this, me, Phase.rising);
        me.melee(on: false);
        me.combatMovement(on: false);
        me.deathPrevention(on: true);
        me.resetThreat();
        me.flying(on: true);
        me.moveNow(airPoint, pointAir, run: false);
    }

    void on(ref CreatureContext me, const ref CreatureCastFinished e)
    {
        if (e.spell != 37098) // Rain of Bones: five skeletons where it falls
            return;
        Location at;
        if (!me.locationOf(e.target, at))
            return;
        foreach (i; 0 .. 5)
        {
            const angle = i * 1.2566f; // (a fifth of the circle each)
            import std.math : cos, sin;

            const place = Location(at.x + 4 * cos(angle), at.y + 4 * sin(angle), at.z, angle);
            if (const skeleton = me.summon(restlessSkeleton, place, 0, e.target))
                skeletons ~= skeleton;
        }
    }

    void on(ref CreatureContext me, const ref SummonedDied e)
    {
        import std.algorithm : remove;

        foreach (i, s; skeletons)
            if (s == e.summoned)
            {
                skeletons = skeletons.remove(i);
                break;
            }
        if (skeletons.length == 0 && phase.now == Phase.air)
            steps.after(Step.land, 1.seconds);
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.fight:
            me.unitFlags(UnitFlag.uninteractible | UnitFlag.immuneToPlayer, set: false);
            me.zoneCombat();
            if (const near = me.selectTarget(Pick.nearest))
                me.attack(near);
            break;
        case Step.land:
            if (phase.now != Phase.air)
                return;
            if (me.hasAura(me.self, 37098)) // (not while his Rain of Bones falls)
            {
                steps.after(Step.land, 1.seconds);
                return;
            }
            me.sayText(me.random(2) ? 13676 : 13677); // "Enough! I shall land...", "Insects! Let me show you..."
            phase.go(this, me, Phase.landing);
            const here = me.location;
            const nearer = distance(here, landings[0]) <= distance(here, landings[1]) ? landings[0] : landings[1];
            me.moveNow(nearer, pointGround, run: false);
            break;
        }
    }

    private static float distance(Location a, Location b)
    {
        import std.math : sqrt;

        return sqrt((a.x - b.x) ^^ 2 + (a.y - b.y) ^^ 2 + (a.z - b.z) ^^ 2);
    }

    void on(ref CreatureContext me, const ref Evaded e)
    {
        foreach (s; skeletons)
            me.despawn(s);
        skeletons = null;
        steps.clear();
        me.teleport(perch);
        rest(me);
    }

    void on(ref CreatureContext me, const ref Died e)
    {
        foreach (s; skeletons)
            me.despawn(s);
        skeletons = null;
    }
}

/// The Blackened Urn burned (event 10591): Nightbane wakes, when he is neither fought nor dead; the one who burned
/// it says so.
@scriptedEvent("event_spell_summon_nightbane")
struct SummonNightbane
{
    void on(ref EventContext it, const ref EventStarted e)
    {
        const state = cast(EncounterState) it.askDungeon(nightbane);
        if (state == EncounterState.inProgress || state == EncounterState.done)
            return;
        Location at;
        if (!it.locationOf(e.source, at))
            return;
        if (const him = it.creatureNear(nightbane, at, 300))
        {
            it.say(e.source, -1532125); // "An ancient being awakens in the distance..." (an emote)
            it.signal(him, awaken);
        }
    }
}
