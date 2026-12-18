/**
 * Dustwallow Marsh: Mor'okk's challenge ("Challenge to Mor'okk", 1173); Ogron's questioning of
 * Reethe, with Caldwell's ambush ("Questioning Reethe", 1273); Private Hendel's surrender ("The
 * Missing Diplomat", 1324) and Tervosh at Sentry Point (1265); and Stinky Ignatz's escape (1222,
 * 1270). From 2.4.3's world: Tethyr's attack on Theramore's cove, its marksmen and cannons, Major Mills's credit
 * and the fireworks at its death ("Take Down Tethyr!", 11198); the risen husks and spirits of Witch Hill and their
 * Restless Apparitions ("What's Haunting Witch Hill?", 11180); the lurking shark at Nat's landing ("Nat's Bargain",
 * 11209); Smolderwing's challenge at the Stonemaul banner; the guards' sparring in Theramore's yard.
 *
 * The 2.4.3 scripts' facts from CMaNGOS-tbc's `dustwallow_marsh.cpp` (points, timers, lines), the world DB (Tethyr's
 * path and Mills's relay 10161, the texts) and 2.4.3's Spell.dbc (each spell cast is there). Done differently: Mills
 * knows the event under way by Tethyr being there (CMaNGOS asks its continent's script); the Restless Apparition's
 * credit is given as the spell that calls it is cast. Not done: the marksmen's count shown in Theramore (no world
 * state id is known from the sources).
 */
module dmangos.content.dustwallow;

import dmangos.scripting;
import std.math : atan2, cos, sin, sqrt;

/**
 * Mor'okk: walks off to his challenge spot; there he fights the player who challenged him, and at
 * a third of his health he gives up (the quest's event) and runs. Beaten the other way, or left, the
 * challenge fails.
 */
@creature("npc_morokk")
struct Morokk
{
    enum uint questChallengeMorokk = 1173;
    enum : uint { factionHostile = 168, factionRunning = 35, factionSpawn = 29 }
    enum : int { sayChallenge = -1_000_499, sayScared = -1_000_500 }

    Escort escort = { despawnAfterMs: 1000 };
    bool success, challenged;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.setFaction(factionSpawn);
    }

    void on(ref CreatureContext me, const ref QuestAccepted e)
    {
        if (e.quest != questChallengeMorokk || escort.active)
            return;
        success = challenged = false;
        escort.start(me, e.player, e.quest, true);
    }

    void on(ref CreatureContext me, const ref MovementDone e)
    {
        if (escort.reached(me, e) != 0)
            return;
        escort.paused = true;
        if (me.alive(escort.player) && me.distanceTo(escort.player) <= 70)
        {
            challenged = true;
            me.say(sayChallenge, escort.player);
            me.unitFlags(UnitFlag.immuneToPlayer, set: false);
            me.reactState(Reaction.aggressive);
            me.setFaction(factionHostile);
            me.deathPrevention(on: true);
            me.attack(escort.player);
        }
        else
            escort.paused = false;
    }

    void on(ref CreatureContext me, const ref Damaged e)
    {
        if (!challenged || success || e.after > 30)
            return;
        success = true;
        me.groupQuestEvent(escort.player, questChallengeMorokk);
        me.setFaction(factionRunning);
        me.unitFlags(UnitFlag.immuneToPlayer);
        me.reactState(Reaction.passive);
        me.evade();
        me.deathPrevention(on: false);
        me.say(sayScared);
        escort.paused = false;
    }

    void on(ref CreatureContext me, const ref Reset e)
    {
        // Home from the fight without having given up: the challenge is lost.
        if (escort.active && challenged && !success)
            escort.fail(me);
    }

    void on(ref CreatureContext me, const ref Died e)
    {
        escort.fail(me);
    }
}

/**
 * Ogron: leads the player to Reethe and questions him; Caldwell, Hallan and two skirmishers come to
 * silence Reethe and turn on Ogron. Ogron alive after the fight, the questioning is done.
 */
@creature("npc_ogron")
struct Ogron
{
    enum uint questQuestioning = 1273;
    enum : uint { reethe = 4980, caldwell = 5046, hallan = 5045, skirmisher = 5044, spellFakeShot = 7105,
        factionFriendly = 35, factionTheramoreHostile = 151 }
    enum : int
    {
        sayStart = -1_000_452, saySpot = -1_000_453, sayRetWhat = -1_000_454, sayRetSwear = -1_000_455,
        sayReplyRet = -1_000_456,
        sayRetTaken = -1_000_457, sayTellFire = -1_000_458, sayRetNoCloser = -1_000_459, sayRetNoFire = -1_000_460,
        sayRetHear = -1_000_461, sayCalFound = -1_000_462, sayCalMercy = -1_000_463, sayHallGlad = -1_000_464,
        emoteRetArrow = -1_000_465, sayRetArrow = -1_000_466, sayCalCleanup = -1_000_467, sayNoDie = -1_000_468,
        saySurvive = -1_000_469, sayRetLucky = -1_000_470, sayThanks = -1_000_471,
    }
    enum Phase : ubyte { intro, guests, fight, complete }

    private static immutable spawnAt = Location(-3383.501953f, -3203.383301f, 36.149f);
    private static immutable meetAt = Location(-3371.414795f, -3212.179932f, 34.210f);

