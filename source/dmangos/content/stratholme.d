/**
 * Stratholme (map 329): the undead side's way to Baron Rivendare (each ziggurat's door opens as
 * its master falls; its acolytes slain, its crystal dies; with the three crystals dead the gates to
 * the Slaughter Square open; its abominations slain, Ramstein comes out of the slaughterhouse; after
 * him the mindless undead and the Black Guards; then the Baron's door), the Baron's run (the gauntlet
 * gate opened, Ysida Harmon has forty-five minutes; saved, she gives thanks and her quest's credit),
 * Aurius joining the fight against the Baron, the service gate and Magistrate Barthilas, the
 * postboxes and the Postmaster, Timmy the Cruel in the courtyard, the two gate traps (a player at one
 * and its portcullises drop for twenty seconds while thirty plagued rats, maggots or insects swarm
 * him; it rearms after half an hour), and the bosses: Baroness Anastari, Cannon Master Willey, Maleki
 * the Pallid, Balnazzar. 2.4.3's: the Five of the Silver Hand, who come to defend the Alonsus Chapel as a Blood Knight
 * douses its eternal flame (True Masters of the Light).
 */
module dmangos.content.stratholme;

import dmangos.clientversion : isTbc;
import dmangos.scripting;
import dmangos.scripting.state : appended, AppendedSince;

/// Creatures of the city.
enum : uint
{
    timmy = 10_808,
    barthilas = 10_435,
    baroness = 10_436,
    nerubenkan = 10_437,
    maleki = 10_438,
    ramstein = 10_439,
    baron = 10_440,
    balnazzar = 10_813,
    dathrohan = 10_812,
    crystal = 10_415,
    acolyte = 10_399,
    abomBile = 10_416,
    abomVenom = 10_417,
    mindlessUndead = 11_030,
    blackGuard = 10_394,
    ysida = 16_031,
    aurius = 10_917,
    undeadPostman = 11_142,
    postmasterMalown = 11_143,
    crimsonInitiate = 10_420, crimsonGallant = 10_424, crimsonGuardsman = 10_418, crimsonConjurer = 10_419,
    crimsonBattleMage = 10_425,
}

/// Objects of the city.
enum : uint
{
    serviceEntrance = 175_368,
    gauntletGate = 175_357,
    slaughterGate = 175_358,
    zigguratDoor1 = 175_380, // Baroness
    zigguratDoor2 = 175_379, // Nerub'enkan
    zigguratDoor3 = 175_381, // Maleki
    zigguratDoor4 = 175_405, // the slaughterhouse (Ramstein)
    zigguratDoor5 = 175_796, // the Baron
    portGauntlet = 175_374,
    portSlaughter = 175_373,
    ysidaCage = 181_071,
}

/// Which way an encounter has gone.
enum Fight : ubyte { notStarted, inProgress, crystalDead, done, failed }

/// What the city remembers (`instance.data`).
@instance("instance_stratholme")
struct Stratholme
{
    /// Signals from the city's objects and creatures.
    struct Signals
    {
        enum Tag gauntletGateUsed = tag!"stratholme.stratholme.gauntlet_gate_used";
        enum Tag serviceGateUsed = tag!"stratholme.stratholme.service_gate_used";
        enum Tag postboxUsed = tag!"stratholme.stratholme.postbox_used";
        enum Tag auriusRewarded = tag!"stratholme.stratholme.aurius_rewarded";
        static if (isTbc)
            enum Tag trueMastersSlain = tag!"stratholme.stratholme.true_masters_slain";
    }
    enum : int
    {
        sayZiggurat1 = -1_329_004, sayRivendare = -1_329_007, sayWarnBaron = -1_329_008, sayRunStart = -1_329_009,
        sayRun10 = -1_329_010, sayRun5 = -1_329_011, sayYsida5 = -1_329_019, sayRunFail = -1_329_012,
        sayYsidaFail = -1_329_020,
        sayRamstein = -1_329_013, sayUndeadDefeat = -1_329_014, sayEpilogue = -1_329_015, sayAuriusAggro = -1_329_021,
        sayAuriusDeath = -1_329_022,
    }
    enum uint factionVictim = 42;
    enum uint baronSoulDrain = 27_640;

    static immutable Location[3] zigguratDoors = [
        Location(3853.47f, -3722.94f, 148.094f), Location(3851.7f, -3522.96f, 144.213f),
        Location(4038.13f, -3649.91f, 135.658f),
    ];
    static immutable Location barthilasDoor = Location(3725.577f, -3599.484f, 142.367f);
    static immutable Location barthilasSquare = Location(4068.284f, -3535.678f, 122.771f, 2.5f);
    static immutable Location baronPlace = Location(4036, -3336, 115);
    static immutable Location ramsteinSpawn = Location(4032.643f, -3378.546f, 119.752f, 4.74f);
    static immutable Location skeletonSpawn = Location(3969.357f, -3391.871f, 119.116f, 5.91f);
    static immutable Location squareCenter = Location(4033.044f, -3431.031f, 119.055f);
    static immutable Location guardSpawn = Location(4032.602f, -3378.506f, 119.752f, 4.74f);
    static immutable Location ysidaSpawn = Location(4044.78f, -3333.68f, 115.53f, 4.15f);
    static immutable Location ysidaFree = Location(4041.9f, -3337.6f, 115.06f, 3.82f);
    static immutable Location timmySpawn = Location(3614.702f, -3187.642f, 131.406f, 4.024f);
    static immutable Location timmyCourtyard = Location(3668.60f, -3183.31f, 126.215f);

    Fight[3] ziggurats;           /// the Baroness, Nerub'enkan, Maleki
    Fight slaughter, blackGuards, baronFight, run;
    bool zigguratsSorted, squareOpen, barthilasRan, auriusDone, timmyCalled;
    @clock int runLeftMs;                /// the Baron's run: time left
    ubyte runYells, mindlessCount, postboxesUsed;
    Pack!12[3] acolytes;
    Pack!40 mindless;
    Pack!8 guards;
    Pack!48 courtyard;            /// the Scarlet defenders around Timmy's courtyard
    EntityRef ysidaRef;

    @transient EntityRef[3] zigguratDoorRefs, crystals;
    @transient EntityRef slaughterhouse, baronDoor, gauntletPort, slaughterPort, slaughterGateRef, cage;
    @transient EntityRef baronRef, barthilasRef, auriusRef;
    @transient Pack!24 acolyteCandidates, crystalCandidates;
    @transient Pack!16 abominations;

