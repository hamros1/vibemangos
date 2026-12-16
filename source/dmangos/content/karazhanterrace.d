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
/// - Medivh's Journal read on the terrace (event 10951, "The Master's Terrace"): an image of Medivh comes, an image of
///   Arcanagos flies in; their words; Medivh's Fireball, the dragon's reflection of it and Medivh's Mana Shield; his
///   Evocation and Conflagration Blast; the dragon flees burning, Medivh leaves, and the quest is done for the reader
///   and his group near. (CMaNGOS-tbc's `karazhanScripts.cpp`, its places and pauses guesswork as it says; the script
///   texts -1532116 to -1532124. Should the reflection not reach Medivh, the scene goes on six seconds after his
///   Fireball.)
///
/// Approximations: he goes straight up to the air point (CMaNGOS's) and down to the nearer of the two landing points,
/// rather than circling; Charred Earth (30209's target-finding is in neither 3.3.5a's client nor needed) is cast at
/// a random player; the skeletons are placed about that player rather than by 30170, which no spell triggers.
module dmangos.content.karazhanterrace;

import core.time : Duration;
import dmangos.scripting;

enum : uint
{
    nightbane = 17_225, restlessSkeleton = 17_261,
    summonNightbaneEvent = 10_591,
}

/// Where Nightbane flies when called (OregonCore's `IntroWay`): the last point is where he lands.
private immutable Location[8] introPath = [
    Location(-11053.37, -1794.48, 149), Location(-11141.07, -1841.40, 125), Location(-11187.28, -1890.23, 125),
    Location(-11189.20, -1931.25, 125), Location(-11153.76, -1948.93, 125), Location(-11128.73, -1929.75, 125),
    Location(-11_140, -1915, 122), Location(-11_163, -1903, 91.473)];
/// His air phase's point (CMaNGOS's `POINT_ID_AIR_PHASE`), and where he lands (the Nightbane Helper Targets below
/// 100 yards up, as the DB places them).
private immutable airPoint = Location(-11160.13, -1870.683, 97.73876);
private immutable Location[2] landings = [Location(-11118.50, -1883.92, 91.56), Location(-11167.00, -1916.78, 91.56)];
/// His perch, where he sleeps until called.
private immutable perch = Location(-11003.7, -1760.19, 140.253);

enum Tag awaken = tag!"karazhan.nightbane_awaken";
enum Tag journalRead = tag!"karazhan.journal_read"; /// Medivh's image come: its reader (to the image)

private enum uint medivhImage = 17_651, arcanagosImage = 17_652, mastersTerrace = 9645;
/// Where Medivh's image comes and leaves by; where Arcanagos's comes from, hovers and flees (CMaNGOS-tbc's guesses).
private immutable medivhAt = Location(-11_153.18, -1889.65, 91.47, 2.07),
    medivhExit = Location(-11_121.81, -1881.24, 91.47);
private immutable arcanagosFrom = Location(-11_242.66, -1778.55, 125.35, 0),
    arcanagosAt = Location(-11_170.28, -1865.09,
    125.35), arcanagosFlees = Location(-11_003.70, -1760.18, 180.25);