    enum Step : ubyte { talk }
    Schedule!Step steps;
    Escort escort = { despawnAfterMs: 1000 };
    Phase phase;
    ubyte counter, guestsAlive;
    EntityRef reetheRef;
    EntityRef[4] guests; // Caldwell, Hallan, two skirmishers

    void on(ref CreatureContext me, const ref QuestAccepted e)
    {
        if (e.quest != questQuestioning || escort.active)
            return;
        phase = Phase.intro;
        counter = guestsAlive = 0;
        escort.start(me, e.player, e.quest);
        me.setFaction(EscortFaction.neutralFriendPassive);
        me.unitFlags(UnitFlag.immuneToNpc, set: false);
        me.say(sayStart, e.player);
    }

    void on(ref CreatureContext me, const ref MovementDone e)
    {
        const point = escort.reached(me, e);
        if (point == uint.max)
            return;
        switch (point + 1)
        {
        case 10:
            me.say(saySpot);
            break;
        case 11:
            reetheRef = me.creatureNearby(reethe, 40);
            me.sayOther(reetheRef, sayRetWhat);
            break;
        case 12:
            escort.paused = true;
            steps.every(Step.talk, 5.seconds);
            break;
        default:
            break;
        }
    }

    void on(ref CreatureContext me, Step step)
    {
        if (me.inCombat || phase == Phase.fight)
            return;
        switch (counter)
        {
        case 0: me.sayOther(reetheRef, sayRetSwear); break;
        case 1: me.say(sayReplyRet); break;
        case 2: me.sayOther(reetheRef, sayRetTaken); break;
        case 3:
            me.say(sayTellFire);
            me.sayOther(reetheRef, sayRetNoCloser);
            break;
        case 4: me.sayOther(reetheRef, sayRetNoFire); break;
        case 5:
            me.sayOther(reetheRef, sayRetHear);
            foreach (i, entry; [caldwell, hallan, skirmisher, skirmisher])
            {
                guests[i] = me.summon(entry, spawnAt, 300_000);
                me.setFactionOf(guests[i], factionFriendly);
                me.moveCreature(guests[i], Location(meetAt.x + i, meetAt.y + (i & 1), meetAt.z), 0);
            }
            phase = Phase.guests;
            break;
        case 6: me.sayOther(guests[0], sayCalFound); break;
        case 7: me.sayOther(guests[0], sayCalMercy); break;
        case 8:
            me.sayOther(guests[1], sayHallGlad);
            me.castAs(guests[1], spellFakeShot, reetheRef);
            break;
        case 9:
            me.sayOther(reetheRef, emoteRetArrow);
            me.sayOther(reetheRef, sayRetArrow);
            break;
        case 10:
            me.sayOther(guests[0], sayCalCleanup);
            me.say(sayNoDie);
            break;
        case 11:
            foreach (guest; guests)
                if (guest && me.alive(guest))
                {
                    me.setFactionOf(guest, factionTheramoreHostile);
                    if (me.attack(guest, me.self) == ActionResult.ok)
                        ++guestsAlive;
                }
            phase = guestsAlive ? Phase.fight : Phase.complete;
            break;
        case 12:
            me.groupQuestEvent(escort.player, questQuestioning);
            me.say(saySurvive);
            break;
        case 13: me.sayOther(reetheRef, sayRetLucky); break;
        case 14:
            me.say(sayThanks);
            escort.run = true;
            escort.paused = false;
            steps.cancel(Step.talk);
            break;
        default:
            break;
        }
        if (phase != Phase.fight)
            ++counter;
    }

    void on(ref CreatureContext me, const ref SummonedDied e)
    {
        if (e.gone)
            return;
        if (phase == Phase.fight && guestsAlive && --guestsAlive == 0)
        {
            phase = Phase.complete;
            ++counter;
        }
    }

    void on(ref CreatureContext me, const ref Reset e)
    {
        if (phase == Phase.fight && escort.active)
        {
            phase = Phase.complete; // the fight is over and he stands
            ++counter;
        }
    }

    void on(ref CreatureContext me, const ref Died e)
    {
        escort.fail(me);
        steps.clear();
    }
}

/**
 * Private Hendel: the player on "The Missing Diplomat" fights him and his sentries; below a fifth of
 * his health he surrenders, the sentries flee, and Jaina Proudmoore comes with Archmage Tervosh and
 * Pained; Tervosh's teleport of Hendel is the quest's event.
 */
@creature("npc_private_hendel")
struct PrivateHendel
{
    enum uint questMissingDiplo16 = 1324, factionHostile = 168;
    enum : uint { sentry = 5184, jaina = 4968, tervosh = 4967, pained = 4965, spellTeleportVisual = 12_980,
        spellTeleport = 7079 }
    enum int emoteSurrender = -1_000_415;