    enum Step : ubyte { runClock, mindless, blackGuards, slaughterDoorClose, aurius, gateTraps }
    Schedule!(Step, 7) steps;

    // The gate traps: where each is, its two portcullises, and its clocks (rearming, reopening, the swarm).
    static immutable Location[2] gateTrapPlaces = [
        Location(3612.29f, -3335.39f, 124.077f), Location(3919.88f, -3547.34f, 134.269f),
    ];
    static immutable uint[2][2] gateTrapGates = [[175_351, 175_350], [175_355, 175_354]];
    static immutable uint[3] plaguedCritters = [10_441, 10_536, 10_461];
    enum int gateTrapPoll = 500;
    @transient EntityRef[2][2] gateTrapRefs;
    @transient int[2] trapRearmMs, trapReopenMs, trapSwarmMs;
    @transient EntityRef[2] trapVictim;

    // A crash takes the summons with the old world. Those the city waits on are kept in its checkpoint
    // (`checkpointCreature`): Ramstein, the mindless undead and the Black Guards, Ysida, Timmy and the Postmaster.
    // One a save does not have (an older one's, or one its restore lost) is brought again or counted gone.
    @appended bool timmyDead, malownDead;
    @appended Location malownPlace; /// where the third postbox called him (0, 0, 0: an older save's)
    @appended bool guardsOut;       /// the Black Guards came out of the slaughterhouse
    @transient bool bringRamstein, bringGuards, bringYsida, bringTimmy, bringMalown;

    // Barthilas warned the Baron: his spawn at the gate goes, and he stands in the square, a summons.
    enum Barthilas : ubyte { arrives }
    @AppendedSince(2) Schedule!Barthilas barthilasSteps;
    @AppendedSince(2) bool barthilasSlain;
    @transient EntityRef barthilasInSquare;

    void on(ref InstanceContext strat, const ref Restored e)
    {
        bool kept;
        if (slaughter == Fight.inProgress || slaughter == Fight.failed) // he came out and lives
        {
            if (strat.hasSavedCreature(ramstein))
                kept = true;
            else
                bringRamstein = true;
        }
        if (slaughter == Fight.done && blackGuards != Fight.done)
        {
            kept |= keepSaved(strat, mindless) | keepSaved(strat, guards);
            mindlessGone();
            // Their deaths are in the checkpoint with them: guards all gone but not slain went with the old world.
            bringGuards = guards.allDead || guards.empty;
        }
        if (run == Fight.inProgress || run == Fight.done)
        {
            if (ysidaRef && strat.hasSavedCreature(ysidaRef))
                kept = true;
            else
                bringYsida = true;
        }
        if (timmyCalled && !timmyDead)
        {
            if (strat.hasSavedCreature(timmy))
                kept = true;
            else
                bringTimmy = true;
        }
        if (postboxesUsed >= 3 && !malownDead && malownPlace != Location.init)
        {
            if (strat.hasSavedCreature(postmasterMalown))
                kept = true;
            else
                bringMalown = true;
        }
        kept |= barthilasRan && strat.hasSavedCreature(barthilas);
        if (strat.hasSavedCreature(undeadPostman)) // a postbox's postmen, not yet slain
            kept = true;
        if (kept)
            strat.waitForPlayer();
    }

    void on(ref InstanceContext strat, const ref PlayerEntered e)
    {
        bringBack(strat);
    }

    /// The summons `Restored` (or a failed restore) found missing come again, as they were.
    private void bringBack(ref InstanceContext strat)
    {
        if (bringRamstein)
        {
            bringRamstein = false;
            slaughter = Fight.notStarted;
            callRamstein(strat);
        }
        if (bringGuards)
        {
            bringGuards = false;
            summonGuards(strat);
            if (guardsOut)
                steps.after(Step.blackGuards, 1.seconds);
        }
        if (bringYsida)
        {
            bringYsida = false;
            summonYsida(strat);
            if (run == Fight.done && ysidaRef)
                strat.unitFlags(ysidaRef, UnitFlag.notAttackable, set: false);
        }
        if (bringTimmy)
        {
            bringTimmy = false;
            if (const him = strat.summon(timmy, timmySpawn))
                strat.checkpointCreature(him);
        }
        if (bringMalown)
        {
            bringMalown = false;
            if (const him = strat.summon(postmasterMalown, malownPlace))
                strat.checkpointCreature(him);
        }
    }

    /// The members of `pack` the checkpoint does not bring back are gone; whether it brings any.
    private static bool keepSaved(P)(ref InstanceContext strat, ref P pack)
    {
        EntityRef[] lost;
        foreach (who; pack)
            if (!strat.hasSavedCreature(who))
                lost ~= who;
        foreach (who; lost)
            pack.died(who);
        return pack.alive > 0;
    }

    /// The thirty mindless undead all come and slain (or gone with the old world): the Black Guards come in a minute.
    private void mindlessGone()
    {
        if (mindlessCount >= 30 && mindless.allDead && !guardsOut && !steps.pending(Step.blackGuards))
            steps.after(Step.blackGuards, 60.seconds);
    }

    void on(ref InstanceContext strat, const ref ObjectLoaded e)
    {
        const entry = e.object.entry;
        foreach (i, door; [zigguratDoor1, zigguratDoor2, zigguratDoor3])
            if (entry == door)
            {
                zigguratDoorRefs[i] = e.object;
                if (ziggurats[i] == Fight.done || ziggurats[i] == Fight.crystalDead)
                    strat.door(e.object, true);
            }
        foreach (t, trapGates; gateTrapGates)
            foreach (k, gate; trapGates)
                if (entry == gate)
                {
                    gateTrapRefs[t][k] = e.object;
                    if (!steps.pending(Step.gateTraps))
                        steps.every(Step.gateTraps, gateTrapPoll.msecs);
                }
        switch (entry)
        {
        case zigguratDoor4:
            slaughterhouse = e.object;
            if (slaughter == Fight.done || blackGuards == Fight.done)
                strat.door(e.object, true);
            break;
        case zigguratDoor5:
            baronDoor = e.object;
            if (blackGuards == Fight.done)
                strat.door(e.object, true);
            break;
        case portGauntlet, portSlaughter:
            (entry == portGauntlet ? gauntletPort : slaughterPort) = e.object;
            if (squareOpen)
                strat.door(e.object, true);
            break;
        case slaughterGate:
            slaughterGateRef = e.object;
            if (slaughter == Fight.done)
                strat.door(e.object, true);
            break;
        case ysidaCage:
            cage = e.object;
            if (run == Fight.done)
                strat.door(e.object, true);
            break;
        default: break;
        }
    }

