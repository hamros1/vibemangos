/// Karazhan (map 532): the copy, Attumen the Huntsman and Midnight, Moroes and his guests, Maiden of Virtue, and the
/// Servants' Quarters' three hunters.
///
/// Facts from CMaNGOS-tbc's `instance_karazhan`, `boss_midnight`, `boss_moroes` and `boss_maiden_of_virtue`, checked
/// against OregonCore's, and 2.4.3's Spell.dbc (each spell below is there, and in 3.3.5a's). The bosses' own spell
/// rotations are the world database's spell lists (Attumen 1555001 and mounted 1615201, Midnight 1615101 and 1615102:
/// Summon Attumen at 95%, Mount at 25%, Maiden 1645701); what is here is what the lists cannot say.
/// - The copy's eleven encounters keep CMaNGOS's order. The Opera's play is drawn when the first player enters and
///   kept. Its stage doors, the side entrance and the servants' access open once it is won; the Shade of Aran's
///   library door locks during his fight; Netherspite's, Malchezaar's and Nightbane's doors close while they fight.
/// - Midnight summons Attumen at 95%; Attumen fights beside her (her spell list turns to the mounting one). When
///   either is at 25%, Midnight casts Mount at Attumen, runs to him, and he becomes Attumen mounted, with the
///   higher of the two's health, who waits two seconds and then takes on the whole room. A wipe brings Midnight back.
/// - Moroes has four of his six guests, drawn once and summoned again at a wipe; the guests and he fight together.
///   Every 40 then 42 seconds he makes a random player without Garrote taunt him and vanishes; 9.5 seconds later
///   that player is garroted. Blind (the nearest non-tank without Garrote) every 30 to 35 seconds, Gouge as well,
///   Enrage under 30%. His death takes his Garrotes away.
/// - The Servants' Quarters: when all 59 of its bats, beasts, hounds and spiders are dead, one of its three hunters
///   comes (Shadikith, Rokad or Hyakiss).
///
/// Approximations: the encounters' leashes are the usual distance from home (CMaNGOS: an area each); Moroes's vanish
/// does not make him strike from behind; mounted Attumen's health is the higher of the two's percentage.
module dmangos.content.karazhan;

import std.algorithm.searching : canFind, countUntil;
import core.time : Duration;
import dmangos.scripting;
import dmangos.content.karazhanlibrary : aranTimeOver, astralFlares, chainsBroken, demonChains, kilrek, kilrekDied,
    shadowOfAran, teleportCenter, waterElemental;
import dmangos.content.karazhantop : malchezaarsAxes, netherspiteInfernal;
import dmangos.content.karazhanchess : ChessGame, ChessStep;
import dmangos.scripting.state : appended;
import dmangos.content.karazhanopera : operaActors, operaBegin, operaCue, operaDoor, operaState, wolfNow, dorothee,
    roar, tinhead, strawman, crone, bigBadWolf, grandmother, julianne, romulo;

private enum : uint
{
    attumen = 15_550, attumenMounted = 16_152, midnight = 16_151, moroes = 15_687, maiden = 16_457, curator = 15_691,
    terestian = 15_688, aran = 16_524, netherspite = 15_689, malchezaar = 15_690, nightbane = 17_225,
    shadikith = 16_180, rokad = 16_181, hyakiss = 16_179,
}
/// The copy's encounters (CMaNGOS-tbc `TYPE_*`).
enum Fight
    : ubyte { attumen, moroes, maiden, opera, curator, terestian, aran, netherspite, chess, malchezaar, nightbane }
/// Its doors and gates.
private enum : uint
{
    stageCurtain = 183_932, stageDoorLeft = 184_278, stageDoorRight = 184_279, libraryDoor = 184_517,
    massiveDoor = 185_521,
    gamesmansDoor = 184_276, gamesmansExit = 184_277, netherspaceDoor = 185_134, sideEntrance = 184_275,
    servantsAccess = 184_281, terraceDoor1 = 184_274, terraceDoor2 = 184_280,
}
private enum uint goLocked = 0x2; // GO_FLAG_LOCKED
/// The Servants' Quarters' creatures, whose deaths call a hunter.
private immutable uint[8] servants = [16_173, 16_174, 16_175, 16_178, 16_177, 16_176, 16_170, 16_171];
/// Moroes's six guests, four of whom dine with him.
private immutable uint[6] guestKinds = [17_007, 19_872, 19_873, 19_874, 19_875, 19_876];