    private static immutable uint[3] outroEntries = [tervosh, jaina, pained];
    private static immutable Location[3] outroAt = [Location(-2857.604492f, -3354.784912f, 35.369640f, 3.16604f),
        Location(-2858.120117f, -3358.469971f, 36.086300f, 3.16604f),
        Location(-2857.379883f, -3351.370117f, 34.178001f, 3.16604f)];
    private static immutable Location[3] outroTo = [Location(-2881.546631f, -3346.477539f, 34.143719f),
        Location(-2879.697998f, -3347.789063f, 34.772892f), Location(-2879.959961f, -3344.469971f, 34.670502f)];
    private static immutable sentryFlee = Location(-2917.56f, -3329.90f, 30.37f);

    enum Step : ubyte { teleport }
    Schedule!Step steps;
    EntityRef player;
    EntityRef[4] sentries; /// who fight for him
    bool surrendered;

    void on(ref CreatureContext me, const ref QuestAccepted e)
    {
        if (e.quest != questMissingDiplo16 || surrendered)
            return;
        player = e.player;
        me.setFaction(factionHostile);
        me.deathPrevention(on: true);
        me.attack(e.player);
        sentries[] = EntityRef.init;
        foreach (s; sentries[0 .. me.creaturesNearby(sentry, 40, sentries[])])
        {
            me.setFactionOf(s, factionHostile);
            me.attack(s, e.player);
        }
    }

    void on(ref CreatureContext me, const ref Damaged e)
    {
        if (surrendered || !player || e.after >= 20)
            return;
        surrendered = true;
        me.say(emoteSurrender);
        me.setFaction(0); // friendly again: the fight stops
        me.reactState(Reaction.passive);
        me.evade();
        foreach (s; sentries)
        {
            if (!s)
                continue;
            me.setFactionOf(s, 0);
            me.moveCreature(s, sentryFlee, 0, run: true);
            me.despawn(s, 4000);
        }
        foreach (i, entry; outroEntries)
        {
            const who = me.summon(entry, outroAt[i], 180_000);
            me.castAs(who, spellTeleportVisual, who);
            me.moveCreature(who, outroTo[i], 0);
        }
        steps.after(Step.teleport, 15.seconds);
    }

    void on(ref CreatureContext me, Step step)
    {
        // Tervosh sends him off.
        if (const t = me.creatureNearby(tervosh, 60))
            me.castAs(t, spellTeleport, me.self, triggered: true);
        if (me.questStatus(player, questMissingDiplo16) == QuestProgress.incomplete)
            me.groupQuestEvent(player, questMissingDiplo16);
        me.despawn(2000);
    }

    void on(ref CreatureContext me, const ref Reset e)
    {
        if (!surrendered)
        {
            me.setFaction(0);
            me.deathPrevention(on: false);
            player = EntityRef.init;
            foreach (ref s; sentries)
            {
                if (s)
                    me.setFactionOf(s, 0);
                s = EntityRef.init;
            }
        }
    }
}

/// Stinky Ignatz: led through the marsh to gather a Bogbean, then home.
@creature("npc_stinky_ignatz")
struct StinkyIgnatz
{
    enum uint questAlliance = 1222, questHorde = 1270, bogbeanPlant = 20_939, emoteStateUseStanding = 69;
    enum : int
    {
        sayBegin = -1_000_958, sayFirstStop = -1_000_959, saySecondStop = -1_001_141, sayThirdStop1 = -1_001_142,
        sayThirdStop2 = -1_001_143, sayThirdStop3 = -1_001_144, sayPlantGathered = -1_001_145, sayEnd = -1_000_962,
        sayEndEmote = -1_010_032, sayAggro1 = -1_000_960, sayAggro2 = -1_000_961, sayAggro3 = -1_001_146,
        sayAggro4 = -1_001_147,
    }

    Escort escort = { despawnAfterMs: 1000 };
    EntityRef plant;

    void on(ref CreatureContext me, const ref QuestAccepted e)
    {
        if ((e.quest != questAlliance && e.quest != questHorde) || escort.active)
            return;
        me.say(sayBegin);
        escort.start(me, e.player, e.quest);
        me.setFaction(EscortFaction.neutralNeutralPassive);
        me.standState(StandState.stand);
    }

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        static immutable int[4] lines = [sayAggro1, sayAggro2, sayAggro3, sayAggro4];
        const i = me.random(4);
        me.say(lines[i], i == 3 ? e.enemy : EntityRef.init);
    }

    void on(ref CreatureContext me, const ref MovementDone e)
    {
        const point = escort.reached(me, e);
        if (point == uint.max)
            return;
        switch (point + 1)
        {
        case 6: me.say(sayFirstStop); break;
        case 11: me.say(saySecondStop); break;
        case 25: me.say(sayThirdStop1); break;
        case 26:
            me.say(sayThirdStop2);
            plant = me.objectNearby(bogbeanPlant, 100);
            if (plant)
                me.face(plant);
            break;
        case 27: me.say(sayThirdStop3, escort.player); break;
        case 30: me.emoteState(emoteStateUseStanding); break;
        case 31:
            if (plant)
                me.useObject(plant);
            plant = EntityRef.init;
            me.emoteState(0);
            me.say(sayPlantGathered);
            break;
        case 40:
            me.groupQuestEvent(escort.player, escort.quest);
            me.say(sayEnd, escort.player);
            break;
        case 41: me.say(sayEndEmote); break;
        default: break;
        }
    }

    void on(ref CreatureContext me, const ref Died e)
    {
        escort.fail(me);
    }
}