    void on(ref InstanceContext strat, const ref CreatureLoaded e)
    {
        switch (e.creature.entry)
        {
        case baron: baronRef = e.creature; break;
        case barthilas:
            if (e.summoned)
            {
                barthilasInSquare = e.creature;
                break;
            }
            barthilasRef = e.creature;
            if (barthilasRan && !barthilasSteps.busy)
                barthilasSteps.after(Barthilas.arrives, 1.seconds); // his cell loaded anew: he is not at the gate
            break;
        case aurius: auriusRef = e.creature; break;
        case acolyte, crystal:
            (e.creature.entry == acolyte ? acolyteCandidates : crystalCandidates).add(e.creature);
            if (zigguratsSorted)
                sortZiggurats(strat); // one loaded since (its cell far from the first master's): its ziggurat's
            break;
        case abomBile, abomVenom: abominations.add(e.creature); break;
        case crimsonInitiate, crimsonGallant, crimsonGuardsman, crimsonConjurer, crimsonBattleMage:
            Location at;
            if (!timmyCalled && strat.locationOf(e.creature, at)
                && at.distanceSq2d(timmyCourtyard) < 40 * 40)
                courtyard.add(e.creature);
            break;
        default:
            break;
        }
    }

    void on(ref InstanceContext strat, const ref Signal e)
    {
        switch (e.id)
        {
        case Signals.gauntletGateUsed:
            if (run != Fight.notStarted)
                break;
            run = Fight.inProgress;
            runLeftMs = 45 * 60 * 1000;
            runYells = 0;
            baronSays(strat, sayRunStart);
            summonYsida(strat);
            steps.every(Step.runClock, 1.seconds);
            break;
        case Signals.serviceGateUsed:
            if (!barthilasRan && barthilasRef && strat.alive(barthilasRef) && !strat.victimOf(barthilasRef))
            {
                barthilasRan = true;
                strat.say(barthilasRef, sayWarnBaron);
                strat.moveTo(barthilasRef, barthilasDoor, 0, run: true);
                barthilasSteps.after(Barthilas.arrives, 8.seconds);
            }
            break;
        case Signals.postboxUsed:
            Location at;
            if (!e.from || !strat.locationOf(e.from, at))
                break;
            if (++postboxesUsed == 3)
            {
                malownPlace = at;
                if (const him = strat.summon(postmasterMalown, at, 0, e.from))
                    strat.checkpointCreature(him);
            }
            else if (postboxesUsed < 3)
                foreach (_; 0 .. 3)
                    if (const postman = strat.summon(undeadPostman, at, 0, e.from))
                        strat.checkpointCreature(postman); // a crash must not take them: kept till slain
            break;
        case Signals.auriusRewarded:
            auriusDone = true;
            break;
        static if (isTbc)
        {
        case Signals.trueMastersSlain: // "Remove Alonsus Chapel Protection" (True Masters of the Light)
            strat.killCreditAll(SilverHandBosses.questCredit);
            break;
        }
        default:
            break;
        }
    }

    void on(ref InstanceContext strat, const ref CreatureEngaged e)
    {
        switch (e.creature.entry)
        {
        case abomBile, abomVenom:
            abominationsChanged(strat);
            break;
        case mindlessUndead, blackGuard:
            if (blackGuards == Fight.notStarted || blackGuards == Fight.failed)
                blackGuards = Fight.inProgress;
            break;
        case baron:
            baronFight = Fight.inProgress;
            if (baronDoor)
                strat.door(baronDoor, false);
            if (auriusDone)
                steps.after(Step.aurius, 5.seconds);
            break;
        default:
            break;
        }
    }

    void on(ref InstanceContext strat, const ref CreatureEvaded e)
    {
        // A summon the checkpoint kept but could not bring back is raised as evaded, and is not here.
        const lost = e.creature.entry != baron && !strat.alive(e.creature);
        switch (e.creature.entry)
        {
        case baron:
            baronFight = Fight.failed;
            if (baronDoor)
                strat.door(baronDoor, true);
            break;
        case ramstein:
            slaughter = Fight.failed;
            openSlaughterhouse(strat, true);
            bringRamstein = lost;
            break;
        case mindlessUndead, blackGuard:
            if (blackGuards == Fight.inProgress)
                blackGuards = Fight.failed;
            if (lost && (mindless.died(e.creature) || guards.died(e.creature)))
            {
                mindlessGone();
                bringGuards = guards.allDead && blackGuards != Fight.done;
            }
            break;
        case ysida:
            bringYsida = lost && e.creature == ysidaRef && (run == Fight.inProgress || run == Fight.done);
            break;
        case timmy:
            bringTimmy = lost && !timmyDead;
            break;
        case barthilas:
            if (lost && barthilasRan && !barthilasSlain)
                barthilasSteps.after(Barthilas.arrives, 1.seconds);
            break;
        case postmasterMalown:
            bringMalown = lost && !malownDead && malownPlace != Location.init;
            break;
        default:
            break;
        }
        bringBack(strat);
    }