@creature("boss_nightbane")
struct Nightbane
{
    enum Phase : ubyte { ground, rising, air, landing }
    Phases!Phase phase;
    static immutable Ability[] abilities = [
        { label: "cleave", spell: 30_131, aim: Aim.victim, first: span(4000, 8000), every: span(6000, 12_000),
          phases: inPhases(Phase.ground) },
        { label: "breath", spell: 30_210, aim: Aim.victim, first: span(9000, 13_000), every: span(14_000, 20_000),
          phases: inPhases(Phase.ground) },
        { label: "sweep", spell: 25_653, aim: Aim.self, first: span(12_000, 15_000), every: span(14_000, 20_000),
          phases: inPhases(Phase.ground) },
        { label: "charredEarth", spell: 30_129, aim: Aim.randomPlayer, first: span(10_000, 15_000),
          every: span(25_000, 35_000), phases: inPhases(Phase.ground) },
        { label: "roar", spell: 36_922, aim: Aim.self, first: span(55_000, 60_000), every: span(38_000, 48_000),
          phases: inPhases(Phase.ground) },
        { label: "rainOfBones", spell: 37_098, aim: Aim.randomPlayer, first: span(3000), say: 20_021,
          phases: inPhases(Phase.air) }, // "%s takes a deep breath."
        { label: "ash", spell: 30_130, aim: Aim.randomPlayer, first: span(10_000, 12_000), every: span(7000, 13_000),
          phases: inPhases(Phase.air) },
        { label: "smokingBlast", spell: 37_057, aim: Aim.topThreat, first: span(10_000, 12_000),
          every: span(1000, 3000), phases: inPhases(Phase.air) },
        { label: "barrage", spell: 30_282, aim: Aim.self, first: span(10_000), every: span(3000, 6000),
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
        me.teleport(perch); // (he came back to where the fight began)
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
        me.sayText(13_649); // "What fools! I shall bring a quick end to your suffering!"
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
        // (not `crossed`: a blow in the air may have taken him past it)
        if (phase.now != Phase.ground || flights >= 3 || !e.after || e.after > 75 - 25 * flights)
            return;
        ++flights;
        me.sayText(20_023); // "Miserable vermin. I shall exterminate you from the air!"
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
        if (e.spell != 37_098) // Rain of Bones: five skeletons where it falls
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
            if (me.hasAura(me.self, 37_098)) // (not while his Rain of Bones falls)
            {
                steps.after(Step.land, 1.seconds);
                return;
            }
            me.sayText(me.random(2) ? 13_676 : 13_677); // "Enough! I shall land...", "Insects! Let me show you..."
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
            it.say(e.source, -1_532_125); // "An ancient being awakens in the distance..." (an emote)
            it.signal(him, awaken);
        }
    }
}

/// Medivh's Journal read (event 10951): his image comes on the terrace, the reader's, once at a time.
@scriptedEvent("event_spell_medivh_journal")
struct MedivhJournal
{
    void on(ref EventContext it, const ref EventStarted e)
    {
        if (!e.source.isPlayer || it.creatureNear(medivhImage, medivhAt, 100))
            return;
        if (const image = it.summon(medivhImage, medivhAt, 180_000))
            it.signal(image, journalRead);
    }
}