/// Sentry Point: a player on "The Missing Diplomat" (part 14) finds Archmage Tervosh arriving there.
@areaTrigger("at_sentry_point")
struct AtSentryPoint
{
    enum uint questMissingDiplo14 = 1265, tervosh = 4967, spellTeleportVisual = 799;

    void on(ref AreaTriggerContext at, const ref TriggerEntered e)
    {
        const status = at.questStatus(e.player, questMissingDiplo14);
        if (status == QuestProgress.none || status == QuestProgress.complete || status == QuestProgress.rewarded)
            return;
        at.consume();
        if (at.creatureNear(tervosh, e.at, 100))
            return;
        if (const t = at.summon(tervosh, Location(-3476.51f, -4105.94f, 17.1f, 5.3816f), 60_000))
            at.castSpell(t, spellTeleportVisual, t);
    }
}

/// Tethyr's signals: the fireworks' celebration (its value the delay in ms); Tethyr slain (to Major Mills).
private enum Tag celebrate = tag!"dustwallow.celebrate", tethyrSlain = tag!"dustwallow.tethyr_slain";

/// Where the cove's cannons and fireworks part in two: those north of it are the northern battery.
private enum float coveMiddle = -4650;

/**
 * Tethyr: up from the sea on its path; at point 12 it may be struck, at 15 it fights the marksmen on the dock and the
 * cove's cannons are manned. It Water Bolts a marksman every two seconds; a cannon's blast draws it toward that
 * cannon, where it spouts (seven seconds). Every marksman slain, or its path at an end, it goes; slain, Major Mills
 * hears of it and the cove's fireworks go up.
 */
@creature("boss_tethyr")
struct Tethyr
{
    enum uint marksman = 23_900, cannon = 23_907, fireworkHelper = 24_025, coveCannon = 186_432, mills = 23_905;
    enum uint waterBolt = 42_574, spoutLeft = 42_581, spoutRight = 42_582, cannonBlast = 42_576;
    enum Mode : ubyte { intro, normal, moving, spouting }
    // own timers: its Water Bolt at a living marksman each two seconds (held while it moves or spouts), the spout's
    // seven seconds.
    enum Step : ubyte { bolt, spoutEnd }
    Schedule!Step steps;
    Mode mode;
    EntityRef[16] marksmen;
    bool northSpout;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.combatMovement(on: false);
        me.reactState(Reaction.passive);
        mode = Mode.intro;
    }

    void on(ref CreatureContext me, const ref WaypointReached e)
    {
        switch (e.point)
        {
        case 12: me.unitFlags(UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc, set: false); break;
        case 15:
            me.reactState(Reaction.aggressive);
            const n = me.creaturesNearby(marksman, 150, marksmen[]);
            foreach (m; marksmen[0 .. n])
            {
                me.attack(m, me.self);
                me.attack(m);
            }
            if (!n)
                return leave(me, 5000);
            cannons(me, usable: true);
            mode = Mode.normal;
            steps.after(Step.bolt, 2.seconds);
            break;
        case 22: leave(me, 10_000); break;
        default: break;
        }
    }

    void on(ref CreatureContext me, const ref KilledUnit e)
    {
        if (e.victim.entry != marksman)
            return;
        bool left;
        foreach (ref m; marksmen)
        {
            if (m == e.victim)
                m = EntityRef.init;
            left |= m && me.alive(m);
        }
        if (!left)
        {
            leave(me, 10_000);
            me.evade();
        }
    }

    void on(ref CreatureContext me, const ref SpellHit e)
    {
        if (e.spell != cannonBlast || e.caster.entry != cannon || mode == Mode.moving || mode == Mode.spouting)
            return;
        Location c;
        if (!me.locationOf(e.caster, c))
            return;
        // Toward the cannon, 30 yards short of it (the northern battery) or 25.
        northSpout = c.y > coveMiddle;
        const here = me.location, dx = here.x - c.x, dy = here.y - c.y, d = sqrt(dx * dx + dy * dy);
        const short_ = northSpout ? 30.0f : 25.0f, k = d > short_ ? short_ / d : 1;
        mode = Mode.moving;
        steps.cancel(Step.bolt);
        me.moveNow(Location(c.x + dx * k, c.y + dy * k, here.z), 1);
    }

    void on(ref CreatureContext me, const ref MovementDone e)
    {
        if (e.point != 1 || mode != Mode.moving)
            return;
        mode = Mode.spouting;
        me.interrupt();
        me.castSelf(northSpout ? spoutRight : spoutLeft);
        steps.after(Step.spoutEnd, 7.seconds);
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.spoutEnd:
            me.removeAura(me.self, spoutLeft);
            me.removeAura(me.self, spoutRight);
            mode = Mode.normal;
            steps.after(Step.bolt, 2.seconds);
            break;
        case Step.bolt:
            EntityRef[16] living;
            size_t n;
            foreach (m; marksmen)
                if (m && me.alive(m))
                    living[n++] = m;
            if (n)
            {
                const target = living[me.random(cast(uint) n)];
                me.face(target);
                me.castSpell(waterBolt, target);
            }
            steps.after(Step.bolt, 2.seconds);
            break;
        }
    }

    void on(ref CreatureContext me, const ref Died e)
    {
        const major = me.owner.entry == mills ? me.owner : me.creatureNearby(mills, 300);
        if (major)
            me.signal(major, tethyrSlain);
        EntityRef[8] helpers;
        int north = 2000, south = 2000;
        foreach (h; helpers[0 .. me.creaturesNearby(fireworkHelper, 150, helpers[])])
        {
            Location at;
            me.locationOf(h, at);
            int* delay = at.y > coveMiddle ? &north : &south;
            me.signal(h, celebrate, *delay);
            *delay += 2000;
        }
        cleanup(me);
    }

    private void leave(ref CreatureContext me, uint ms)
    {
        cleanup(me);
        me.despawn(ms);
    }

    private void cleanup(ref CreatureContext me)
    {
        steps.clear();
        cannons(me, usable: false);
        EntityRef[16] found;
        foreach (m; found[0 .. me.creaturesNearby(marksman, 150, found[])])
            me.despawn(m, 10_000);
    }

    private void cannons(ref CreatureContext me, bool usable)
    {
        EntityRef[8] found;
        foreach (c; found[0 .. me.objectsNearby(coveCannon, 150, found[])])
            me.objectUsable(c, usable);
    }
}