enum Tag operaPlay = tag!"karazhan.opera_play", operaChoose = tag!"karazhan.opera_choose",
    mountAt = tag!"karazhan.mount_at", evadeTogether =
    tag!"karazhan.evade_together", mountedHealth = tag!"karazhan.mounted_health";

@instance("instance_karazhan")
struct Karazhan
{
    EncounterState[Fight.max + 1] fights;
    ubyte play;          /// the Opera's: 1 The Wizard of Oz, 2 Red Riding Hood, 3 Romulo and Julianne
    bool hunterCalled;   /// a Servants' Quarters hunter came
    ubyte ozFallen;      /// the actors of Oz down: at four, the Crone
    bool shadowRisen;    /// (transient) the Teleport Center is Aran's shadow
    EntityRef terestianRef, centerRef; /// (transient) Terestian; Aran's Teleport Center, his shadow at time over
    @transient EntityRef midnightRef, moroesRef, attumenRef;
    @transient EntityRef[uint] doors;
    @transient EntityRef[] servantsAlive;
    uint[4] guests;           /// Moroes's four guests in this copy, drawn once
    EntityRef[4] guestRefs;
    @appended ChessGame chess; /// the chess event (`dmangos.content.karazhanchess`)
    @appended Schedule!ChessStep chessSteps;

    private static immutable Location[4] seats = [Location(-10987.086, -1884.002, 81.73, 1.352331),
        Location(-10989.889, -1882.592, 81.73, 0.932928), Location(-10979.159, -1885.326, 81.73, 2.017563),
        Location(-10976.789, -1883.946, 81.73, 2.328581)];

    /// Seats Moroes's guests: four of the six, drawn once; those not alive come again.
    private void seatGuests(ref InstanceContext copy)
    {
        if (fights[Fight.moroes] == EncounterState.done)
            return;
        if (!guests[0])
        {
            uint[6] all = guestKinds;
            foreach (i; 0 .. 4)
            {
                const pick = i + copy.random(cast(uint)(6 - i));
                const kept = all[pick];
                all[pick] = all[i];
                all[i] = kept;
                guests[i] = kept;
            }
        }
        foreach (i, entry; guests)
            if (!guestRefs[i] || !copy.alive(guestRefs[i]))
                guestRefs[i] = copy.summon(entry, seats[i]);
        copy.checkpoint();
    }

    private static int fightOf(uint entry)
    {
        switch (entry)
        {
        case attumen, attumenMounted, midnight: return Fight.attumen;
        case moroes: return Fight.moroes;
        case maiden: return Fight.maiden;
        case curator: return Fight.curator;
        case terestian: return Fight.terestian;
        case aran: return Fight.aran;
        case netherspite: return Fight.netherspite;
        case malchezaar: return Fight.malchezaar;
        case crone, bigBadWolf, julianne, romulo: return Fight.opera;
        case nightbane: return Fight.nightbane;
        default: return -1;
        }
    }

    /// The doors a fight closes while it goes on.
    private static immutable uint[][Fight.max + 1] closedDuring = [[], [], [], [], [], [], [], [massiveDoor], [],
        [netherspaceDoor], [terraceDoor1, terraceDoor2]];