    void on(ref InstanceContext strat, const ref CreatureDied e)
    {
        const entry = e.creature.entry;
        switch (entry)
        {
        case baroness, nerubenkan, maleki:
        {
            const i = entry == baroness ? 0 : entry == nerubenkan ? 1 : 2;
            if (ziggurats[i] != Fight.crystalDead)
                ziggurats[i] = Fight.done;
            sortZiggurats(strat);
            if (zigguratDoorRefs[i])
                strat.door(zigguratDoorRefs[i], true);
            break;
        }
        case acolyte:
            foreach (i, ref pack; acolytes)
                if (pack.died(e.creature) && pack.allDead && ziggurats[i] != Fight.crystalDead)
                {
                    ziggurats[i] = Fight.crystalDead;
                    strat.say(e.creature, sayZiggurat1 - cast(int) i);
                    if (crystals[i])
                        strat.castSpell(crystals[i], 7); // the crystal dies
                    if (ziggurats[0] == Fight.crystalDead && ziggurats[1] == Fight.crystalDead
                        && ziggurats[2] == Fight.crystalDead)
                        openSquare(strat);
                }
            break;
        case abomBile, abomVenom:
            abominations.died(e.creature);
            abominationsChanged(strat);
            break;
        case ramstein:
            slaughter = Fight.done;
            if (slaughterGateRef)
                strat.door(slaughterGateRef, true);
            openSlaughterhouse(strat, false);
            mindlessCount = 0;
            mindless.clear();
            summonGuards(strat);
            steps.after(Step.mindless, 500.msecs);
            break;
        case mindlessUndead:
            if (mindless.died(e.creature))
                mindlessGone();
            break;
        case blackGuard:
            if (guards.died(e.creature) && guards.allDead && blackGuards != Fight.done)
            {
                blackGuards = Fight.done;
                if (baronRef)
                    strat.say(baronRef, sayUndeadDefeat);
                if (baronDoor)
                    strat.door(baronDoor, true);
            }
            break;
        case baron:
            baronFight = Fight.done;
            if (baronDoor)
                strat.door(baronDoor, true);
            if (run == Fight.inProgress)
                saveYsida(strat);
            if (auriusDone && auriusRef && strat.alive(auriusRef))
                strat.say(auriusRef, sayAuriusDeath);
            break;
        case aurius:
            strat.say(e.creature, sayAuriusDeath);
            break;
        case timmy:
            timmyDead = true;
            break;
        case postmasterMalown:
            malownDead = true;
            break;
        case barthilas:
            barthilasSlain = true;
            if (e.creature == barthilasInSquare)
                strat.releaseCheckpointActor(e.creature);
            break;
        case undeadPostman:
            strat.releaseCheckpointActor(e.creature); // slain, it stays slain
            break;
        case crimsonInitiate, crimsonGallant, crimsonGuardsman, crimsonConjurer, crimsonBattleMage:
            if (courtyard.died(e.creature) && courtyard.allDead && !timmyCalled)
            {
                timmyCalled = true;
                if (const him = strat.summon(timmy, timmySpawn, 0, e.killer))
                    strat.checkpointCreature(him);
            }
            break;
        default:
            break;
        }
    }

    void on(ref InstanceContext strat, Step step)
    {
        final switch (step)
        {
        case Step.gateTraps:
            gateTraps(strat);
            break;
        case Step.runClock:
            runClock(strat, 1000);
            break;
        case Step.mindless:
            if (mindlessCount < 30)
            {
                Location to = squareCenter;
                to.x += cast(int) strat.random(41) - 20;
                to.y += cast(int) strat.random(41) - 20;
                if (const zombie = strat.summon(mindlessUndead, skeletonSpawn))
                {
                    mindless.add(zombie);
                    strat.moveTo(zombie, to, 0, run: true);
                    strat.checkpointCreature(zombie);
                }
                ++mindlessCount;
                steps.after(Step.mindless, 400.msecs);
            }
            break;
        case Step.blackGuards:
            // The Black Guards come out of the slaughterhouse.
            guardsOut = true;
            strat.checkpoint();
            openSlaughterhouse(strat, true);
            foreach (guard; guards)
                if (!strat.victimOf(guard))
                    strat.moveTo(guard, squareCenter, 0, run: true);
            break;
        case Step.slaughterDoorClose:
            openSlaughterhouse(strat, false);
            break;
        case Step.aurius:
            if (auriusRef && strat.alive(auriusRef) && baronRef && !strat.victimOf(auriusRef))
            {
                strat.say(auriusRef, sayAuriusAggro);
                strat.setFaction(auriusRef, factionVictim);
                strat.attack(auriusRef, baronRef);
            }
            break;
        }
    }

    /// Barthilas, his warning given, is in the square; one attacked on the way there fights where he is.
    void on(ref InstanceContext strat, Barthilas step)
    {
        if (barthilasRef && strat.alive(barthilasRef))
        {
            if (strat.victimOf(barthilasRef))
                return;
            strat.despawn(barthilasRef);
        }
        if (barthilasSlain || (barthilasInSquare && strat.alive(barthilasInSquare)))
            return;
        if (const him = strat.summon(barthilas, barthilasSquare))
        {
            barthilasInSquare = him;
            strat.checkpointCreature(him);
        }
    }

    /// The gate traps, half a second on: a player within five and a half yards of an armed one springs it.
    private void gateTraps(ref InstanceContext strat)
    {
        EntityRef[40] players;
        const n = strat.players(players[]);
        foreach (t; 0 .. 2)
        {
            if (trapRearmMs[t] > 0)
                trapRearmMs[t] -= gateTrapPoll;
            else
                foreach (who; players[0 .. n])
                {
                    Location at;
                    const place = gateTrapPlaces[t];
                    if (strat.locationOf(who, at) && at.distanceSq2d(place) <= 5.5f * 5.5f)
                    {
                        // Sprung: the portcullises drop; the swarm comes in two seconds; they open in twenty.
                        foreach (gate; gateTrapRefs[t])
                            if (gate)
                                strat.door(gate, false);
                        trapVictim[t] = who;
                        trapRearmMs[t] = 30 * 60 * 1000;
                        trapReopenMs[t] = 20_000;
                        trapSwarmMs[t] = 2000;
                        break;
                    }
                }
            if (trapSwarmMs[t] > 0 && (trapSwarmMs[t] -= gateTrapPoll) <= 0)
            {
                const kind = plaguedCritters[strat.random(3)];
                const victim = trapVictim[t] && strat.alive(trapVictim[t]) ? trapVictim[t] : strat.anyPlayer();
                foreach (i; 0 .. 30)
                {
                    Location at = gateTrapPlaces[t];
                    at.x += (cast(int) strat.random(17) - 8) * 0.5f;
                    at.y += (cast(int) strat.random(17) - 8) * 0.5f;
                    strat.summon(kind, at, 0, victim);
                }
            }
            if (trapReopenMs[t] > 0 && (trapReopenMs[t] -= gateTrapPoll) <= 0)
                foreach (gate; gateTrapRefs[t])
                    if (gate)
                        strat.door(gate, true);
        }
    }