/// A firework helper of Theramore's cove: told of Tethyr's death, after its delay five rockets, four seconds apart.
@creature("mob_invis_firework_helper")
struct InvisFireworkHelper
{
    static immutable uint[3] rockets = [42_813, 42_815, 42_816]; // Blue, Yellow and Purple Theramore Rocket
    // own timers: its rockets, after the delay Tethyr's death gave it.
    enum Step : ubyte { rocket }
    Schedule!Step steps;
    ubyte fired;

    void on(ref CreatureContext me, const ref Spawned e) { me.combatMovement(on: false); }

    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id != celebrate)
            return;
        fired = 0;
        steps.after(Step.rocket, (e.value > 0 ? e.value : 0).msecs);
    }

    void on(ref CreatureContext me, Step step)
    {
        me.castSelf(rockets[me.random(3)]);
        if (++fired < 5)
            steps.after(Step.rocket, 4.seconds);
    }
}

/// Major Mills: "Take Down Tethyr!" taken while Tethyr is not about, his relay calls it and the marksmen; its death
/// the event of the quest for the player and the group.
@creature("npc_major_mills")
struct MajorMills
{
    enum uint quest = 11_198, tethyr = 23_899;
    EntityRef player;

    void on(ref CreatureContext me, const ref QuestAccepted e)
    {
        if (e.quest != quest || me.creatureNearby(tethyr, 300))
            return;
        player = e.player;
        me.relay(10_161, e.player);
    }

    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id == tethyrSlain && player)
            me.groupQuestEvent(player, quest);
    }
}

/**
 * A Risen Husk (Consume Flesh) or Risen Spirit (Intangible Presence) of Witch Hill: brought down by a player on
 * "What's Haunting Witch Hill?", it calls a Restless Apparition at them, the credit for the player and the group.
 */
@creature("mobs_risen_husk_spirit")
struct RisenHuskSpirit
{
    enum uint quest = 11_180, apparition = 23_861, husk = 23_555;
    static immutable Ability[] abilities = [
        { label: "consumeFlesh", spell: 37_933, aim: Aim.victim, first: span(10_000), every: span(15_000),
          when: check("isHusk") },
        { label: "intangiblePresence", spell: 43_127, aim: Aim.victim, first: span(5000), every: span(20_000),
          when: check("isSpirit") },
    ];
    Abilities!abilities casts;
    bool called;

    bool isHusk(ref CreatureContext me) { return me.entryOf(me.self) == husk; }
    bool isSpirit(ref CreatureContext me) { return me.entryOf(me.self) != husk; }

    void on(ref CreatureContext me, const ref Spawned e) { called = false; }

    void on(ref CreatureContext me, const ref Damaged e)
    {
        if (called || ulong(e.amount) + 1 < me.healthOf(me.self) || !e.attacker.isPlayer)
            return;
        if (me.questStatus(e.attacker, quest) != QuestProgress.incomplete)
            return;
        called = true;
        me.castSpell(42_511, e.attacker, triggered: true); // Summon Restless Apparition
        me.groupKillCredit(e.attacker, apparition);
    }
}

/// A Restless Apparition: a second after it rises, one of its eight laments.
@creature("npc_restless_apparition")
struct RestlessApparition
{
    static immutable int[8] laments = [
        -1_000_543, // "Why have you come here, outsider? You will only find pain! Our fate will be yours..."
        -1_000_544, // "It was... terrible... the demon..."
        -1_000_545, // "The darkness... the corruption... they came too quickly for anyone to know..."
        -1_000_546, // "The darkness will consume all... all the living..."
        -1_000_547, // "It is too late for us, living one. Take yourself and your friend away from here ..."
        -1_000_548, // "It is too late for Jarl... its hold is too strong..."
        -1_000_549, // "Go away, whoever you are! Witch Hill is mine... mine!"
        -1_000_550, // "The manor... someone else... will soon be consumed..."
    ];
    // own timers: its lament a second after it rose.
    enum Step : ubyte { lament }
    Schedule!Step steps;