    private void doorsFor(ref InstanceContext copy, Fight fight)
    {
        const state = fights[fight];
        foreach (entry; closedDuring[fight])
            if (auto door = entry in doors)
                copy.door(*door, state != EncounterState.inProgress);
        if (fight == Fight.aran)
            if (auto door = libraryDoor in doors)
                copy.objectFlags(*door, state == EncounterState.inProgress ? goLocked : 0,
                    state == EncounterState.inProgress ? 0 : goLocked);
        if (fight == Fight.chess && state == EncounterState.done)
            if (auto door = gamesmansExit in doors)
                copy.door(*door, open: true);
        if (fight == Fight.opera && state == EncounterState.done)
            foreach (entry; [stageDoorLeft, stageDoorRight, sideEntrance, servantsAccess])
                if (auto door = entry in doors)
                {
                    if (entry == stageDoorLeft || entry == stageDoorRight)
                        copy.door(*door, open: true);
                    else
                        copy.objectFlags(*door, 0, goLocked);
                }
    }

    private void set(ref InstanceContext copy, int fight, EncounterState state)
    {
        if (fight < 0 || fights[fight] == state)
            return;
        if (fight != Fight.chess && fights[fight] == EncounterState.done) // (a friendly game follows a won one)
            return;
        fights[fight] = state;
        doorsFor(copy, cast(Fight) fight);
        copy.checkpoint();
    }

    void on(ref InstanceContext copy, const ref Asked e)
    {
        if (chess.asked(copy, e.id, fights[Fight.chess]))
            return;
        if (e.id == operaPlay)
            copy.answer(play);
        else if (e.id == operaState)
            copy.answer(fights[Fight.opera]);
        else if (fightOf(e.id) >= 0) // (asked by the boss's entry)
            copy.answer(fights[fightOf(e.id)]);
    }
    void on(ref InstanceContext copy, const ref Signal e)
    {
        chessTo(copy, chess.heard(copy, e, fights[Fight.chess], chessSteps));
        // (a game master's choice of play, before the curtain: CMaNGOS's Barnes "[GM] Change event")
        if (e.id == operaChoose && e.value >= 1 && e.value <= 3 && fights[Fight.opera] != EncounterState.inProgress
            && fights[Fight.opera] != EncounterState.done)
        {
            play = cast(ubyte) e.value;
            copy.checkpoint();
        }
        else if (e.id == wolfNow && e.from)
        {
            Location at;
            if (!copy.locationOf(e.from, at))
                return;
            copy.despawn(e.from);
            if (const wolf = copy.summon(bigBadWolf, at))
                copy.signal(wolf, operaCue);
        }
        else if (e.id == aranTimeOver && centerRef)
        {
            shadowRisen = copy.changeEntry(centerRef, shadowOfAran);
            copy.zoneCombat(centerRef);
        }
        else if (e.id == operaDoor)
        {
            if (auto door = stageDoorLeft in doors)
                copy.door(*door, e.value != 0);
        }
        else if (e.id == operaBegin && fights[Fight.opera] != EncounterState.done
            && fights[Fight.opera] != EncounterState.inProgress)
            raiseCurtain(copy);
    }

    /// The play's actors and scenery, and the curtain up (CMaNGOS's `DoPrepareOperaStage`).
    private void raiseCurtain(ref InstanceContext copy)
    {
        static immutable uint[4] ozCast = [dorothee, roar, tinhead, strawman];
        static immutable Location[4] ozPlaces = [Location(-10896.65, -1757.62, 90.55, 4.86),
            Location(-10889.53, -1758.10, 90.55, 4.57), Location(-10883.84, -1758.85, 90.55, 4.53),
            Location(-10902.11, -1756.45, 90.55, 4.66)];
        enum uint twelveHours = 12 * 3600;
        ozFallen = 0;
        switch (play)
        {
        case 1:
            foreach (i, entry; ozCast)
                if (const actor = copy.summon(entry, ozPlaces[i]))
                    copy.signal(actor, operaCue);
            foreach (scenery; [183_442u, 183_496])
                copy.respawnObject(scenery, twelveHours);
            break;
        case 2: // (the Grandmother cues the Wolf herself)
            copy.summon(grandmother, Location(-10892.01, -1758.01, 90.55, 4.73));
            foreach (scenery; [183_491u, 183_493, 183_492])
                copy.respawnObject(scenery, twelveHours);
            break;
        default:
            if (const actor = copy.summon(julianne, Location(-10893.56, -1760.43, 90.55, 4.55)))
                copy.signal(actor, operaCue);
            foreach (scenery; [183_443u, 183_494, 183_495])
                copy.respawnObject(scenery, twelveHours);
            break;
        }
        if (auto curtain = stageCurtain in doors)
            copy.door(*curtain, open: true);
        set(copy, Fight.opera, EncounterState.inProgress);
    }

