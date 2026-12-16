/// Black Temple (map 564): Illidan Stormrage, on the Temple Summit.
///
/// Facts from CMaNGOS-tbc's `boss_illidan` (its timers, places and order of things), and 2.4.3's Spell.dbc (each
/// spell below is there unless said), broadcast_text (each line) and the world's paths (Akama's, the Eye Blast's).
/// - Akama asked at the summit walks to Illidan; their words; Illidan fights (his and Akama's words, his blades
///   drawn), Akama beside the raid. At 90% his minions are called (his words): Akama leaves (his words) to fight
///   Illidari Elites, ten every 35-50 seconds, healing himself under 10%, Chain Lightning.
/// - Phase one: Shear, Flame Crash (its ring of fire), Draw Soul, Parasitic Shadowfiend at a player (run out, two
///   Parasitic Shadowfiends from that player, each after a player).
/// - At 65% he takes off (his words), to his anchor (his words), and throws his two Warglaives: each a Blade of
///   Azzinoth and its Flame of Azzinoth (Flame Blast, Blaze under its victim, Charge, Uncaged Wrath far from its
///   blade). He flies between four places: Fireball, Dark Barrage, Eye Blast (his words) along a line of the floor.
///   Both flames dead, he lands, his glaives back.
/// - Phase three: as phase one, and Agonizing Flames at a player beyond his reach; each minute he becomes a demon
///   (his words) for 48 seconds or three Flame Bursts: Shadow Blast at his most hated, Flame Burst, Shadow Demons
///   (each Paralyzing a player and going to it to Consume its Soul).
/// - At 30% Shadow Prison holds all; Maiev comes (their words) and fights him: Shadow Strike, or Throw Dagger while he
///   is a demon; her Cage Trap every 45 seconds, Illidan caged if he steps in. Frenzy (his words) in this phase.
/// - Brought down, he kneels; Maiev's last words with his, he dies; Akama's farewell. Berserk at 25 minutes.
/// - Out of his summit (below z 352) or Akama fallen: all back as it was.
/// - A player using the Cage Trap does nothing (after 2.3 only Illidan stepping in springs it: CMaNGOS-tbc's
///   `go_cage_trap`, its older way behind PRENERF_2_1).
/// (Not done: Akama's way from the Illidari Council to the summit, and the gate he opens with the spirits of Olum
/// and Udalo; the cage's eight visual triggers. Done in the script, as 2.4.3 or this engine has it not: the
/// glaives' blades (2.4.3's dummy throw), Flame Crash's ring and Blaze's flame on their summons, the demon's
/// change by its auras' ticks (timed here), his last death (2.4.3 has not Quiet Suicide).)
module dmangos.content.blacktempleillidan;

import dmangos.scripting;
import dmangos.scripting.phases : noMoves;

enum : uint
{
    illidan = 22_917, akamaIllidan = 23_089, maiev = 23_197, flameOfAzzinoth = 22_997, bladeOfAzzinoth = 22_996,
    shadowDemon = 23_375, parasiticShadowfiend = 23_498, cageTrapTrigger = 23_304, flameCrash = 23_336,
    eyeBlastTarget = 23_070, blaze = 23_259, glaiveTarget = 23_448, illidariElite = 23_226, worldTrigger = 22_515,
}

enum Tag illidanBegin = tag!"blacktemple.illidan_begin"; /// Akama before Illidan (to Illidan)
enum Tag akamaJoin = tag!"blacktemple.akama_join"; /// the fight on: Akama at Illidan (to Akama)
enum Tag akamaLeave = tag!"blacktemple.akama_leave"; /// 90%: Akama to the minions (to Akama)
enum Tag akamaOutro = tag!"blacktemple.akama_outro"; /// Illidan dead: Akama's farewell (to Akama)
enum Tag akamaFell = tag!"blacktemple.akama_fell"; /// Akama fell: the fight lost (to Illidan)
enum Tag illidanReset = tag!"blacktemple.illidan_reset"; /// the fight lost: all back (to Akama)
enum Tag flameDied = tag!"blacktemple.flame_died"; /// a Flame of Azzinoth died (to Illidan)
enum Tag illidanPhase = tag!"blacktemple.illidan_phase"; /// he became a demon (1) or not (0) (to Maiev)
enum Tag illidanDown = tag!"blacktemple.illidan_down"; /// he kneels: the epilogue (to Maiev)
enum Tag illidanDies = tag!"blacktemple.illidan_dies"; /// the epilogue's end (to Illidan)
enum Tag illidanCaged = tag!"blacktemple.illidan_caged"; /// he stepped in a cage trap (to Illidan)
enum Tag walkBlast = tag!"blacktemple.walk_blast"; /// an Eye Blast's target: its path (to the target)

/// The summit's centre, where he lands.
private static immutable Location centre = Location(676.648, 304.7607, 354.1909);
/// The four places he flies between, and where each one's Eye Blast begins.
private static immutable Location[4] flightAt = [Location(658.8175, 266.0992, 370.0833),
    Location(705.2382, 273.1146, 370.0833), Location(657.8459, 343.9125, 370.0833),
    Location(705.9218, 336.1461, 370.0815)];
private static immutable Location[4] eyeBlastAt = [Location(642.7164, 305.2436, 353.5596),
    Location(652.105, 259.5127, 353.0794), Location(710.8815, 306.4028, 353.5962),
    Location(708.8524, 342.2623, 353.0794)];

/// What of the fight is gone when it is lost.
private static immutable uint[11] fightSummons = [flameCrash, bladeOfAzzinoth, eyeBlastTarget, shadowDemon,
    illidariElite, parasiticShadowfiend, flameOfAzzinoth, 23_069, blaze, cageTrapTrigger, maiev];