    /// The Baron's run: warnings at ten and five minutes; at the end Ysida dies.
    private void runClock(ref InstanceContext strat, int ms)
    {
        if (run != Fight.inProgress || baronFight == Fight.inProgress)
            return;
        runLeftMs -= ms;
        if (runYells == 0 && runLeftMs <= 10 * 60 * 1000)
        {
            ++runYells;
            baronSays(strat, sayRun10);
        }
        else if (runYells == 1 && runLeftMs <= 5 * 60 * 1000)
        {
            ++runYells;
            baronSays(strat, sayRun5);
        }
        else if (runYells == 2 && runLeftMs <= 5 * 60 * 1000 - 10_000)
        {
            ++runYells;
            if (ysidaRef)
                strat.say(ysidaRef, sayYsida5);
        }
        if (runLeftMs <= 0)
        {
            run = Fight.failed;
            steps.cancel(Step.runClock);
            baronSays(strat, sayRunFail);
            if (baronRef && ysidaRef)
                strat.castSpell(baronRef, baronSoulDrain, ysidaRef);
            if (ysidaRef)
            {
                strat.say(ysidaRef, sayYsidaFail);
                strat.despawn(ysidaRef, 8000);
            }
        }
    }

    /// The Baron, heard through the city: nobody may have been near enough yet to load him.
    private void baronSays(ref InstanceContext strat, int text)
    {
        strat.loadCell(baronPlace);
        if (baronRef)
            strat.say(baronRef, text);
    }

    private void saveYsida(ref InstanceContext strat)
    {
        run = Fight.done;
        steps.cancel(Step.runClock);
        strat.killCreditAll(ysida); // "Dead Man's Plea"
        if (cage)
            strat.door(cage, true);
        if (ysidaRef)
        {
            strat.say(ysidaRef, sayEpilogue);
            strat.moveTo(ysidaRef, ysidaFree);
            strat.unitFlags(ysidaRef, UnitFlag.notAttackable, set: false);
        }
    }

    /// Each master's acolytes are those around his ziggurat's door; its crystal is the one near it. Done at each
    /// master's death and as more of them load (ScriptDev2 sorts the ones left at each death): those loaded later
    /// are sorted too.
    private void sortZiggurats(ref InstanceContext strat)
    {
        zigguratsSorted = true;
        Location at;
        foreach (who; acolyteCandidates)
            if (strat.locationOf(who, at))
                foreach (i, door; zigguratDoors)
                    if (at.distanceSq2d(door) < 35 * 35)
                    {
                        acolytes[i].add(who);
                        break;
                    }
        foreach (who; crystalCandidates)
            if (strat.locationOf(who, at))
                foreach (i, door; zigguratDoors)
                    if (at.distanceSq2d(door) < 50 * 50)
                    {
                        crystals[i] = who;
                        break;
                    }
    }

    private void openSquare(ref InstanceContext strat)
    {
        if (squareOpen)
            return;
        squareOpen = true;
        if (baronRef)
            strat.say(baronRef, sayRivendare);
        foreach (port; [gauntletPort, slaughterPort])
            if (port)
                strat.door(port, true);
    }

    /// With the square's abominations slain, Ramstein comes out of the slaughterhouse.
    private void abominationsChanged(ref InstanceContext strat)
    {
        if (slaughter == Fight.done || slaughter == Fight.inProgress)
            return;
        if (abominations.alive > 0)
            return;
        callRamstein(strat);
    }

    private void callRamstein(ref InstanceContext strat)
    {
        slaughter = Fight.inProgress;
        openSlaughterhouse(strat, true);
        steps.after(Step.slaughterDoorClose, 10.seconds);
        if (baronRef)
            strat.say(baronRef, sayRamstein);
        if (const him = strat.summon(ramstein, ramsteinSpawn))
        {
            strat.moveTo(him, squareCenter, 0, run: false);
            strat.checkpointCreature(him);
        }
    }

    /// The five Black Guards, waiting in the slaughterhouse for the mindless undead to fall.
    private void summonGuards(ref InstanceContext strat)
    {
        guards.clear();
        foreach (_; 0 .. 5)
            if (const guard = strat.summon(blackGuard, guardSpawn))
            {
                guards.add(guard);
                strat.checkpointCreature(guard);
            }
    }

    /// Ysida in her cage, out of reach while the Baron lives.
    private void summonYsida(ref InstanceContext strat)
    {
        ysidaRef = strat.summon(ysida, run == Fight.done ? ysidaFree : ysidaSpawn);
        if (ysidaRef)
        {
            strat.unitFlags(ysidaRef, UnitFlag.notAttackable);
            strat.checkpointCreature(ysidaRef);
        }
    }

    private void openSlaughterhouse(ref InstanceContext strat, bool open)
    {
        if (slaughterhouse)
            strat.door(slaughterhouse, open);
    }
}

/// The gauntlet's first gate: opened, the Baron's run begins.
@gameObject("go_gauntlet_gate")
struct GauntletGate
{
    void on(ref GameObjectContext gate, const ref ObjectUsed e)
    {
        gate.signalDungeon(Stratholme.Signals.gauntletGateUsed);
    }
}

/// The service entrance: opened, Magistrate Barthilas runs to warn the Baron.
@gameObject("go_service_gate")
struct ServiceGate
{
    void on(ref GameObjectContext gate, const ref ObjectUsed e)
    {
        gate.signalDungeon(Stratholme.Signals.serviceGateUsed);
    }
}

/// A postbox of Stratholme: opened (with the key), its postmen come; the third brings the Postmaster.
@gameObject("go_stratholme_postbox")
struct Postbox
{
    bool opened;

    void on(ref GameObjectContext box, const ref ObjectUsed e)
    {
        if (opened)
            return;
        opened = true;
        box.signalDungeon(Stratholme.Signals.postboxUsed);
    }
}

/// Aurius: given the Medallion of Faith, he will fight the Baron at the players' side; he kneels.
@creature("npc_aurius") @keepsDatabaseAi
struct Aurius
{
    enum uint questMedallion = 5122;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.standState(StandState.kneel);
    }

    void on(ref CreatureContext me, const ref QuestRewarded e)
    {
        if (e.quest == questMedallion)
        {
            me.signalDungeon(Stratholme.Signals.auriusRewarded);
            me.npcFlags(0);
            me.standState(StandState.stand);
        }
    }
}

/// Baroness Anastari: banshee wail and curse, silence, and her possession of a player.
@creature("boss_baroness_anastari")
struct BaronessAnastari
{
    enum : uint { bansheeWail = 16_565, bansheeCurse = 16_867, silence = 18_327, possess = 17_244 }