    void on(ref InstanceContext copy, const ref PlayerEntered e)
    {
        chess.entered(copy, e.player);
        if (play)
            return;
        play = cast(ubyte)(1 + copy.random(3));
        copy.checkpoint();
    }
    void on(ref InstanceContext copy, const ref CreatureLoaded e)
    {
        switch (e.creature.entry)
        {
        case midnight:
            if (fights[Fight.attumen] == EncounterState.done) // (she went as he mounted her: no death tells it)
                copy.despawn(e.creature);
            else
                midnightRef = e.creature;
            break;
        case moroes:
            moroesRef = e.creature;
            if (!e.summoned)
                seatGuests(copy);
            break;
        case attumen, attumenMounted: attumenRef = e.creature; break;
        case terestian:
            terestianRef = e.creature;
            if (!e.summoned)
                callKilrek(copy);
            break;
        case teleportCenter: centerRef = e.creature; break;
        case demonChains: copy.castSpell(e.creature, 30_206); break; // Demon Chains Passive
        default:
            chess.loaded(copy, e.creature);
            if (!hunterCalled && !e.summoned && servants[].canFind(e.creature.entry)
                && !servantsAlive.canFind(e.creature))
                servantsAlive ~= e.creature;
        }
    }
    void on(ref InstanceContext copy, const ref ObjectLoaded e)
    {
        chess.objectLoaded(copy, e.object, fights[Fight.chess]);
        switch (e.object.entry)
        {
        case stageCurtain, stageDoorLeft, stageDoorRight, libraryDoor, massiveDoor, gamesmansDoor, gamesmansExit,
            netherspaceDoor, sideEntrance, servantsAccess, terraceDoor1, terraceDoor2:
            doors[e.object.entry] = e.object;
            break;
        default:
            return;
        }
        if (fights[Fight.opera] == EncounterState.done)
            doorsFor(copy, Fight.opera);
        if (e.object.entry == gamesmansExit && fights[Fight.chess] == EncounterState.done)
            copy.door(e.object, open: true);
    }
    void on(ref InstanceContext copy, const ref CreatureEngaged e)
    {
        // A guest that fights brings Moroes (and through him the other guests).
        if (guestKinds[].canFind(e.creature.entry) && moroesRef && copy.alive(moroesRef))
            if (const enemy = copy.victimOf(e.creature))
                copy.attack(moroesRef, enemy);
        set(copy, fightOf(e.creature.entry), EncounterState.inProgress);
    }
    void on(ref InstanceContext copy, const ref CreatureDied e)
    {
        chessTo(copy, chess.died(copy, e.creature, fights[Fight.chess], chessSteps));
        const fight = fightOf(e.creature.entry);
        if (e.creature.entry == kilrek)
        {
            copy.sayText(e.creature, 13_582); // "Kil'rek, you wretched..." (his death)
            if (terestianRef)
                copy.signal(terestianRef, kilrekDied);
        }
        else if (e.creature.entry == demonChains && terestianRef)
            copy.signal(terestianRef, chainsBroken);
        else if (e.creature.entry == aran)
            aranGone(copy);
        else if (e.creature.entry == malchezaar)
            terraceCleared(copy);
        if ((e.creature.entry == dorothee || e.creature.entry == roar || e.creature.entry == tinhead
            || e.creature.entry == strawman) && ++ozFallen == 4)
            if (const hag = copy.summon(crone, Location(-10893.11, -1757.85, 90.55, 4.60)))
                copy.signal(hag, operaCue);
        // (Attumen alone, or mounted, ends his fight; Midnight does not die: she mounts.)
        if (fight >= 0 && e.creature.entry != midnight)
            set(copy, fight, EncounterState.done);
        const at = servantsAlive.countUntil(e.creature);
        if (at < 0 || hunterCalled)
            return;
        servantsAlive = servantsAlive[0 .. at] ~ servantsAlive[at + 1 .. $];
        if (servantsAlive.length)
            return;
        hunterCalled = true;
        callHunter(copy);
        copy.checkpoint();
    }
    void on(ref InstanceContext copy, const ref CreatureEvaded e)
    {
        // An actor that gives up ends the evening: the actors go, and Barnes may be asked again.
        if (operaActors[].canFind(e.creature.entry) && fights[Fight.opera] == EncounterState.inProgress)
        {
            EntityRef[16] found;
            foreach (kind; operaActors)
                foreach (actor; found[0 .. copy.creaturesNear(Location(-10_893, -1762, 90.55), kind, 60, found[])])
                    copy.despawn(actor);
            if (auto curtain = stageCurtain in doors)
                copy.door(*curtain, open: false);
            set(copy, Fight.opera, EncounterState.failed);
            return;
        }
        // A guest that gives up takes Moroes and the rest with it (CMaNGOS's `OnCreatureEvade`).
        if (guestKinds[].canFind(e.creature.entry) && moroesRef && copy.alive(moroesRef))
            copy.signal(moroesRef, evadeTogether);
        const fight = fightOf(e.creature.entry);
        if (fight < 0 || fights[fight] != EncounterState.inProgress)
            return;
        set(copy, fight, EncounterState.failed);
        if (fight == Fight.curator || fight == Fight.terestian || fight == Fight.aran)
            return middleFloorsWiped(copy, cast(Fight) fight);
        if (fight == Fight.malchezaar)
            return terraceCleared(copy);
        if (fight == Fight.moroes)
            seatGuests(copy);
        if (fight != Fight.attumen)
            return;
        // A wipe at the Huntsman: whoever of them is left goes, and Midnight stands at her place again.
        if (attumenRef && copy.alive(attumenRef))
            copy.despawn(attumenRef);
        if (e.creature != midnightRef && midnightRef && copy.alive(midnightRef))
            copy.signal(midnightRef, evadeTogether);
        if (midnightRef)
            copy.respawnCreature(midnightRef);
    }
    void on(ref InstanceContext copy, const ref Restored e)
    {
        // (pieces fallen in a game cut short stay dead until the board is set again)
        if (fights[Fight.chess] != EncounterState.notStarted || chess.fallen[] != [0, 0])
            chessSteps.after(ChessStep.reset, 1.seconds);
        foreach (i, ref state; fights)
            if (state == EncounterState.inProgress)
                state = EncounterState.notStarted;
        // (a game cut short: lost, the board set again; a friendly one, over)
        if (fights[Fight.chess] == EncounterState.failed)
            fights[Fight.chess] = EncounterState.notStarted;
        if (fights[Fight.chess] == EncounterState.special)
            fights[Fight.chess] = EncounterState.done;
        chess.friendlyReady = fights[Fight.chess] == EncounterState.done;
        copy.checkpoint();
    }