@creature("boss_illidan_stormrage")
struct IllidanStormrage
{
    enum Phase : ubyte { idle, intro, one, liftoff, flying, flight, landing, three, morph, demon, prison, five, dying }
    Phases!Phase phase;
    static immutable Ability[] abilities = [
        { label: "berserk", spell: 45_078, aim: Aim.self, first: span(1_500_000), say: 22_036 },
        { label: "shear", spell: 41_032, aim: Aim.victim, first: span(10_000), every: span(12_000, 15_000),
          phases: inPhases(Phase.one, Phase.three, Phase.five) },
        { label: "flameCrash", spell: 40_832, aim: Aim.victim, first: span(25_000, 30_000),
          every: span(26_000, 35_000), phases: inPhases(Phase.one, Phase.three, Phase.five) },
        { label: "drawSoul", spell: 40_904, aim: Aim.self, first: span(32_000), every: span(32_000),
          phases: inPhases(Phase.one, Phase.three, Phase.five) },
        { label: "shadowfiend", spell: 41_917, aim: Aim.randomPlayer, first: span(25_000), every: span(25_000),
          phases: inPhases(Phase.one, Phase.three, Phase.five) },
        { label: "agonizingFlames", spell: 40_834, aim: Aim.randomPlayerBeyondReach, first: span(25_000),
          every: span(24_000), phases: inPhases(Phase.three, Phase.five) },
        { label: "fireball", spell: 40_598, aim: Aim.randomPlayer, first: span(0), every: span(2500, 3000),
          phases: inPhases(Phase.flight) },
        { label: "darkBarrage", spell: 40_585, aim: Aim.randomPlayer, first: span(77_000),
          every: span(43_000, 60_000), phases: inPhases(Phase.flight) },
        { label: "shadowBlast", spell: 41_078, aim: Aim.victim, first: span(1000, 2000), every: span(2500),
          phases: inPhases(Phase.demon) },
        { label: "flameBurst", spell: 41_126, aim: Aim.self, first: span(7000), every: span(19_500),
          phases: inPhases(Phase.demon) },
        { label: "shadowDemons", spell: 41_117, aim: Aim.self, first: span(20_000), phases: inPhases(Phase.demon) },
        { label: "frenzy", spell: 40_683, aim: Aim.self, first: span(40_000), say: 21_501,
          phases: inPhases(Phase.five) },
    ];
    Abilities!abilities casts;
    // own timers: CMaNGOS-tbc's dialogue and stages (his words and Akama's before the fight, at 90%, his takeoff
    // and landing, his change to a demon and back, Maiev's coming); a look each second at his health and his
    // summit; each Eye Blast (10 seconds into his flight, then every 37-65); the cage trap at Maiev every 45
    // seconds (the first at 30); his change each minute (48 seconds as a demon, after three Flame Bursts).
    enum Step : ubyte { intro, minion, lift, land, morph, prison, watch, eyeBlast, blastEnd, cage, change }
    Schedule!Step steps;
    ubyte stage, flamesDead, bursts, at;
    bool minionsCalled, toDemon;
    Phase before; // the phase he left to be a demon

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.deathPrevention(on: true);
        Reset nothing;
        on(me, nothing);
    }

    void on(ref CreatureContext me, const ref Reset e)
    {
        phase.go(this, me, Phase.idle);
        steps.clear();
        stage = flamesDead = bursts = 0;
        minionsCalled = false;
        me.flying(on: false);
        me.rooted(on: false);
        me.melee(on: true);
        me.rangedMode(on: false);
        me.combatMovement(on: true);
        me.restoreEquipment();
        me.removeAura(me.self, 40_506);
        me.unitFlags(UnitFlag.immuneToNpc | UnitFlag.immuneToPlayer);
        me.unitFlags(UnitFlag.uninteractible, set: false);
        me.sheath(Sheath.unarmed);
        me.emoteState(0);
        if (!me.hasAura(me.self, 39_656))
            me.castSelf(39_656, triggered: true); // Kneel Intro
        if (!me.hasAura(me.self, 43_689))
            me.castSelf(43_689, triggered: true); // +20% Hit Chance
        foreach (entry; fightSummons)
        {
            EntityRef[40] found;
            foreach (one; found[0 .. me.creaturesNearby(entry, 200, found[])])
                me.despawn(one);
        }
    }

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        me.playSound(11_725, music: true);
        EntityRef[2] glaives;
        foreach (glaive; glaives[0 .. me.creaturesNearby(glaiveTarget, 100, glaives[])])
            if (!me.hasAura(glaive, 41_997))
                me.castAs(glaive, 41_997, glaive, triggered: true); // Range Marker
        steps.after(Step.watch, 1.seconds);
    }

    void on(ref CreatureContext me, const ref KilledUnit e)
    {
        if (e.victim.isPlayer)
            me.sayText(me.random(2) ? 21_499 : 21_498);
    }

    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id == illidanBegin && phase == Phase.idle)
        {
            phase.go(this, me, Phase.intro);
            stage = 0;
            steps.after(Step.intro, 0.msecs);
        }
        else if (e.id == flameDied && ++flamesDead == 2 && (phase == Phase.flight || phase == Phase.flying))
            land(me);
        else if (e.id == akamaFell && phase != Phase.idle)
            me.evade();
        else if (e.id == illidanCaged && phase == Phase.five)
        {
            me.castSelf(40_695, triggered: true); // Caged
            foreach (spell; 40_696 .. 40_704)
                me.castSelf(spell, triggered: true); // (its eight triggers' summons)
        }
        else if (e.id == illidanDies && phase == Phase.dying)
        {
            me.deathPrevention(on: false);
            me.die(); // (2.4.3 has not Quiet Suicide)
            if (const akama = me.creatureNearby(akamaIllidan, 200))
                me.signal(akama, akamaOutro);
        }
    }

    void on(ref CreatureContext me, const ref Evaded e)
    {
        if (const akama = me.creatureNearby(akamaIllidan, 200))
            me.signal(akama, illidanReset);
    }

    void on(ref CreatureContext me, const ref Damaged e)
    {
        if (e.after > 0 || phase == Phase.dying)
            return;
        if (phase == Phase.demon) // (brought down as a demon: back to himself first)
            return morph(me, demon: false);
        if (phase == Phase.morph)
            return;
        // Brought down: he kneels, and Maiev speaks over him.
        phase.go(this, me, Phase.dying);
        steps.clear();
        me.interrupt();
        me.unitFlags(UnitFlag.uninteractible);
        me.melee(on: false);
        me.combatMovement(on: false);
        me.castSelf(41_218, triggered: true); // Death
        me.castSelf(41_221, triggered: true); // Teleport Maiev
        if (const one = me.creatureNearby(maiev, 200))
            me.signal(one, illidanDown);
    }

    void on(ref CreatureContext me, const ref CreatureCastFinished e)
    {
        if (e.spell == 41_126) // Flame Burst: three, and he may go back
            ++bursts;
        else if (e.spell == 40_832) // Flame Crash: its ring on the summon (2.4.3's trigger casts it not)
        {
            EntityRef[8] found;
            foreach (crash; found[0 .. me.creaturesNearby(flameCrash, 60, found[])])
                if (!me.hasAura(crash, 40_836))
                {
                    me.castAs(crash, 40_031, crash, triggered: true);
                    me.castAs(crash, 40_836, crash, triggered: true);
                }
        }
    }

    void on(ref CreatureContext me, const ref MovementDone e)
    {
        if (e.point == 0 && phase == Phase.liftoff) // at his anchor
        {
            me.sayText(21_275);
            me.faceAngle(4.670939);
            stage = 3;
            steps.after(Step.lift, 1200.msecs);
        }
        else if (e.point == 1 && phase == Phase.flying)
        {
            me.rooted(on: true);
            phase.go(this, me, Phase.flight);
        }
        else if (e.point == 2 && phase == Phase.landing)
        {
            me.faceAngle(6.230825);
            stage = 1;
            steps.after(Step.land, 1500.msecs);
        }
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.intro: return intro(me);
        case Step.minion:
            if (const akama = me.creatureNearby(akamaIllidan, 200))
            {
                me.sayAs(akama, 21_250);
                me.signal(akama, akamaLeave);
            }
            break;
        case Step.lift: return lift(me);
        case Step.land: return landing(me);
        case Step.morph: return morphStage(me);
        case Step.prison: return prison(me);
        case Step.watch: return watch(me);
        case Step.eyeBlast: return eyeBlast(me);
        case Step.blastEnd: // the beam's line walked: on to another place
            me.interrupt();
            if (phase != Phase.flight || flamesDead >= 2)
                break;
            me.rooted(on: false);
            at = cast(ubyte)((at + (me.random(2) ? 1 : 3)) % 4);
            phase.go(this, me, Phase.flying);
            me.moveNow(flightAt[at], 1, run: true);
            break;
        case Step.cage: // Cage Trap at Maiev
            if (phase == Phase.five)
                if (const one = me.creatureNearby(maiev, 100))
                    if (!me.hasAura(one, 40_409) && me.castSpell(40_693, one, triggered: true) == ActionResult.ok)
                    {
                        steps.after(Step.cage, 45.seconds);
                        return;
                    }
            steps.after(Step.cage, 1.seconds);
            break;
        case Step.change:
            if (phase == Phase.three || phase == Phase.five)
                morph(me, demon: true);
            else if (phase == Phase.demon && bursts >= 3)
                morph(me, demon: false);
            else if (phase == Phase.demon)
                steps.after(Step.change, 1.seconds);
            break;
        }
    }

    /// His words and Akama's, and the fight on.
    private void intro(ref CreatureContext me)
    {
        static immutable uint[12] waits = [2000, 3000, 3000, 3000, 3000, 10_000, 3000, 4000, 4000, 1000, 4000, 0];
        const akama = me.creatureNearby(akamaIllidan, 200);
        switch (stage)
        {
        case 0: me.removeAura(me.self, 39_656); break;
        case 1: me.sayText(20_867); break;
        case 2, 3, 4, 7: me.emote(6); break; // (question)
        case 5: if (akama) me.sayAs(akama, 20_893); break;
        case 6: me.sayText(20_868); break;
        case 8: if (akama) me.sayAs(akama, 20_894); break;
        case 9: me.sayText(20_884); break;
        case 10: me.sheath(Sheath.melee); break;
        default:
            me.unitFlags(UnitFlag.immuneToNpc | UnitFlag.immuneToPlayer, set: false);
            phase.go(this, me, Phase.one);
            me.zoneCombat();
            if (const nearest = me.selectTarget(Pick.nearest, PickFilter.player))
                me.attack(nearest);
            if (akama)
                me.signal(akama, akamaJoin);
            return;
        }
        steps.after(Step.intro, waits[stage++].msecs);
    }

    /// Each second: his health's turns, his summit's leash.
    private void watch(ref CreatureContext me)
    {
        if (me.location.z < 352)
            return me.evade();
        if (!playerLeft(me)) // (Maiev alone would hold him for ever)
            return me.evade();
        steps.after(Step.watch, 1.seconds);
        const hp = me.healthPercent;
        if (!minionsCalled && hp <= 90 && phase != Phase.intro)
        {
            minionsCalled = true;
            me.playSound(11_726, music: true);
            me.sayText(21_251);
            steps.after(Step.minion, 8.seconds);
        }
        if (phase == Phase.one && hp <= 65)
        {
            me.playSound(11_727, music: true);
            phase.go(this, me, Phase.liftoff);
            stage = 0;
            steps.after(Step.lift, 1.seconds);
        }
        else if (phase == Phase.three && hp <= 30)
        {
            me.playSound(11_729, music: true);
            me.castSelf(40_647, triggered: true); // Shadow Prison
            me.melee(on: false);
            me.unitFlags(UnitFlag.uninteractible);
            me.combatMovement(on: false);
            phase.go(this, me, Phase.prison);
            stage = 0;
            steps.after(Step.prison, 1500.msecs);
        }
        else if (phase == Phase.demon && hp <= 30)
            morph(me, demon: false);
    }

    /// Whether a player he fights lives.
    private static bool playerLeft(ref CreatureContext me)
    {
        EntityRef[64] foes;
        foreach (one; foes[0 .. me.threatList(foes[])])
            if (one.isPlayer && me.alive(one))
                return true;
        return false;
    }

    /// Up into the air, to his anchor, his glaives thrown, to his first place.
    private void lift(ref CreatureContext me)
    {
        switch (stage)
        {
        case 0:
            me.emote(254); // (liftoff)
            me.flying(on: true);
            me.faceAngle(0.659198);
            me.combatMovement(on: false);
            me.melee(on: false);
            me.unitFlags(UnitFlag.uninteractible);
            stage = 1;
            steps.after(Step.lift, 3500.msecs);
            break;
        case 1:
            me.sayText(21_252);
            stage = 2;
            steps.after(Step.lift, 3.seconds);
            break;
        case 2: // to the nearest of the summit's lower World Triggers
            EntityRef[16] triggers;
            Location best, here = me.location, there;
            float bestSq = float.max;
            foreach (trigger; triggers[0 .. me.creaturesNearby(worldTrigger, 100, triggers[])])
                if (me.locationOf(trigger, there) && there.z > 355 && there.z < 365 && here.distanceSq(there) < bestSq)
                {
                    best = there;
                    bestSq = here.distanceSq(there);
                }
            me.moveNow(bestSq < float.max ? best : Location(here.x, here.y, here.z + 15), 0, run: true);
            break;
        case 3:
            throwGlaive(me, 0, 39_849); // Throw Glaive (its visual)
            stage = 4;
            steps.after(Step.lift, 2.seconds);
            break;
        default:
            throwGlaive(me, 1, 39_635); // Throw Glaive
            me.equip(0, 0, 0);
            at = cast(ubyte) me.random(4);
            phase.go(this, me, Phase.flying);
            me.moveNow(flightAt[at], 1, run: true);
            casts.reset!"fireball"(0);
            casts.reset!"darkBarrage"(77_000);
            steps.after(Step.eyeBlast, 10.seconds);
            break;
        }
    }

    /// A glaive at its target: a Blade of Azzinoth there (2.4.3's throw is a dummy: its summon, 41466, cast for it).
    private void throwGlaive(ref CreatureContext me, size_t which, uint spell)
    {
        EntityRef[2] glaives;
        const n = me.creaturesNearby(glaiveTarget, 100, glaives[]);
        if (which >= n)
            return;
        me.castSpell(spell, glaives[which], triggered: which == 1);
        me.castAs(glaives[which], 41_466, glaives[which], triggered: true);
    }

    /// An Eye Blast: his words, its target on its line, his beam after it.
    private void eyeBlast(ref CreatureContext me)
    {
        if (phase != Phase.flight)
        {
            steps.after(Step.eyeBlast, 1.seconds);
            return;
        }
        me.sayText(21_497);
        const target = me.summon(eyeBlastTarget, eyeBlastAt[at], 15_000);
        if (target)
        {
            me.signal(target, walkBlast, at + 1);
            me.castSpell(39_908, target, triggered: true);
        }
        casts.reset!"fireball"(15_000);
        steps.after(Step.blastEnd, 15.seconds);
        steps.after(Step.eyeBlast, (37_000 + me.random(28_001)).msecs);
    }

    /// Both flames dead: to the centre.
    private void land(ref CreatureContext me)
    {
        steps.clear();
        steps.after(Step.watch, 1.seconds);
        me.interrupt();
        me.rooted(on: false);
        phase.go(this, me, Phase.landing);
        me.moveNow(centre, 2, run: true);
    }

    /// Down: his glaives back, on the ground, phase three.
    private void landing(ref CreatureContext me)
    {
        static immutable uint[6] waits = [0, 500, 500, 3000, 1400, 1400];
        switch (stage)
        {
        case 1: // Glaive Returns
            EntityRef[2] blades;
            foreach (blade; blades[0 .. me.creaturesNearby(bladeOfAzzinoth, 200, blades[])])
            {
                me.castAs(blade, 39_873, me.self, triggered: true);
                me.despawn(blade, 500);
            }
            break;
        case 2: break; // (his glaives in hand: a visual)
        case 3: me.restoreEquipment(); break;
        case 4:
            me.flying(on: false);
            me.emote(293); // (land)
            break;
        case 5:
            me.resetThreat();
            me.unitFlags(UnitFlag.uninteractible, set: false);
            break;
        default:
            me.combatMovement(on: true);
            me.melee(on: true);
            phase.go(this, me, Phase.three);
            prepareNormal(me, five: false);
            return;
        }
        steps.after(Step.land, waits[stage++].msecs);
    }

    /// Phase three's (or five's) timers.
    private void prepareNormal(ref CreatureContext me, bool five)
    {
        casts.reset!"drawSoul"(32_000);
        casts.reset!"flameCrash"(25_000 + cast(int) me.random(5001));
        casts.reset!"shear"(10_000);
        casts.reset!"shadowfiend"(25_000);
        casts.reset!"agonizingFlames"(25_000);
        steps.after(Step.change, 60.seconds);
        if (five)
        {
            casts.reset!"frenzy"(40_000);
            steps.after(Step.cage, 30.seconds);
        }
    }

    /// To a demon or back: Demon Transform, its stages (CMaNGOS-tbc's by its auras' ticks: timed here).
    private void morph(ref CreatureContext me, bool demon)
    {
        if (phase == Phase.morph)
            return;
        toDemon = demon;
        if (demon)
            before = phase.now;
        bursts = 0;
        phase.go(this, me, Phase.morph);
        me.interrupt();
        me.castSelf(40_511, triggered: true); // Demon Transform 1
        me.melee(on: false);
        me.combatMovement(on: false);
        me.resetThreat();
        if (demon)
        {
            me.equip(0, 0, 0);
            me.removeAura(me.self, 43_689);
        }
        else
            me.rangedMode(on: false);
        stage = 0;
        steps.after(Step.morph, 1250.msecs);
    }

    private void morphStage(ref CreatureContext me)
    {
        // going in: 1.25 s Demon Transform 2, 2.5 s his words, 7.25 s Demon Form, 10.25 s Transform 3, 15.25 s in;
        // going out: 1.25 s Transform 2, 4.25 s Demon Form gone, 7.25 s Transform 3, 10.25 s his blades, 12.25 s out.
        static immutable uint[5] waitsIn = [1250, 4750, 3000, 5000, 0], waitsOut = [3000, 3000, 3000, 2000, 0];
        const n = stage++;
        if (toDemon)
            final switch (n)
            {
            case 0: me.castSelf(40_398, triggered: true); break;
            case 1: me.sayText(21_066); break;
            case 2: me.castSelf(40_506, triggered: true); break;
            case 3: me.castSelf(40_510, triggered: true); break;
            case 4: return becomeDemon(me);
            }
        else
            final switch (n)
            {
            case 0: me.castSelf(40_398, triggered: true); break;
            case 1: me.removeAura(me.self, 40_506); break;
            case 2: me.castSelf(40_510, triggered: true); break;
            case 3: me.restoreEquipment(); break;
            case 4: return becomeHimself(me);
            }
        steps.after(Step.morph, (toDemon ? waitsIn[n] : waitsOut[n]).msecs);
    }

    private void becomeDemon(ref CreatureContext me)
    {
        me.removeAura(me.self, 40_398);
        phase.go(this, me, Phase.demon);
        me.rangedMode(on: true, 80);
        me.combatMovement(on: true);
        casts.reset!"flameBurst"(7000);
        casts.reset!"shadowBlast"(1000 + cast(int) me.random(1001));
        casts.reset!"shadowDemons"(20_000);
        steps.after(Step.change, 48.seconds);
        if (const one = me.creatureNearby(maiev, 200))
            me.signal(one, illidanPhase, 1);
    }

    private void becomeHimself(ref CreatureContext me)
    {
        me.removeAura(me.self, 40_398);
        me.castSelf(43_689, triggered: true);
        me.combatMovement(on: true);
        me.melee(on: true);
        const five = before == Phase.five;
        phase.go(this, me, five ? Phase.five : Phase.three);
        prepareNormal(me, five);
        if (const one = me.creatureNearby(maiev, 200))
            me.signal(one, illidanPhase, 0);
    }

    /// Shadow Prison held: Maiev comes; their words; phase five.
    private void prison(ref CreatureContext me)
    {
        static immutable uint[11] waits = [7500, 1000, 2500, 6000, 4500, 2000, 2500, 2500, 2500, 1000, 0];
        const one = me.creatureNearby(maiev, 200);
        switch (stage)
        {
        case 0:
            me.sayText(21_068);
            me.castSelf(41_616); // (a question)
            break;
        case 1: // Summon Maiev
            me.castSelf(40_403, triggered: true);
            break;
        case 2:
            if (one)
            {
                me.face(one);
                me.sayAs(one, 21_070);
            }
            break;
        case 3: break; // (her exclamation)
        case 4: me.sayText(21_069); break;
        case 5: me.emote(333); break; // (ready)
        case 6: if (one) me.sayAs(one, 21_071); break;
        case 7, 8: break; // (her yes, her roar)
        case 9:
            me.unitFlags(UnitFlag.uninteractible, set: false);
            me.combatMovement(on: true);
            me.melee(on: true);
            phase.go(this, me, Phase.five);
            prepareNormal(me, five: true);
            break;
        default:
            if (one)
                me.attack(one, me.self);
            return;
        }
        steps.after(Step.prison, waits[stage++].msecs);
    }
}