    void on(ref CreatureContext me, const ref Spawned e) { steps.after(Step.lament, 1.seconds); }
    void on(ref CreatureContext me, Step step) { me.say(laments[me.random(8)]); }
}

/// Nat's landing: a player on "Nat's Bargain" wearing Nat Pagle's Fish Paste draws the lurking shark.
@areaTrigger("at_nats_landing")
struct AtNatsLanding
{
    enum uint quest = 11_209, fishPaste = 42_644, shark = 23_928;

    void on(ref AreaTriggerContext at, const ref TriggerEntered e)
    {
        if (at.questStatus(e.player, quest) != QuestProgress.incomplete || !at.hasAura(e.player, fishPaste))
            return;
        Location where;
        if (!at.locationOf(e.player, where))
            where = e.at;
        if (const s = at.creatureNear(shark, where, 20))
            at.attack(s, e.player);
        else
            at.summon(shark, Location(-4254.339f, -3914.995f, -15.614f, 0), 100_000, e.player);
    }
}

/**
 * Smolderwing: come to the Stonemaul banner, his two words, his Fire Breath at the banner (flying to it if he is
 * not near), and then he may be fought.
 */
@creature("npc_smolderwing")
struct Smolderwing
{
    enum uint banner = 186_335, fireBreath = 42_433;
    static immutable Beat[] challenge = [
        { at: 2000, say: -1_000_343 }, // "Pitiful mortal, Onyxia answers to no one!"
        { at: 8500, say: -1_000_344 }, // "Your pathetic challenge has not gone unnoticed. I shall enjoy toying ..."
        { at: 13_500, call: "breathe" },
        { at: 17_500, call: "fight" },
    ];
    Sequence!(challenge, "challenge") scene;

    void on(ref CreatureContext me, const ref Spawned e) { scene.start(); }

    void breathe(ref CreatureContext me)
    {
        const b = me.objectNearby(banner, 50);
        Location at;
        if (!b || !me.locationOf(b, at))
            return;
        const here = me.location;
        if (me.distanceTo(b) >= 10)
        {
            const dx = here.x - at.x, dy = here.y - at.y, d = sqrt(dx * dx + dy * dy);
            const k = d > 2.5f ? 2.5f / d : 0;
            me.moveTo(Location(at.x + dx * k, at.y + dy * k, here.z), 1, run: true);
            return;
        }
        me.faceAngle(atan2(at.y - here.y, at.x - here.x));
        me.castSelf(fireBreath);
    }

    void on(ref CreatureContext me, const ref MovementDone e)
    {
        if (e.point == 1)
            me.castSelf(fireBreath);
    }

    void fight(ref CreatureContext me) { me.unitFlags(UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc, set: false); }
}

/**
 * Szigeti (the spar's controller): the guards of Theramore's yard spar, the red team (Jarad, Lana, Tark) against the
 * blue (Edward, Kahil, Narrisha), one of each at a time: the captains send them, they salute, Criton bids them
 * fight; one at 30% or below, they stop, the medics bandage them, Szigeti names the winner, the loser's captain his
 * words, and the next of the losing side comes in. A side all beaten, the overall winner and the captains' words,
 * and twenty seconds on it begins again.
 */
@creature("npc_theramore_spar_controller")
struct TheramoreSparController
{
    enum uint criton = 4924, redCaptain = 5095, blueCaptain = 5096, redMedic = 5200, blueMedic = 5199;
    enum uint factionFriendly = 151, factionRed = 1622, factionBlue = 1621, firstAid = 7162;
    enum uint emotePoint = 25, emoteCheer = 4, emoteSalute = 66;
    static immutable uint[3] redTeam = [4923, 5092, 5094]; // Jarad, Lana, Tark
    static immutable uint[3] blueTeam = [4922, 5091, 5093]; // Edward, Kahil, Narrisha
    enum Location redStart = Location(-3652.405f, -4514.127f, 9.463f, 0.718f),
        blueStart = Location(-3643.575f, -4505.718f, 9.463f, 3.856f);