    enum Step : ubyte { wail, curse, silence, possess }
    Schedule!Step steps;

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        steps.after(Step.wail, 1.msecs);
        steps.after(Step.curse, 10.seconds);
        steps.after(Step.silence, 25.seconds);
        steps.after(Step.possess, 15.seconds);
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.wail:
            if (const target = me.randomTarget())
                me.castSpell(bansheeWail, target);
            steps.after(Step.wail, (2000 + me.random(1000)).msecs);
            break;
        case Step.curse:
            me.castSelf(bansheeCurse);
            steps.after(Step.curse, 20.seconds);
            break;
        case Step.silence:
            if (const target = me.randomTarget())
                me.castSpell(silence, target);
            steps.after(Step.silence, 25.seconds);
            break;
        case Step.possess:
            if (const target = me.randomTarget())
                if (target != me.victim && target.isPlayer)
                    me.castSpell(possess, target);
            steps.after(Step.possess, 30.seconds);
            break;
        }
    }

    void on(ref CreatureContext me, const ref Reset e)
    {
        steps.clear();
    }
}

/// Cannon Master Willey: pummel, knock away, shots at those out of reach, and riflemen.
@creature("boss_cannon_master_willey")
struct CannonMasterWilley
{
    enum : uint { knockAway = 10_101, pummel = 15_615, shoot = 16_496, summonRifleman = 17_279 }

    enum Step : ubyte { shoot, pummel, knock, riflemen }
    Schedule!Step steps;

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        steps.after(Step.shoot, 1.seconds);
        steps.after(Step.pummel, 7.seconds);
        steps.after(Step.knock, 11.seconds);
        steps.after(Step.riflemen, 15.seconds);
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.shoot:
            if (const target = me.randomTarget())
                if (me.distanceTo(target) > 5)
                    me.castSpell(shoot, target);
            steps.after(Step.shoot, (3000 + me.random(1000)).msecs);
            break;
        case Step.pummel:
            me.castSpell(pummel);
            steps.after(Step.pummel, 12.seconds);
            break;
        case Step.knock:
            me.castSpell(knockAway);
            steps.after(Step.knock, 14.seconds);
            break;
        case Step.riflemen:
            me.castSelf(summonRifleman);
            steps.after(Step.riflemen, 30.seconds);
            break;
        }
    }

    void on(ref CreatureContext me, const ref Reset e)
    {
        steps.clear();
    }
}

/// Maleki the Pallid: frost armor, frostbolts, ice tomb, life and mana drains.
@creature("boss_maleki_the_pallid")
struct Maleki
{
    enum : uint { frostArmor = 12_556, frostbolt = 17_503, drainLife = 17_238, drainMana = 17_243, iceTomb = 16_869 }

    enum Step : ubyte { bolt, tomb, drainLife, drainMana }
    Schedule!Step steps;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.castSelf(frostArmor, triggered: true);
    }

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        steps.after(Step.bolt, 1.msecs);
        steps.after(Step.tomb, 15.seconds);
        steps.after(Step.drainLife, 20.seconds);
        steps.after(Step.drainMana, 30.seconds);
    }

    void on(ref CreatureContext me, Step step)
    {
        const target = me.randomTarget();
        final switch (step)
        {
        case Step.bolt:
            if (target)
                me.castSpell(frostbolt, target);
            steps.after(Step.bolt, (3000 + me.random(1000)).msecs);
            break;
        case Step.tomb:
            if (target && target != me.victim)
                me.castSpell(iceTomb, target);
            steps.after(Step.tomb, (15_000 + me.random(5000)).msecs);
            break;
        case Step.drainLife:
            if (target)
                me.castSpell(drainLife, target);
            steps.after(Step.drainLife, (15_000 + me.random(5000)).msecs);
            break;
        case Step.drainMana:
            if (target)
                me.castSpell(drainMana, target);
            steps.after(Step.drainMana, (20_000 + me.random(10_000)).msecs);
            break;
        }
    }

    void on(ref CreatureContext me, const ref Reset e)
    {
        steps.clear();
        me.castSelf(frostArmor, triggered: true);
    }
}

/**
 * Grand Crusader Dathrohan: crusader's hammer and strike, holy strike, mind blast; below two fifths
 * of his health he shows himself as Balnazzar: shadow shock, psychic scream, sleep, mind control.
 */
@creature("boss_dathrohan_balnazzar")
struct Balnazzar
{
    enum : int { sayAggro = -1_329_016, sayTransform = -1_329_017, sayDeath = -1_329_018 }
    enum : uint
    {
        crusadersHammer = 17_286, crusaderStrike = 17_281, holyStrike = 17_284, transform = 17_288,
        shadowShock = 17_399,
        mindBlast = 17_287, psychicScream = 13_704, sleep = 12_098, mindControl = 15_690,
    }

    enum Step : ubyte { hammer, strike, mindBlast, holyStrike, shock, scream, sleep, control }
    Schedule!Step steps;
    bool transformed;

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        me.say(sayAggro);
        steps.after(Step.hammer, 8.seconds);
        steps.after(Step.strike, 12.seconds);
        steps.after(Step.mindBlast, 6.seconds);
        steps.after(Step.holyStrike, 18.seconds);
    }

    void on(ref CreatureContext me, const ref Damaged e)
    {
        if (!transformed && e.after < 40 && me.castSelf(transform) == ActionResult.ok)
        {
            transformed = true;
            me.changeEntry(balnazzar);
            me.say(sayTransform);
            me.restoreEquipment();
            steps.clear();
            steps.after(Step.mindBlast, 6.seconds);
            steps.after(Step.shock, 4.seconds);
            steps.after(Step.scream, 16.seconds);
            steps.after(Step.sleep, 20.seconds);
            steps.after(Step.control, 10.seconds);
        }
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.hammer:
            me.castSpell(crusadersHammer);
            steps.after(Step.hammer, 12.seconds);
            break;
        case Step.strike:
            me.castSpell(crusaderStrike);
            steps.after(Step.strike, 15.seconds);
            break;
        case Step.mindBlast:
            me.castSpell(mindBlast);
            steps.after(Step.mindBlast, (15_000 + me.random(5000)).msecs);
            break;
        case Step.holyStrike:
            me.castSpell(holyStrike);
            steps.after(Step.holyStrike, 15.seconds);
            break;
        case Step.shock:
            me.castSpell(shadowShock);
            steps.after(Step.shock, 11.seconds);
            break;
        case Step.scream:
            if (const target = me.randomTarget())
                me.castSpell(psychicScream, target);
            steps.after(Step.scream, 20.seconds);
            break;
        case Step.sleep:
            if (const target = me.randomTarget())
                me.castSpell(sleep, target);
            steps.after(Step.sleep, 15.seconds);
            break;
        case Step.control:
            me.castSpell(mindControl);
            steps.after(Step.control, 15.seconds);
            break;
        }
    }

    void on(ref CreatureContext me, const ref Reset e)
    {
        steps.clear();
        if (transformed)
            me.changeEntry(dathrohan);
        transformed = false;
    }

    void on(ref CreatureContext me, const ref Died e)
    {
        steps.clear();
        me.say(sayDeath);
    }
}