/// Akama at the summit: asked, to Illidan; at his side, then to the minions; his farewell.
@creature("npc_akama_illidan")
struct AkamaIllidan
{
    enum Phase : ubyte { idle, walking, fighting, leaving, minions, outro }
    private enum wipeResets = false; // (his phase outlasts his fights)
    Phases!(Phase, noMoves!Phase, wipeResets) phase;
    static immutable Ability[] abilities = [
        { label: "healingPotion", spell: 40_535, aim: Aim.self, first: span(0), every: span(30_000),
          when: healthBelow(10) },
        { label: "chainLightning", spell: 40_536, aim: Aim.victim, first: span(5000, 10_000),
          every: span(2000, 4000), phases: inPhases(Phase.minions) },
    ];
    Abilities!abilities casts;
    // own timers: Illidari Elites every 35-50 seconds (the first two seconds after he takes his place); his
    // farewell's stages (3.5, 2.5, 2.5 seconds); his way to the minions again after an evade.
    enum Step : ubyte { elites, outro, again }
    Schedule!Step steps;
    ubyte stage;

    private static immutable float[3][10] elitesAt = [[743.9686, 289.6447, 311.1807],
        [753.8425, 286.562, 310.9353], [745.2552, 322.1574, 310.4596], [745.3237, 283.986, 309.2765],
        [750.0472, 282.3274, 309.4353], [747.0576, 326.4268, 309.0688], [751.0878, 327.6505, 309.4576],
        [748.8422, 288.062, 310.9782], [750.0322, 323.6064, 310.2757], [754.0332, 325.8136, 310.3195]];

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.deathPrevention(on: true);
        me.noThreat(on: true);
        Reset nothing;
        on(me, nothing);
    }

    void on(ref CreatureContext me, const ref Reset e)
    {
        if (phase == Phase.leaving || phase == Phase.minions) // (out of a fight on his way: on again)
        {
            steps.after(Step.again, 500.msecs);
            return;
        }
        if (phase == Phase.outro)
            return;
        phase.go(this, me, Phase.idle);
        steps.clear();
        me.rooted(on: false);
        me.reactState(Reaction.aggressive);
        me.npcFlags(1); // UNIT_NPC_FLAG_GOSSIP
    }

    void on(ref CreatureContext me, const ref GossipHello e)
    {
        me.consume();
        GossipMenu menu;
        if (phase == Phase.idle && me.askDungeon(illidan) != EncounterState.done && me.location.z >= 300)
            menu.add(GossipIcon.chat, "We're ready to face Illidan.", 1);
        me.sendGossip(e.player, 10_835, menu);
    }

    void on(ref CreatureContext me, const ref GossipSelect e)
    {
        me.consume();
        me.closeGossip(e.player);
        if (e.action != 1 || phase != Phase.idle)
            return;
        me.npcFlags(0);
        phase.go(this, me, Phase.walking);
        me.moveNow(Location(748.87, 304.93, 352.99), 2, run: true); // (his path 4, of one point)
    }

    void on(ref CreatureContext me, const ref WaypointReached e)
    {
        if (e.path == 5 && e.point == 7 && phase == Phase.leaving) // his place against the minions
            takePlace(me);
        else if (e.path == 6 && e.point == 6 && phase == Phase.outro)
        {
            Location at;
            if (const boss = me.creatureNearby(illidan, 100))
                if (me.locationOf(boss, at))
                    return me.moveNow(at, 1, run: true);
            farewell(me);
        }
    }

    void on(ref CreatureContext me, const ref MovementDone e)
    {
        if (e.point == 1 && phase == Phase.outro && stage == 0)
            farewell(me);
        else if (e.point == 2 && phase == Phase.walking) // before Illidan
            if (const boss = me.creatureNearby(illidan, 100))
            {
                me.face(boss);
                me.signal(boss, illidanBegin);
            }
    }

    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id == akamaJoin && phase == Phase.walking)
        {
            phase.go(this, me, Phase.fighting);
            me.unitFlags(UnitFlag.immuneToNpc, set: false);
            me.attack(e.from);
        }
        else if (e.id == akamaLeave && phase == Phase.fighting)
        {
            phase.go(this, me, Phase.leaving);
            leave(me);
        }
        else if (e.id == akamaOutro)
        {
            phase.go(this, me, Phase.outro);
            steps.clear();
            stage = 0;
            EntityRef[40] found;
            foreach (elite; found[0 .. me.creaturesNearby(illidariElite, 200, found[])])
                me.despawn(elite);
            me.resetThreat();
            me.rooted(on: false);
            me.walkPath(6, run: true);
        }
        else if (e.id == illidanReset && phase != Phase.outro)
        {
            phase.go(this, me, Phase.idle);
            steps.clear();
            me.rooted(on: false);
            me.unitFlags(UnitFlag.immuneToNpc, set: false);
            me.setHealthPercent(100);
            if (me.inCombat)
                return me.evade();
            me.sendHome(); // (Illidan lost him before he fought: no evade brings him back)
            Reset nothing;
            on(me, nothing);
        }
    }

    void on(ref CreatureContext me, const ref Damaged e)
    {
        if (e.after == 0 && phase != Phase.idle && phase != Phase.outro)
            if (const boss = me.creatureNearby(illidan, 200))
                me.signal(boss, akamaFell);
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.elites:
            foreach (at; elitesAt)
                me.summon(illidariElite, Location(at[0], at[1], at[2]), 0, me.self);
            steps.after(Step.elites, (35_000 + me.random(15_001)).msecs);
            break;
        case Step.outro: return farewell(me);
        case Step.again:
            if (phase == Phase.leaving)
                leave(me);
            else if (phase == Phase.minions)
                takePlace(me);
            break;
        }
    }

    private void leave(ref CreatureContext me)
    {
        me.reactState(Reaction.passive);
        me.unitFlags(UnitFlag.immuneToNpc);
        me.resetThreat();
        me.walkPath(5, run: true);
    }

    private void takePlace(ref CreatureContext me)
    {
        phase.go(this, me, Phase.minions);
        me.reactState(Reaction.aggressive);
        me.unitFlags(UnitFlag.immuneToNpc, set: false);
        me.rooted(on: true);
        casts.reset!"chainLightning"(5000 + cast(int) me.random(5001));
        steps.clear();
        steps.after(Step.elites, 2.seconds);
    }

    /// His farewell: his words, a salute, ready, gone.
    private void farewell(ref CreatureContext me)
    {
        switch (stage++)
        {
        case 0:
            if (const boss = me.creatureNearby(illidan, 100))
                me.face(boss);
            me.sayText(21_514);
            steps.after(Step.outro, 3500.msecs);
            break;
        case 1:
            me.emote(66); // (salute)
            steps.after(Step.outro, 2500.msecs);
            break;
        case 2:
            me.emoteState(333); // (ready)
            steps.after(Step.outro, 2500.msecs);
            break;
        default:
            me.castSelf(41_242); // Akama Despawn
            me.despawn(1000);
            break;
        }
    }
}