    void on(ref InstanceContext copy, ChessStep step)
    {
        chessTo(copy, chess.step(copy, step, fights[Fight.chess], chessSteps));
    }

    /// The chess event's new state, if it gave one.
    private void chessTo(ref InstanceContext copy, int state)
    {
        if (state >= 0)
            set(copy, Fight.chess, cast(EncounterState) state);
    }

    /// Kil'rek at Terestian's side, if he is not there.
    private void callKilrek(ref InstanceContext copy)
    {
        EntityRef[1] found;
        if (terestianRef && !copy.creaturesNear(Location(-11240.6, -1704.27, 179.32), kilrek, 60, found[]))
            copy.castSpell(terestianRef, 30_066); // Summon Imp
    }
    /// Aran's elementals go, and his shadow is a Teleport Center again.
    private void aranGone(ref InstanceContext copy)
    {
        EntityRef[8] found;
        foreach (elemental; found[0 .. copy.creaturesNear(Location(-11164.5, -1909.56, 232), waterElemental, 80,
            found[])])
            copy.despawn(elemental);
        if (centerRef && shadowRisen)
            copy.changeEntry(centerRef, teleportCenter);
        shadowRisen = false;
    }
    /// Malchezaar's infernals and axes go, at his death or a wipe.
    private void terraceCleared(ref InstanceContext copy)
    {
        EntityRef[32] found;
        foreach (kind; [netherspiteInfernal, malchezaarsAxes])
            foreach (it; found[0 .. copy.creaturesNear(Location(-10926.3, -2011.54, 275.69), kind, 100, found[])])
                copy.despawn(it);
    }
    /// A wipe at the Curator (his flares go), Terestian (Kil'rek is back) or Aran.
    private void middleFloorsWiped(ref InstanceContext copy, Fight fight)
    {
        if (fight == Fight.terestian)
            return callKilrek(copy);
        if (fight == Fight.aran)
            return aranGone(copy);
        EntityRef[16] found;
        foreach (kind; astralFlares)
            foreach (flare; found[0 .. copy.creaturesNear(Location(-11196.2, -1872.98, 153.55), kind, 80, found[])])
                copy.despawn(flare);
    }