    // own timers: the spar's beats (CMaNGOS's custom actions), and the look at the two fighting each second.
    enum Step : ubyte { gather, toPosition, salute, intro, spar, checkHealth, decide, motivation, separate, change }
    Schedule!Step steps;
    EntityRef[3] red, blue;   /// those still to fight, in order
    ubyte redLeft, blueLeft;
    EntityRef redActive, blueActive;
    bool blueWon;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        steps.after(Step.gather, 2.seconds);
        steps.after(Step.toPosition, 10.seconds);
    }

    private EntityRef near(ref CreatureContext me, uint entry, float range = 20)
    {
        return me.creatureNearby(entry, range);
    }

    private void gather(ref CreatureContext me)
    {
        redActive = blueActive = EntityRef.init;
        redLeft = blueLeft = 0;
        foreach (i; 0 .. 3)
        {
            if (const r = near(me, redTeam[i]))
            {
                me.setFactionOf(r, factionFriendly);
                red[redLeft++] = r;
            }
            if (const b = near(me, blueTeam[i]))
            {
                me.setFactionOf(b, factionFriendly);
                blue[blueLeft++] = b;
            }
        }
    }

    private static EntityRef pop(ref EntityRef[3] team, ref ubyte left)
    {
        if (!left)
            return EntityRef.init;
        const first = team[0];
        team[0] = team[1];
        team[1] = team[2];
        team[2] = EntityRef.init;
        --left;
        return first;
    }

    private void say(ref CreatureContext me, uint entry, uint text, float range = 20)
    {
        if (const who = near(me, entry, range))
            me.sayAs(who, text);
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.gather: gather(me); break;
        case Step.toPosition:
            if (!redActive && !blueActive && redLeft && blueLeft)
            {
                redActive = pop(red, redLeft);
                blueActive = pop(blue, blueLeft);
                say(me, criton, 1771, 15); // "Captains, send forth your first combatants."
                say(me, redCaptain, 1776); // "Edward, ya leadin' us off. Git in there."
                say(me, blueCaptain, 1775); // "Jarad, you are up first for us."
            }
            me.moveCreature(redActive, redStart, 1);
            me.moveCreature(blueActive, blueStart, 1);
            steps.after(Step.salute, 5.seconds);
            break;
        case Step.salute:
            if (me.alive(redActive) && me.alive(blueActive))
            {
                me.emoteOf(redActive, emoteSalute);
                me.sayAs(redActive, 1778); // "For the Red!"
                me.emoteOf(blueActive, emoteSalute);
                me.sayAs(blueActive, 1777); // "For the Blue!"
            }
            steps.after(Step.intro, 3.seconds);
            break;
        case Step.intro:
            // "Ok, I want a good clean spar. Remember to keep your sword up and shield ready."
            say(me, criton, 1643, 15);
            steps.after(Step.spar, 3.seconds);
            break;
        case Step.spar:
            say(me, criton, 1641, 15); // "Combatants ready... FIGHT!"
            if (redActive && blueActive)
            {
                me.setFactionOf(redActive, factionRed);
                me.setFactionOf(blueActive, factionBlue);
                me.attack(redActive, blueActive);
                me.attack(blueActive, redActive);
                steps.after(Step.checkHealth, 1.seconds);
            }
            else
                startOver(me);
            break;
        case Step.checkHealth: checkHealth(me); break;
        case Step.decide: decide(me); break;
        case Step.motivation:
            const redWords = blueWon ? 1770 : 1769, blueWords = blueWon ? 1764 : 1765;
            say(me, redCaptain, redWords); // "Outstandin' fightin'! ..." / "What kinda fightin' was that? ..."
            say(me, blueCaptain, blueWords); // "All of you fought hard and valiantly. ..." / "We lost this time ..."
            break;
        case Step.separate:
            me.moveCreature(redActive, redStart, 1, run: true);
            me.moveCreature(blueActive, blueStart, 1, run: true);
            steps.after(Step.change, 5.seconds);
            break;
        case Step.change: change(me); break;
        }
    }

    /// A fighter missing (killed, or a team all gone): whoever is here begins again in a while.
    private void startOver(ref CreatureContext me)
    {
        gather(me);
        steps.after(Step.toPosition, 20.seconds);
    }

    private void checkHealth(ref CreatureContext me)
    {
        if (!me.alive(redActive) || !me.alive(blueActive))
            return startOver(me);
        const r = me.healthPercentOf(redActive), b = me.healthPercentOf(blueActive);
        if (r > 30 && b > 30)
        {
            steps.after(Step.checkHealth, 1.seconds);
            return;
        }
        blueWon = r < b;
        foreach (c; [redActive, blueActive])
        {
            me.setFactionOf(c, factionFriendly);
            me.evadeOf(c);
        }
        if (const m = near(me, redMedic))
            me.castAs(m, firstAid, redActive);
        if (const m = near(me, blueMedic))
            me.castAs(m, firstAid, blueActive);
        steps.after(Step.decide, 100.msecs);
    }

    private void decide(ref CreatureContext me)
    {
        me.emote(emotePoint);
        me.sayText(blueWon ? 1795 : 1794); // "Blue team, Winner!" / "Red team, winner!"
        foreach (entry; blueWon ? blueTeam[] : redTeam[])
            if (const c = near(me, entry))
                if (c != (blueWon ? blueActive : redActive))
                    me.emoteOf(c, emoteCheer);
        const loser = blueWon ? redActive : blueActive;
        // The loser's captain: "Heck'va fight ya put up Jarad. ..." (1766), "I've seen you fight better ..." (1767),
        // "Tark, what happened in there? ..." (1768); "You put up a good fight, Edward. ..." (1760), "Kahil, it was a
        // mighty effort. ..." (1762), "Bravely fought Narrisha. ..." (1763).
        static immutable uint[3] redLoss = [1766, 1767, 1768], blueLoss = [1760, 1762, 1763];
        foreach (i; 0 .. 3)
            if (loser.entry == (blueWon ? redTeam[i] : blueTeam[i]))
                say(me, blueWon ? redCaptain : blueCaptain, blueWon ? redLoss[i] : blueLoss[i]);
        say(me, criton, 1636, 15); // "Stop! Back to your corners! Well fought, both of you."
        if (!(blueWon ? redLeft : blueLeft))
        {
            say(me, criton, blueWon ? 1774 : 1773, 15); // "Blue is the Winner! ..." / "Red is the winner! ..."
            steps.after(Step.motivation, 8.seconds);
        }
        steps.after(Step.separate, 100.msecs);
    }

    private void change(ref CreatureContext me)
    {
        ref EntityRef loser() return { return blueWon ? redActive : blueActive; }
        const winner = blueWon ? blueActive : redActive;
        me.sendHome(loser);
        me.moveCreature(winner, blueWon ? blueStart : redStart, 1);
        if (blueWon ? redLeft : blueLeft)
        {
            loser = blueWon ? pop(red, redLeft) : pop(blue, blueLeft);
            steps.after(Step.toPosition, 5.seconds);
            return;
        }
        me.sendHome(winner);
        startOver(me);
    }
}