/// Maiev Shadowsong: at Illidan; Shadow Strike, or Throw Dagger from range while he is a demon; her cage trap; her
/// taunts; the epilogue.
@creature("boss_maiev_shadowsong")
struct MaievShadowsong
{
    static immutable Ability[] abilities = [
        { label: "shadowStrike", spell: 40_685, aim: Aim.victim, first: span(4000, 8000), every: span(12_000, 16_000),
          when: check("close") },
        { label: "throwDagger", spell: 41_152, aim: Aim.victim, first: span(6000, 10_000), every: span(6000, 10_000),
          when: check("far") },
    ];
    Abilities!abilities casts;
    // own timers: her cage trap 2.5 seconds after Illidan's spell; a taunt every 40-60 seconds; the epilogue's
    // stages (6, 18, 2, 13, 2 seconds).
    enum Step : ubyte { trap, taunt, epilogue }
    Schedule!Step steps;
    bool demon, trapSaid, outro;
    ubyte stage;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.schoolImmunity(32, on: true); // shadow
        me.deathPrevention(on: true);
        me.noThreat(on: true);
        me.reactState(Reaction.defensive);
        steps.after(Step.taunt, (40_000 + me.random(20_001)).msecs);
    }

    bool close(ref CreatureContext me) { return !demon; }
    bool far(ref CreatureContext me) { return demon; }

    void on(ref CreatureContext me, const ref SpellHit e)
    {
        if (e.spell != 40_693 || outro) // Cage Trap: she goes to set it
            return;
        me.melee(on: false);
        me.combatMovement(on: false);
        steps.after(Step.trap, 2500.msecs);
    }

    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id == illidanPhase)
        {
            demon = e.value != 0;
            me.rangedMode(on: demon, 20);
            casts.reset!"throwDagger"(4000 + cast(int) me.random(4001));
            casts.reset!"shadowStrike"(4000 + cast(int) me.random(4001));
        }
        else if (e.id == illidanDown && !outro)
        {
            outro = true;
            steps.clear();
            me.melee(on: false);
            me.combatMovement(on: false);
            stage = 0;
            steps.after(Step.epilogue, 0.msecs);
        }
    }

    void on(ref CreatureContext me, const ref Damaged e)
    {
        if (e.after == 0 && !outro)
            me.castSelf(40_409, triggered: true); // Maiev Down
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.trap:
            if (!trapSaid)
            {
                trapSaid = true;
                me.sayText(22_208);
            }
            me.melee(on: true);
            me.combatMovement(on: true);
            me.castSelf(40_694); // Cage Trap Summon
            break;
        case Step.taunt:
            me.sayText(21_489); // (her other two taunts are sound only)
            steps.after(Step.taunt, (40_000 + me.random(20_001)).msecs);
            break;
        case Step.epilogue:
            epilogue(me);
            break;
        }
    }

    private void epilogue(ref CreatureContext me)
    {
        static immutable uint[5] waits = [6000, 18_000, 2000, 13_000, 2000];
        const boss = me.creatureNearby(illidan, 200);
        switch (stage)
        {
        case 0: me.sayText(21_507); break;
        case 1: if (boss) me.sayAs(boss, 21_506); break;
        case 2: if (boss) me.signal(boss, illidanDies); break;
        case 3: me.sayText(21_508); break;
        case 4: me.sayText(21_509); break;
        default:
            me.castSelf(41_236); // Teleport Visual
            me.despawn(500);
            return;
        }
        steps.after(Step.epilogue, waits[stage++].msecs);
    }
}