/// The blaster of Egan's quest ("The Restless Souls") and what it does to Stratholme's spirits.
enum : uint { eganBlaster = 17_368, soulFreed = 17_370, summonFreedSoul = 17_408, restlessSoul = 11_122,
    freedSoul = 11_136 }

/**
 * A Restless Soul: struck by Egan's Blaster from one on "The Restless Souls" (quest 5282), it is
 * freed a moment later (a Freed Soul for a minute), and the one who freed it is credited.
 */
@creature("mob_restless_soul")
struct RestlessSoul
{
    enum uint quest = 5282;
    enum int sayZapped1 = -1_329_000;
    enum Step : ubyte { free }
    Schedule!Step steps;
    EntityRef tagger;

    void on(ref CreatureContext me, const ref SpellHit e)
    {
        if (tagger || e.spell != eganBlaster || !e.caster.isPlayer
            || me.questStatus(e.caster, quest) != QuestProgress.incomplete)
            return;
        tagger = e.caster;
        steps.after(Step.free, 1.seconds);
    }

    void on(ref CreatureContext me, Step step)
    {
        me.changeEntry(freedSoul);
        me.despawn(60_000);
        const pick = me.random(7);
        if (pick < 4)
            me.say(sayZapped1 - cast(int) pick);
        me.killCredit(tagger, restlessSoul);
    }
}

/// A Spectral or Ghostly Citizen: struck by Egan's Blaster, its soul is freed and it is gone.
@creature("mobs_spectral_ghostly_citizen")
struct SpectralCitizen
{
    enum uint incorporealDefense = 16_331;
    enum Step : ubyte { gone }
    Schedule!Step steps;
    bool tagged;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.castSelf(incorporealDefense, triggered: true);
    }

    void on(ref CreatureContext me, const ref SpellHit e)
    {
        if (tagged || e.spell != eganBlaster)
            return;
        tagged = true;
        me.castSelf(soulFreed);
        me.combatMovement(on: false);
        me.melee(on: false);
        steps.after(Step.gone, 2.seconds);
    }

    void on(ref CreatureContext me, Step step)
    {
        me.castSelf(summonFreedSoul, triggered: true);
        me.despawn();
    }
}

static if (isTbc)
{
/**
 * The Five of the Silver Hand (`boss_silver_hand_bosses`, 2.4.3): Gregor the Justiciar, Cathela the Seeker, Nemas the
 * Arbiter, Aelmar the Vanquisher and Vicar Hieronymus, whom the world DB's event 11206 (Douse Eternal Flame, 31497, the
 * Extinguishing Mixture used at the Alonsus Chapel's eternal flame) brings one by one to the chapel, Aurius turned on
 * the Blood Knight beside them. Gregor casts Hammer of Justice, Hammer of Wrath and Holy Shock at any foe; Cathela Holy
 * Shield and Redoubt on herself; Aelmar Judgement of Command at his foe; the Vicar Blessing of Light and Holy Light on
 * the most hurt of the five within ten yards, himself too; Nemas only fights. The last of them slain (none of the five
 * left alive near), the chapel's protection is gone: True Masters of the Light's credit ([PH] Invis Paladin Quest
 * Credit, 17915) for the players of the copy.
 *
 * Sources: CMaNGOS-tbc's boss_order_of_silver_hand.cpp (the spells, their targets and times) and
 * instance_stratholme.cpp (the count of the slain); the world DB's event 11206 and quest 9737; 2.4.3 Spell.dbc. Done
 * differently: the credit goes to each player of the copy whose quest wants it (CMaNGOS's to the killer's group, if a
 * player struck the last blow), and the five alive are looked at rather than deaths counted, so a second douse's five
 * are not mixed with the first's. Aurius's turn and fight are the world DB's (the event's faction change, his EventAI);
 * CMaNGOS's note that he, beaten, should call the five is left as the event has it.
 */
@creature("boss_silver_hand_bosses")
struct SilverHandBosses
{
    enum : uint { gregor = 17_910, cathela = 17_911, nemas = 17_912, aelmar = 17_913, vicar = 17_914,
        questCredit = 17_915 }
    enum : uint { blessingOfLight = 32_770, holyLight = 32_769 }

    static immutable Ability[] abilities = [
        { label: "hammerOfJustice", spell: 13_005, aim: Aim.random, first: span(2000), every: span(15_000),
            when: check("isGregor") },
        { label: "hammerOfWrath", spell: 32_772, aim: Aim.random, first: span(10_000), every: span(15_000),
            when: check("isGregor") },
        { label: "holyShock", spell: 32_771, aim: Aim.random, first: span(4000), every: span(7000),
            when: check("isGregor") },
        { label: "holyShield", spell: 32_777, aim: Aim.self, first: span(1000), every: span(60_000),
            when: check("isCathela") },
        { label: "redoubt", spell: 32_776, aim: Aim.self, first: span(5000), every: span(15_000),
            when: check("isCathela") },
        { label: "judgement", spell: 32_778, aim: Aim.victim, first: span(4000), every: span(9000),
            when: check("isAelmar") },
    ];
    Abilities!abilities casts;

    // own timers: the Vicar's Blessing of Light and Holy Light, on the most hurt of the five (no ability's aim is a
    // friend).
    enum Step : ubyte { blessing, heal }
    Schedule!Step steps;

    bool isGregor(ref CreatureContext me) { return me.self.entry == gregor; }
    bool isCathela(ref CreatureContext me) { return me.self.entry == cathela; }
    bool isAelmar(ref CreatureContext me) { return me.self.entry == aelmar; }

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        if (me.self.entry != vicar)
            return;
        steps.after(Step.blessing, 2.seconds);
        steps.after(Step.heal, 5.seconds);
    }

    void on(ref CreatureContext me, Step step)
    {
        const hurt = mostHurt(me);
        const spell = step == Step.blessing ? blessingOfLight : holyLight;
        if (hurt && me.castSpell(spell, hurt) == ActionResult.ok)
            steps.after(step, step == Step.blessing ? 13.seconds : 9.seconds);
        else
            steps.after(step, 1.seconds); // (nobody hurt, or a cast under way)
    }

    void on(ref CreatureContext me, const ref Reset e)
    {
        steps.clear();
    }

    void on(ref CreatureContext me, const ref Died e)
    {
        foreach (entry; gregor .. vicar + 1)
            if (me.creatureNearby(entry, 80))
                return;
        me.signalDungeon(Stratholme.Signals.trueMastersSlain);
    }

    /// The most hurt of the five within ten yards, the Vicar too; nothing if none is hurt.
    private EntityRef mostHurt(ref CreatureContext me)
    {
        EntityRef best;
        uint lowest = me.healthPercent < 100 ? me.healthPercent : 100;
        if (lowest < 100)
            best = me.self;
        foreach (entry; gregor .. vicar)
        {
            EntityRef[2] found;
            foreach (one; found[0 .. me.creaturesNearby(entry, 10, found[])])
                if (me.healthPercentOf(one) < lowest)
                {
                    lowest = me.healthPercentOf(one);
                    best = one;
                }
        }
        return best;
    }
}
}