    /// One of the Servants' Quarters' hunters, where it lurks, with its emote.
    private void callHunter(ref InstanceContext copy)
    {
        static immutable uint[3] hunters = [shadikith, rokad, hyakiss];
        static immutable Location[3] lairs = [Location(-10959.11, -1940.86, 46.19, 3.769),
            Location(-10900.01, -2085.47, 49.55, 1.343), Location(-10939.75, -2041.11, 49.55, 1.361)];
        static immutable uint[3] emotes = [12_322, 12_323, 12_324];
        const which = copy.random(3);
        const hunter = copy.summon(hunters[which], lairs[which], 2 * 3600 * 1000);
        if (hunter)
            copy.sayText(hunter, emotes[which]);
    }
}

// ---------------------------------------------------------------------------------------------------------------
// Attumen the Huntsman and Midnight
// ---------------------------------------------------------------------------------------------------------------

private enum : uint
{
    summonAttumen = 29_714, summonMounted = 29_799, mount = 29_770, smokeAttumen = 29_802, smokeMounted = 10_389,
}

@creature("boss_midnight")
struct Midnight
{
    bool mounting, called;
    void on(ref CreatureContext me, const ref Reset e) { reset(me); }
    void on(ref CreatureContext me, const ref Spawned e) { reset(me); }
    private void reset(ref CreatureContext me)
    {
        mounting = called = false;
        me.deathPrevention(on: true); // she does not die: Attumen mounts her
        me.combatMovement(on: true);
        me.melee(on: true);
        me.pauseSpellList(on: false); // (held since she set off to him)
        me.spellList(1_615_101);
    }
    void on(ref CreatureContext me, const ref CreatureCastFinished e)
    {
        if (e.spell == summonAttumen && !called)
        {
            called = true;
            me.spellList(1_615_102); // now Mount, at 25%
            me.sayText(13_439);    // "%s calls for her master!"
        }
        else if (e.spell == mount && !mounting)
            mountOn(me, me.creatureNearby(attumen, 100));
    }
    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id == mountAt && !mounting) // (from the spell: no sender)
            mountOn(me, me.creatureNearby(attumen, 100));
        else if (e.id == evadeTogether && me.inCombat)
            me.evade();
    }
    void on(ref CreatureContext me, const ref KilledUnit e)
    {
        if (called && !mounting)
            if (const huntsman = me.creatureNearby(attumen, 100))
                me.sayAs(huntsman, 15_334); // "Well done, Midnight!"
    }
    void on(ref CreatureContext me, const ref MovementDone e)
    {
        if (e.point != 1 || !mounting)
            return;
        const huntsman = me.creatureNearby(attumen, 30);
        if (!huntsman)
            return afterHim(me);
        const healthiest = me.healthPercentOf(huntsman) > me.healthPercent ? me.healthPercentOf(huntsman)
            : me.healthPercent;
        me.castAs(huntsman, summonMounted, huntsman, triggered: true);
        if (const mounted = me.creatureNearby(attumenMounted, 30))
            me.signal(mounted, mountedHealth, healthiest);
        me.despawn(huntsman);
        me.despawn();
    }
    /// He moved on before she came: after him, or (he is gone) back to the fight.
    private void afterHim(ref CreatureContext me)
    {
        Location at;
        const huntsman = me.creatureNearby(attumen, 100);
        if (huntsman && me.locationOf(huntsman, at))
            return me.moveNow(at, 1);
        mounting = false;
        me.combatMovement(on: true);
        me.melee(on: true);
        me.pauseSpellList(on: false);
    }
    private void mountOn(ref CreatureContext me, EntityRef huntsman)
    {
        if (!huntsman || !me.alive(huntsman))
            return;
        mounting = true;
        me.combatMovement(on: false);
        me.melee(on: false);
        me.pauseSpellList(on: true);
        me.sayAs(huntsman, 13_456, me.self); // "Come Midnight, let's disperse this petty rabble!"
        Location at;
        if (me.locationOf(huntsman, at))
            me.moveNow(at, 1);
    }
}