/// A Blade of Azzinoth: its Flame of Azzinoth (Summon Tear of Azzinoth, summoned in its script), channelled at; the
/// flame's death told to Illidan.
@creature("mob_blade_of_azzinoth")
struct BladeOfAzzinoth
{
    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.reactState(Reaction.passive);
        me.combatMovement(on: false);
        me.castSelf(40_031, triggered: true); // Instant Blade Birth
        const at = me.location;
        if (const flame = me.summon(flameOfAzzinoth, Location(at.x + 3, at.y, at.z)))
            me.castSpell(39_857, flame, triggered: true); // Azzinoth Channel
    }

    void on(ref CreatureContext me, const ref SummonedDied e)
    {
        if (e.gone)
            return;
        if (const boss = me.creatureNearby(illidan, 200))
            me.signal(boss, flameDied);
    }
}

/// A Flame of Azzinoth: two seconds still, then at the raid; Flame Blast, Blaze under its victim, Charge at one far
/// from it; Uncaged Wrath once more than 30 yards from its blade.
@creature("mob_flame_of_azzinoth")
struct FlameOfAzzinoth
{
    static immutable Ability[] abilities = [
        { label: "flameBlast", spell: 40_631, aim: Aim.self, first: span(9500, 10_000), every: span(9500, 10_000) },
        { label: "charge", spell: 42_003, aim: Aim.randomPlayerBeyondReach, first: span(10_000), every: span(5000) },
    ];
    Abilities!abilities casts;
    // own timers: two seconds still; its blade's distance each second; Blaze every 9.5-10 seconds.
    enum Step : ubyte { wake, wrath, blaze }
    Schedule!Step steps;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.reactState(Reaction.defensive);
        steps.after(Step.wake, 2.seconds);
        steps.after(Step.wrath, 3.seconds);
        steps.after(Step.blaze, (9500 + me.random(501)).msecs);
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.wake:
            me.reactState(Reaction.aggressive);
            me.zoneCombat();
            break;
        case Step.wrath:
            const blade = me.owner;
            if (blade && me.distanceTo(blade) > 30)
            {
                me.castSelf(39_869, triggered: true); // Uncaged Wrath
                me.interrupt(blade);
                return;
            }
            steps.after(Step.wrath, 1.seconds);
            break;
        case Step.blaze: // Blaze (40637, its victim's): its flame under the victim
            Location at;
            if (me.victim && me.locationOf(me.victim, at))
                if (const fire = me.summon(blaze, at, 60_000))
                {
                    me.castAs(fire, 40_610, fire, triggered: true);
                    me.unitFlagsOf(fire, UnitFlag.uninteractible);
                }
            steps.after(Step.blaze, (9500 + me.random(501)).msecs);
            break;
        }
    }
}