unittest
{
    import dmangos.content.testing;

    alias self = dmangos.content.stratholme;
    auto strat = runInstance!self("instance_stratholme");
    foreach (door; [zigguratDoor1, zigguratDoor2, zigguratDoor3, zigguratDoor4, zigguratDoor5, portGauntlet,
        portSlaughter, ysidaCage])
        strat.raise(ObjectLoaded(objectRef(door)));
    strat.raise(CreatureLoaded(creatureRef(baron)));
    // The fake places everything at one spot: make it the first ziggurat's door, its acolytes there.
    foreach (spawn; 1 .. 4)
        strat.raise(CreatureLoaded(creatureRef(acolyte, spawn)));
    strat.raise(CreatureLoaded(creatureRef(abomBile, 1)));

    // Barthilas warns the Baron, and waits in the square.
    strat.raise(CreatureLoaded(creatureRef(barthilas)));
    const fought = strat.host.fought;
    strat.host.fought = EntityRef.init; // nobody fights him
    strat.raise(Signal(objectRef(gauntletGate), Stratholme.Signals.serviceGateUsed));
    assert(strat.host.done("say 10435 -1329008") && !strat.host.done("summon 10435"));
    strat.run(9000);
    assert(strat.host.times("summon 10435") == 1 && strat.host.done("despawn 10435"), "he is in the square");
    strat.raise(CreatureLoaded(creatureRef(barthilas)));
    strat.run(2000);
    assert(strat.host.times("summon 10435") == 1, "his gate loaded again: still the one");
    strat.host.fought = fought;

    // The run.
    strat.raise(Signal(objectRef(gauntletGate), Stratholme.Signals.gauntletGateUsed));
    assert(strat.host.done("say 10440 -1329009") && strat.host.done("summon 16031"));
    strat.run(35 * 60 * 1000 + 1000);
    assert(strat.host.done("say 10440 -1329010"));

    // The Baroness falls: her door opens.
    strat.raise(CreatureDied(creatureRef(baroness)));
    assert(strat.host.done("door 175380 open"));

    // The abominations slain: Ramstein; his death: the undead, then the guards; then the Baron's door.
    strat.raise(CreatureEngaged(creatureRef(abomBile, 1), playerRef));
    strat.raise(CreatureDied(creatureRef(abomBile, 1)));
    assert(strat.host.done("summon 10439") && strat.host.done("door 175405 open"));
    strat.raise(CreatureDied(creatureRef(ramstein, 1003)));
    strat.run(15_000);
    assert(strat.host.times("summon 11030") == 30 && strat.host.times("summon 10394") == 5);
    foreach (spawn; 1004 .. 1004 + 35)
    {
        strat.raise(CreatureDied(creatureRef(mindlessUndead, spawn)));
        strat.raise(CreatureDied(creatureRef(blackGuard, spawn)));
    }
    assert(strat.host.done("door 175796 open") && strat.host.done("say 10440 -1329014"));

    // The Baron dies in time: Ysida is saved.
    strat.raise(CreatureDied(creatureRef(baron)));
    assert(strat.host.done("credit 16031") && strat.host.done("door 181071 open")
        && strat.host.done("say 16031 -1329015"));
}

unittest
{
    import dmangos.content.testing;

    alias self = dmangos.content.stratholme;
    auto soul = runCreature!self("mob_restless_soul", restlessSoul);
    soul.raise(SpellHit(playerRef, eganBlaster));
    soul.run(2000);
    assert(!soul.host.done("credit 11122"), "not on the quest: nothing");
    soul.host.progress = QuestProgress.incomplete;
    soul.raise(SpellHit(playerRef, eganBlaster));
    soul.run(2000);
    assert(soul.host.done("become 11136") && soul.host.done("credit 11122"));
}

/// A gate trap: a player at it, its portcullises drop, thirty plagued critters swarm, and in twenty seconds
/// they open again; it does not spring again until it has rearmed.
unittest
{
    import dmangos.content.testing;

    alias self = dmangos.content.stratholme;
    auto strat = runInstance!self("instance_stratholme");
    foreach (gate; Stratholme.gateTrapGates[0])
        strat.raise(ObjectLoaded(objectRef(gate)));
    strat.run(1000);
    assert(!strat.host.done("door 175351 closed"), "nobody there");
    strat.host.places[playerRef.guid] = Location(3613, -3336, 124);
    strat.run(500);
    assert(strat.host.done("door 175351 closed") && strat.host.done("door 175350 closed"));
    strat.run(2000);
    assert(strat.host.times("summon 10441") == 30, "the swarm (the fake's dice: rats)");
    strat.run(18_000);
    assert(strat.host.done("door 175351 open") && strat.host.done("door 175350 open"));
    strat.run(10_000);
    assert(strat.host.times("door 175351 closed") == 1, "not again until it rearms");
}