@creature("boss_attumen")
struct Attumen
{
    // own timers: mounted, he waits two seconds before he fights (no cast).
    enum Step : ubyte { engage }
    Schedule!Step steps;
    bool askedMount;
    void on(ref CreatureContext me, const ref Spawned e)
    {
        askedMount = false;
        if (me.self.entry == attumenMounted)
        {
            me.castSelf(smokeMounted, triggered: true);
            me.reactState(Reaction.passive);
            steps.after(Step.engage, 2.seconds);
            return;
        }
        me.deathPrevention(on: true); // until he mounts
        me.castSelf(smokeAttumen, triggered: true);
        static immutable uint[3] appear = [13_459, 15_378, 15_379];
        me.sayText(appear[me.random(3)]);
        me.zoneCombat();
    }
    void on(ref CreatureContext me, Step step)
    {
        me.reactState(Reaction.aggressive);
        me.zoneCombat();
        if (const nearest = me.selectTarget(Pick.nearest, PickFilter.player))
            me.attack(nearest);
    }
    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id == mountedHealth)
            me.setHealthPercent(cast(ubyte) e.value);
    }
    void on(ref CreatureContext me, const ref Damaged e)
    {
        if (me.self.entry != attumen || askedMount || !e.crossed(25))
            return;
        askedMount = true;
        if (const steed = me.creatureNearby(midnight, 100))
            me.castAs(steed, mount, me.self, triggered: true);
    }
    void on(ref CreatureContext me, const ref SpellHit e)
    {
        enum uint modDisarm = 67; // SPELL_AURA_MOD_DISARM
        if (me.hasAuraType(me.self, modDisarm))
            me.sayText(13_490); // "Weapons are merely a convenience for a warrior of my skill!"
    }
    void on(ref CreatureContext me, const ref KilledUnit e)
    {
        me.sayText(me.random(2) ? 13_460 : 15_333);
    }
    void on(ref CreatureContext me, const ref Died e)
    {
        me.sayText(13_462); // "Always knew... someday I would become... the hunted."
    }
}

/// Mount (29770): Midnight goes to the Huntsman it struck (CMaNGOS's `MidnightMount`).
@spell("spell_midnight_mount") @spellIds(mount)
struct MidnightMount
{
    void on(ref SpellContext it, const ref EffectHit e)
    {
        if (e.caster.entry == midnight && e.target.entry == attumen)
            it.signal(e.caster, mountAt);
    }
}

// ---------------------------------------------------------------------------------------------------------------
// Moroes
// ---------------------------------------------------------------------------------------------------------------

private enum
    : uint { vanish = 29_448, garrote = 37_066, blind = 34_694, gouge = 29_425, taunt = 37_017, enrage = 37_023 }