/// An Eye Blast's target: Eye Blast Trigger on itself, along its line (its path), gone at the end.
@creature("npc_illidan_db_target")
struct EyeBlastTarget
{
    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.reactState(Reaction.passive);
        me.castSelf(40_017, triggered: true); // Eye Blast Trigger
    }

    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id == walkBlast)
            me.walkPath(cast(uint) e.value);
    }
}

/// A Shadow Demon: Paralyze at a player, to it, Consume Soul; again at another when that one is free.
@creature("mob_shadow_demon")
struct ShadowDemon
{
    // own timers: a look each second at its player.
    enum Step : ubyte { hunt }
    Schedule!Step steps;
    EntityRef prey;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.reactState(Reaction.passive);
        if (!me.hasAura(me.self, 41_079))
            me.castSelf(41_079, triggered: true); // Shadow Demon Passive
        steps.after(Step.hunt, 0.msecs);
    }

    void on(ref CreatureContext me, Step step)
    {
        steps.after(Step.hunt, 1.seconds);
        if (prey && me.alive(prey) && me.hasAura(prey, 41_083))
            return;
        EntityRef[40] players, free;
        uint n;
        foreach (player; players[0 .. me.playersNear(100, players[])])
            if (!me.hasAura(player, 41_083))
                free[n++] = player;
        if (!n)
            return;
        prey = free[me.random(n)];
        me.castSpell(41_083, prey, triggered: true); // Paralyze
        Location at;
        if (me.locationOf(prey, at))
            me.moveNow(at, 1, run: true);
    }

    void on(ref CreatureContext me, const ref MovementDone e)
    {
        if (e.point == 1 && prey)
            me.castSpell(41_080, prey); // Consume Soul
    }

    void on(ref CreatureContext me, const ref Died e)
    {
        if (prey)
            me.removeAura(prey, 41_083);
    }
}