/// The image of Medivh: Arcanagos called and their words; the duel; his leaving, and the reader's quest done.
@creature("npc_image_of_medivh")
struct ImageOfMedivh
{
    static immutable Beat[] parley = [
        { at: 10_000, say: -1_532_116 }, // "You've got my attention, dragon. You'll find I'm not as easily scared ..."
        { at: 16_000, say: -1_532_117, by: arcanagosImage }, // "Your dabbling in the arcane has gone too far, ..."
        // "You dare challenge me at my own dwelling? Your arrogance is astounding, ..."
        { at: 26_000, say: -1_532_118 },
        { at: 32_000, say: -1_532_119, by: arcanagosImage }, // "A dark power seeks to use you, Medivh! ..."
        { at: 40_000, say: -1_532_120 }, // "I do not know what you speak of, dragon... but I will not be bullied ..."
        { at: 47_000, say: -1_532_121, by: arcanagosImage, call: "fireball" }, // "You leave me no alternative. ..."
    ];
    static immutable Beat[] duel = [
        { at: 4000, say: -1_532_122, call: "evocation" }, // "%s begins to cast a spell of great power, ..."
        { at: 9000, call: "conflagration" },
        { at: 10_000, say: -1_532_123, by: arcanagosImage }, // "What have you done, wizard? This cannot be! ..."
        { at: 20_000, say: -1_532_124 }, // "He should not have angered me. I must go... recover my strength now..."
    ];
    Sequence!(parley, "parley") talk;
    Sequence!(duel, "duel") fight;
    // own timers: the dragon sent to him a second after it came, the duel six seconds after his Fireball should the
    // reflection not come.
    enum Step : ubyte { dragonFlies, noReflection }
    Schedule!Step steps;
    EntityRef reader, dragon;
    bool dueling;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.reactState(Reaction.passive);
        dragon = me.summon(arcanagosImage, arcanagosFrom, 180_000);
        steps.after(Step.dragonFlies, 1.seconds);
    }

    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id == journalRead)
            reader = e.from;
    }

    void on(ref CreatureContext me, Step step)
    {
        if (step == Step.dragonFlies)
            me.moveCreature(dragon, arcanagosAt, 1, run: true);
        else
            beginDuel(me);
    }

    void on(ref CreatureContext me, const ref SummonedArrived e)
    {
        if (e.summoned != dragon)
            return;
        if (e.point == 1)
            talk.start();
        else if (e.point == 2) // fled: he goes, the quest done
        {
            me.despawn(dragon);
            me.despawn(10_000);
            me.moveTo(medivhExit, 3);
            if (reader)
                me.groupQuestEvent(reader, mastersTerrace);
        }
    }

    void on(ref CreatureContext me, const ref SpellHit e)
    {
        if (e.spell == 30_971) // Uber Fireball Reflect
            beginDuel(me);
    }

    void fireball(ref CreatureContext me)
    {
        me.castSpell(30_967, dragon); // Fireball
        steps.after(Step.noReflection, 6.seconds);
    }

    private void beginDuel(ref CreatureContext me)
    {
        if (dueling)
            return;
        dueling = true;
        steps.cancel(Step.noReflection);
        me.castSelf(30_973, triggered: true); // Mana Shield
        fight.start();
    }

    void evocation(ref CreatureContext me) { me.castSelf(30_972); } // Evocation

    void conflagration(ref CreatureContext me)
    {
        me.removeAura(me.self, 30_972);
        me.castSpell(30_977, dragon, triggered: true); // Conflagration Blast
        me.moveCreature(dragon, arcanagosFlees, 2, run: true);
    }
}

/// The image of Arcanagos: flying, fighting nobody; Medivh's Fireball reflected at him.
@creature("npc_image_arcanagos")
struct ImageOfArcanagos
{
    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.reactState(Reaction.passive);
        me.flying(on: true);
    }

    void on(ref CreatureContext me, const ref SpellHit e)
    {
        if (e.spell != 30_967) // Fireball
            return;
        me.castSpell(30_971, e.caster, triggered: true); // Uber Fireball Reflect
        me.castSelf(30_969, triggered: true); // Reflection
    }
}

unittest
{
    import dmangos.content.testing;

    alias self = dmangos.content.karazhanterrace;
    auto image = runCreature!self("npc_image_of_medivh", medivhImage);
    image.raise(Spawned());
    image.raise(Signal(playerRef, journalRead));
    assert(image.host.done("summon 17652"), "Arcanagos called");
    image.run(1000);
    assert(image.host.done("move 17652 1"), "and sent to him");
    const dragon = image.state!ImageOfMedivh.dragon;
    image.raise(SummonedArrived(dragon, 1));
    image.run(47_000);
    foreach (line; ["say -1532116", "say -1532118", "say -1532120", "cast 30967"])
        assert(image.host.done(line), line);
    image.run(6000);
    assert(image.host.done("cast 30973"), "no reflection: his Mana Shield all the same");
    image.run(9000);
    assert(image.host.done("say -1532122") && image.host.done("cast 30972") && image.host.done("cast 30977"));
    assert(image.host.done("move 17652 2"), "the dragon flees");
    image.raise(SummonedArrived(dragon, 2));
    assert(image.host.done("quest event 9645") && image.host.done("move 3"), "he goes, the quest done");
}