@creature("boss_moroes")
struct Moroes
{
    static immutable Ability[] abilities = [
        { label: "blind", spell: blind, aim: Aim.randomNotVictim, when: targetLacks(garrote), first: span(30_000),
          every: span(30_000, 35_000) },
        { label: "gouge", spell: gouge, first: span(21_000), every: span(30_000, 35_000) },
        { label: "enrage", spell: enrage, aim: Aim.self, when: healthBelow(30) },
    ];
    Abilities!abilities casts;
    // own timers: Vanish first makes a player without Garrote taunt him, and garrotes that one 9.5 s later.
    enum Step : ubyte { vanish, garrote }
    Schedule!Step steps;
    EntityRef garroted;
    bool vanished;

    void on(ref CreatureContext me, const ref Spawned e) { reset(me); }
    void on(ref CreatureContext me, const ref Reset e) { reset(me); }
    private void reset(ref CreatureContext me)
    {
        steps.clear();
        vanished = false;
        garroted = EntityRef.init;
        me.melee(on: true);
    }
    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        me.sayText(15_021); // "Hm, unannounced visitors. Preparations must be made..."
        steps.after(Step.vanish, 40.seconds);
        foreach (kind; guestKinds)
            if (const guest = me.creatureNearby(kind, 40))
                me.attack(guest, e.enemy);
    }
    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id == evadeTogether && me.inCombat)
            me.evade();
    }
    void on(ref CreatureContext me, const ref CreatureCastFinished e)
    {
        if (e.spell == enrage)
            me.sayText(1191); // "%s goes into a frenzy!"
    }
    void on(ref CreatureContext me, const ref AuraRemoved e)
    {
        if (e.spell != vanish || !vanished)
            return;
        vanished = false;
        me.sayText(me.random(2) ? 15_339 : 15_340); // "Now, where was I? Oh, yes..." / "You rang?"
        me.melee(on: true);
    }
    void on(ref CreatureContext me, Step step)
    {
        if (!me.inCombat)
            return;
        final switch (step)
        {
        case Step.vanish:
            if (const mark = withoutGarrote(me))
            {
                me.castAs(mark, taunt, me.self, triggered: true);
                me.castSelf(vanish, triggered: true);
                me.melee(on: false);
                vanished = true;
                garroted = mark;
                steps.after(Step.garrote, 9500.msecs);
            }
            steps.after(Step.vanish, 42.seconds);
            break;
        case Step.garrote:
            if (garroted && me.alive(garroted))
                me.castAs(garroted, garrote, garroted, triggered: true);
            break;
        }
    }
    /// A player it fights without Garrote (any player if all have it).
    private EntityRef withoutGarrote(ref CreatureContext me)
    {
        foreach (attempt; 0 .. 8)
        {
            const target = me.selectTarget(Pick.random, PickFilter.player);
            if (target && !me.hasAura(target, garrote))
                return target;
        }
        return me.selectTarget(Pick.random, PickFilter.player);
    }
    void on(ref CreatureContext me, const ref KilledUnit e)
    {
        static immutable uint[3] kills = [13_461, 15_085, 15_086];
        me.sayText(kills[me.random(3)]);
    }
    void on(ref CreatureContext me, const ref Died e)
    {
        me.sayText(15_022); // "How terribly clumsy of me."
        EntityRef[40] near;
        foreach (player; near[0 .. me.playersNear(200, near[])])
            me.removeAura(player, garrote);
    }
}

// ---------------------------------------------------------------------------------------------------------------
// Maiden of Virtue
// ---------------------------------------------------------------------------------------------------------------

@creature("boss_maiden_of_virtue")
struct MaidenOfVirtue
{
    void on(ref CreatureContext me, const ref EnteredCombat e) { me.sayText(15_079); }
    void on(ref CreatureContext me, const ref CreatureCastFinished e)
    {
        if (e.spell == 29_511) // Repentance
            me.sayText(me.random(2) ? 15_080 : 13_396);
    }
    void on(ref CreatureContext me, const ref KilledUnit e)
    {
        static immutable uint[3] kills = [15_082, 15_083, 15_084];
        me.sayText(kills[me.random(3)]);
    }
    void on(ref CreatureContext me, const ref Died e) { me.sayText(15_081); }
}