/// A Parasitic Shadowfiend: two seconds still, then after a player (all its hate), the fight's.
@creature("npc_parasitic_shadowfiend")
struct ParasiticShadowfiend
{
    // own timers: two seconds still.
    enum Step : ubyte { wake }
    Schedule!Step steps;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.reactState(Reaction.passive);
        static immutable uint[2] auras = [34_429, 41_913];
        foreach (aura; auras)
            if (!me.hasAura(me.self, aura))
                me.castSelf(aura, triggered: true);
        steps.after(Step.wake, 2.seconds);
    }

    void on(ref CreatureContext me, Step step)
    {
        const boss = me.creatureNearby(illidan, 200);
        if (!boss)
            return me.despawn();
        me.reactState(Reaction.aggressive);
        EntityRef[40] players;
        if (const n = cast(uint) me.playersNear(100, players[]))
        {
            const prey = players[me.random(n)];
            me.attack(prey);
            me.addThreat(prey, 100_000);
        }
        me.zoneCombat();
    }
}

/// The Cage Trap's trigger: Illidan within three yards (not a demon, not changing), he is caged; gone 15 seconds on.
@creature("mob_cage_trap_trigger")
struct CageTrapTrigger
{
    // own timers: a look every half second for Illidan.
    enum Step : ubyte { look }
    Schedule!Step steps;
    bool sprung;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.reactState(Reaction.passive);
        steps.after(Step.look, 500.msecs);
    }

    void on(ref CreatureContext me, Step step)
    {
        if (sprung)
            return;
        const boss = me.creatureNearby(illidan, 3);
        if (boss && !me.hasAura(boss, 40_506) && !me.hasAura(boss, 40_511))
        {
            sprung = true;
            me.castSpell(40_761, boss, triggered: true); // Cage Trap
            me.signal(boss, illidanCaged);
            me.despawn(15_000);
            return;
        }
        steps.after(Step.look, 500.msecs);
    }
}