unittest
{
    import dmangos.content.testhost : Driven, creatureRef;
    alias zone = dmangos.content.dustwallow;

    // Tethyr: the marksmen at point 15, a cannon's blast and its spout, the fireworks at its death.
    auto tethyr = Driven!zone.make("boss_tethyr");
    tethyr.raise(Spawned());
    tethyr.raise(WaypointReached(0, 15));
    assert(tethyr.host.did("react 2") && tethyr.host.did("despawn"), "no marksmen near: it goes");
    auto mills = Driven!zone.make("npc_major_mills");
    mills.raise(QuestAccepted(mills.host.player, 11_198));
    assert(mills.host.did("relay 10161"));
    mills.raise(Signal(creatureRef(23_899), tethyrSlain));
    assert(mills.host.did("group event 11198"));

    // A firework helper: five rockets after its delay.
    auto helper = Driven!zone.make("mob_invis_firework_helper");
    helper.raise(Signal(EntityRef.init, celebrate, 2000));
    helper.run(20_000);
    assert(helper.host.did("cast 42813"));

    // A risen husk brought down by a player on the quest: the apparition and the credit.
    auto husk = Driven!zone.make("mobs_risen_husk_spirit");
    husk.raise(Spawned());
    husk.raise(Damaged(husk.host.player, 50, 10, 0));
    assert(husk.host.did("cast 42511") && husk.host.did("group credit 23861"));

    // Smolderwing's words.
    auto dragon = Driven!zone.make("npc_smolderwing");
    dragon.raise(Spawned());
    dragon.run(18_000);
    assert(dragon.host.did("say -1000343") && dragon.host.did("say -1000344") && dragon.host.did("flags off 768"));

    // The spar: the first two sent, the salute, the fight.
    auto spar = Driven!zone.make("npc_theramore_spar_controller");
    foreach (entry; [4923u, 5092, 5094, 4922, 5091, 5093, 4924, 5095, 5096])
        spar.host.nearby[entry] = creatureRef(entry);
    spar.raise(Spawned());
    spar.run(22_000);
    assert(spar.host.did("text 4924 1771") && spar.host.did("text 4923 1778"));
    assert(spar.host.did("emote 4922 66") && spar.host.did("text 4924 1641"));
    assert(spar.host.did("faction 4923 1622") && spar.host.did("attack 4923 4922"));
}

unittest
{
    import dmangos.content.testing;
    alias self = dmangos.content.dustwallow;

    // Mor'okk: the challenge at his spot; beaten to a third, he gives up.
    auto m = Driven!self("npc_morokk", 4500, 8);
    m.raise(QuestAccepted(hero, Morokk.questChallengeMorokk));
    m.walkTo(0);
    assert(m.host.did("faction 168") && m.host.did("attack 4500 hero"));
    m.raise(Damaged(hero, 100, 50, 40));
    assert(!m.host.did("group event 1173"));
    m.raise(Damaged(hero, 100, 40, 25));
    assert(m.host.did("group event 1173") && m.host.did("say -1000500") && m.host.did("faction 35"));

    // Ogron: the questioning, the ambush, and his survival.
    auto o = Driven!self("npc_ogron", 4983, 23);
    o.host.nearby[Ogron.reethe] = creatureRef(Ogron.reethe);
    o.raise(QuestAccepted(hero, Ogron.questQuestioning));
    o.walkTo(11);
    o.run(30_000);
    assert(o.host.summons == 4 && o.host.did("say 4980 -1000461"));
    o.run(30_000);
    assert(o.host.did("attack 5046 4983") && !o.host.did("group event 1273"));
    foreach (c; o.host.summoned)
        o.raise(SummonedDied(c, hero));
    o.run(15_000);
    assert(o.host.did("group event 1273") && o.host.did("say -1000471"));

    // Hendel: his surrender, Tervosh, the quest.
    auto h = Driven!self("npc_private_hendel", 4966);
    h.host.nearby[PrivateHendel.sentry] = creatureRef(PrivateHendel.sentry);
    h.host.quests[PrivateHendel.questMissingDiplo16] = QuestProgress.incomplete;
    h.raise(QuestAccepted(hero, PrivateHendel.questMissingDiplo16));
    assert(h.host.did("attack 4966 hero") && h.host.did("attack 5184 hero") && h.host.did("death prevention true"));
    h.raise(Damaged(hero, 100, 30, 15));
    assert(h.host.did("say -1000415") && h.host.summons == 3);
    h.run(15_000);
    assert(h.host.did("group event 1324"));
}