/// The Cage Trap (185916): a player's use does nothing; the trap's trigger cages Illidan.
@gameObject("go_cage_trap")
struct CageTrap
{
    void on(ref GameObjectContext go, const ref ObjectUsed e) { go.consume(); }
}

/// Shadow Prison (40647): on the players (and their pets) and Akama only, within 100 yards; their Parasitic
/// Shadowfiends gone without their parasites.
@spell("spell_shadow_prison") @spellIds(40_647)
struct ShadowPrison
{
    void on(ref SpellContext it, const ref TargetChecked e)
    {
        if (!it.playerControlled(e.target) && e.target.entry != akamaIllidan)
            it.exclude();
    }

    void on(ref SpellContext it, const ref EffectHit e)
    {
        if (e.effect != 2)
            return;
        it.removeAura(e.target, 41_917);
        it.removeAura(e.target, 41_914);
    }
}

/// Parasitic Shadowfiend (41917, the boss's; 41914, the fiends'): run out on its player, two Parasitic
/// Shadowfiends from it (Summon Parasitics).
@spell("spell_parasitic_shadowfiend") @spellIds(41_917, 41_914)
struct ParasiticShadowfiendAura
{
    void on(ref SpellContext it, const ref AuraEnded e)
    {
        if (e.effect == 0 && e.expired)
            it.castSpell(e.target, 41_915, e.target);
    }
}
