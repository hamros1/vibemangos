/// Sunwell Plateau (map 580): its fights in their order, doors, the gauntlet before the twins, the Deceiver's words,
/// the scripted watchers, and the teleports of its portals.
///
/// Facts from CMaNGOS-tbc's `instance_sunwell_plateau`, `sunwell_plateau.cpp` and `sunwell_plateauScripts.cpp` (their
/// timers and choices), its world DB (places, the gauntlet's summons), 2.4.3's Spell.dbc (each spell below is there)
/// and broadcast_text (each line, by its `script_texts` row).
/// - Kalecgos's door (the forcefield, its collisions) shut three seconds into his fight; open at its end.
/// - Brutallus's Ice Barrier: Madrigosa's to shut, his to break.
/// - Felmyst comes once Brutallus died (half a minute after his death cloud, from Madrigosa's body; at once if the
///   copy is loaded again later); her death brings Kalecgos, who opens the Fire Barrier and flies on.
/// - The gauntlet: one of the Shadowsword at the commander's ridge pulled, ten seconds on the commander's words and
///   the imps from their portal every ten seconds, a Deathbringer every fifty, all running down the path; the commander
///   dead, it ends; nobody left near, it ends and stands again.
/// - The twins' words as a player enters their hall; M'uru not there until the twins died (half a minute after a
///   wipe again); his gate shut ten seconds into his fight; Berserk on him (or Entropius) each ten minutes of it; his
///   way out open once Entropius died.
/// - Before M'uru died, the Deceiver's words to the whole plateau a minute and a half after it loaded, and each ten
///   minutes after while no fight is under way.
/// - Kil'jaeden: his Hands of the Deceiver pulled, his fight under way; all three dead, he rises from the Sunwell,
///   Kalecgos above it; a wipe, all back half a minute on; his death brings Velen's and Liadrin's farewell.
/// - A Sunblade Scout runs to a Stoned Protector and wakes it; Protectors' words.
/// (Not done: the gauntlet's guards' lines along the path; the run of four in the hall before the gauntlet (the
/// world DB has not their paths). Done in the script, as this world has it not: the gauntlet's summons (its commander
/// and imp portal still by default, world fix 0010); those of Kil'jaeden's end, out of the copy until then.)
module dmangos.content.sunwell;

import core.time : Duration;
import dmangos.scripting;
import std.algorithm.searching : canFind;

enum : uint
{
    kalecgosDragon = 24_850, sathrovarr = 24_892, kalecHuman = 24_891, brutallus = 24_882, madrigosa = 24_895,
    felmyst = 25_038, kalecOutro = 24_844, alythess = 25_166, sacrolash = 25_165, muru = 25_741, entropius = 25_840,
    kjController = 25_608, kiljaeden = 25_315, kalecKJ = 25_319, anveena = 26_046, anveenaMarker = 26_057,
    deceiver = 25_588, orbTarget = 25_640, flightLeft = 25_357, flightRight = 25_358, largeTrigger = 23_472,
    worldTrigger = 22_515, commander = 25_837, impPortal = 25_848, deathbringer = 25_485, volatileFiend = 25_851,
    portalTarget = 25_770, velen = 26_246, liadrin = 26_247, soldier = 26_259, inertPortal = 26_254,
    portalDummy = 26_251,
    riftwalker = 26_289, entropiusCore = 26_262, shieldOrb = 25_502, sinisterReflection = 25_708, demonicVapor = 25_265,
    vaporTrail = 25_267, unyieldingDead = 25_268, shadowImage = 25_214, sunbladeProtector = 25_507,
    forcefield = 188_421, collision1 = 188_523, collision2 = 188_524, iceBarrier = 188_119, fireBarrier = 188_075,
    muruGate = 187_990, muruExit = 188_118,
}

/// The four Orbs of the Blue Flight about the Sunwell.
immutable uint[4] blueOrbs = [188_115, 188_116, 187_869, 188_114];

/// The saved fights, in their order.
enum SunwellEncounter : ubyte { kalecgos, brutallus, felmyst, twins, muru, kiljaeden }

enum Tag brutallusIntro = tag!"sunwell.brutallus_intro"; /// a player at the ice (to Brutallus)
enum Tag twinsIntro = tag!"sunwell.twins_intro";         /// a player in the twins' hall (to the copy; to Alythess)
enum Tag realmBegins = tag!"sunwell.realm_begins";       /// Kalecgos fights (to Sathrovarr, to Kalec)
enum Tag ejectRealm = tag!"sunwell.eject_realm";         /// all out of the spectral realm (to the copy)
enum Tag sathBanished = tag!"sunwell.sath_banished";     /// Sathrovarr brought down (to Kalecgos)
enum Tag sathDies = tag!"sunwell.sath_dies";             /// Kalecgos freed: Sathrovarr's end (to him)
enum Tag realmLost = tag!"sunwell.realm_lost";           /// Kalec died, or Sathrovarr went home (to Kalecgos)
enum Tag kalecgosWon = tag!"sunwell.kalecgos_won";       /// Kalecgos freed (to the copy)
enum Tag realmEntered = tag!"sunwell.realm_entered";     /// a player came into the realm (to Sathrovarr)
enum Tag iceBarrierShut = tag!"sunwell.ice_shut";        /// Madrigosa's Freeze (to the copy: 1 shut, 0 broken)
enum Tag sisterDied = tag!"sunwell.sister_died";         /// one of the twins died (to the other)
enum Tag muruComes = tag!"sunwell.muru_comes";           /// the twins died (to M'uru)
enum Tag muruLost = tag!"sunwell.muru_lost";             /// Entropius came and found no one (to the copy)
enum Tag kalecReady = tag!"sunwell.kalec_ready";         /// Kalecgos above the Sunwell (to Kil'jaeden)
enum Tag orbActivate = tag!"sunwell.orb_activate";       /// Kalecgos empowers this many orbs (to the copy)
enum Tag outroBegins = tag!"sunwell.outro_begins";       /// Kil'jaeden died (to his controller)

/// Questions to the copy (`Asked`).
enum SunwellQuestion : uint { fight = 1 } /// the state of fight `value`... (asked as `fight + index`)

/// The fight of a boss's entry.
SunwellEncounter fightOf(uint entry)
{
    switch (entry)
    {
    case kalecgosDragon, sathrovarr: return SunwellEncounter.kalecgos;
    case brutallus: return SunwellEncounter.brutallus;
    case felmyst: return SunwellEncounter.felmyst;
    case alythess, sacrolash: return SunwellEncounter.twins;
    case muru, entropius: return SunwellEncounter.muru;
    case kiljaeden, deceiver: return SunwellEncounter.kiljaeden;
    default: return cast(SunwellEncounter) ubyte.max;
    }
}

/// Whether the blow `e` (told before it is taken) brings the creature, its death prevented, to its last health.
bool broughtDown(ref CreatureContext me, const ref Damaged e) { return ulong(e.amount) + 1 >= me.healthOf(me.self); }

/// Felmyst's place, where Madrigosa fell.
immutable felmystAt = Location(1463.82f, 661.212f, 19.7971f, 4.712551f);

@instance("instance_sunwell_plateau")
struct SunwellCopy
{
    EncounterState[6] fights;

    @transient EntityRef kalecgosRef, sathrovarrRef, kalecHumanRef, brutallusRef, madrigosaRef, felmystRef;
    @transient EntityRef alythessRef, sacrolashRef, muruRef, entropiusRef, controllerRef, kiljaedenRef, kalecKJRef;
    @transient EntityRef anveenaRef, markerRef, commanderRef, impPortalRef, kalecOutroRef, protectorRef;
    @transient EntityRef[string] doors; // by name
    @transient EntityRef[4] orbs, orbTargets;
    @transient bool[4] orbReady;
    @transient EntityRef[3] deceivers;
    @transient ubyte deceiversKilled;
    @transient EntityRef[48] gauntletSummons;
    @transient ubyte gauntletSummonCount;
    @transient bool gauntletOn, twinsIntroDone;
    @transient EntityRef[10] portalTargets;
    @transient ubyte portalTargetCount;
    // own timers: Kalecgos's door three seconds into his fight; Felmyst from Madrigosa's body (her fel fire a minute
    // after Brutallus's death, his cloud's time; she ten seconds on); Felmyst's outro; the gauntlet (the commander's
    // words,
    // imps each ten seconds, a Deathbringer each fifty, a look for players near each five); M'uru's gate ten seconds
    // into his fight, his Berserk each ten minutes, his return after a wipe; the Deceiver's words; Kil'jaeden's
    // return after a wipe.
    enum Step : ubyte
    {
        kalecgosDoor, felmystComes, felmystRises, felmystOutro, gauntletWords, imps, deathbringers, gauntletWatch,
            muruGateShut, muruBerserk,
        muruBack, deceiverWords, kiljaedenBack, kalecgosBack, twinsBack,
    }
    Schedule!(Step, 8) steps; // (its size is part of the saved layout: changed, saved copies start afresh)
    @transient ubyte outroStage;
    @transient bool handsBack; // the Hands slain before the copy was loaded stand again

    private bool done(SunwellEncounter f) const { return fights[f] == EncounterState.done; }

    void on(ref InstanceContext copy, const ref Restored e)
    {
        foreach (ref fight; fights)
            if (fight == EncounterState.inProgress)
                fight = EncounterState.notStarted;
    }

    void on(ref InstanceContext copy, const ref PlayerEntered e)
    {
        if (!steps.pending(Step.deceiverWords) && !done(SunwellEncounter.muru))
            steps.after(Step.deceiverWords, 90.seconds);
        // Felmyst again (the copy loaded anew since Brutallus died).
        if (done(SunwellEncounter.brutallus) && !done(SunwellEncounter.felmyst) && !felmystRef && !madrigosaRef)
            felmystRef = copy.summon(felmyst, felmystAt);
        // Kil'jaeden went with the map, his Hands' deaths did not: without them he would never rise again.
        if (!handsBack && fights[SunwellEncounter.kiljaeden] != EncounterState.inProgress
            && !done(SunwellEncounter.kiljaeden))
            copy.respawnKilled(deceiver);
        handsBack = true;
    }

    /// The portals' gossips, by `dungeon_encounter`'s ids (Entropius, summoned, leaves no death to look up).
    void on(ref InstanceContext copy, const ref InstanceCondition e)
    {
        if (e.id >= 724 && e.id < 724 + fights.length)
            copy.answer(done(cast(SunwellEncounter)(e.id - 724)));
    }

    void on(ref InstanceContext copy, const ref Asked e)
    {
        if (e.id >= SunwellQuestion.fight && e.id < SunwellQuestion.fight + fights.length)
            copy.answer(fights[e.id - SunwellQuestion.fight]);
    }

    void on(ref InstanceContext copy, const ref CreatureLoaded e)
    {
        Location at;
        copy.locationOf(e.creature, at);
        if (!e.summoned && leftAlive(e.creature.entry))
        {
            copy.despawn(e.creature);
            return;
        }
        switch (e.creature.entry)
        {
        case kalecgosDragon: kalecgosRef = e.creature; break;
        case sathrovarr: sathrovarrRef = e.creature; break;
        case kalecHuman: kalecHumanRef = e.creature; break;
        case brutallus: brutallusRef = e.creature; break;
        case madrigosa: madrigosaRef = e.creature; break;
        case felmyst: felmystRef = e.creature; break;
        case kalecOutro: kalecOutroRef = e.creature; break;
        case alythess: alythessRef = e.creature; break;
        case sacrolash: sacrolashRef = e.creature; break;
        case muru: muruRef = e.creature; break;
        case entropius: entropiusRef = e.creature; break;
        case kiljaeden: kiljaedenRef = e.creature; break;
        case kalecKJ: kalecKJRef = e.creature; break;
        case anveena: anveenaRef = e.creature; break;
        case anveenaMarker: markerRef = e.creature; break;
        case kjController:
            if (!controllerRef)
                controllerRef = e.creature;
            else
                copy.despawn(e.creature); // (the world DB has two)
            break;
        case deceiver:
            foreach (ref one; deceivers)
                if (!one || one == e.creature)
                {
                    one = e.creature;
                    break;
                }
            break;
        case orbTarget:
            foreach (i, ref one; orbTargets)
                if (!one || one == e.creature)
                {
                    one = e.creature;
                    break;
                }
            break;
        case portalTarget:
            if (portalTargetCount < portalTargets.length && !portalTargets[0 .. portalTargetCount].canFind(e.creature))
                portalTargets[portalTargetCount++] = e.creature;
            break;
        case commander:
            if (at.y < 550) // the one at the ridge, who calls the imps
                commanderRef = e.creature;
            break;
        case impPortal:
            if (at.y < 503 && at.z < 90) // the imps' portal
                impPortalRef = e.creature;
            break;
        case sunbladeProtector:
            if (at.y > 740 && at.y < 750) // the one Kalecgos's freedom wakes
                protectorRef = e.creature;
            break;
        case velen, liadrin, soldier, inertPortal, portalDummy, riftwalker, entropiusCore:
            if (!e.summoned) // (the end's: summoned then)
                copy.despawn(e.creature);
            break;
        case vaporTrail: // its shadow, for twenty seconds
            if (e.summoned)
            {
                copy.castSpell(e.creature, 45_399);
                copy.despawn(e.creature, 20_000);
            }
            break;
        case 25_703: // Brutallus Death Cloud
            copy.castSpell(e.creature, 45_212);
            break;
        case volatileFiend, deathbringer:
            if (e.summoned)
                gauntletSummoned(copy, e.creature);
            break;
        default:
        }
    }

    /// Whether a placed creature of `entry` left without dying as its fight was won: no death keeps it away.
    private bool leftAlive(uint entry) const
    {
        switch (entry)
        {
        case kalecgosDragon, kalecHuman: return done(SunwellEncounter.kalecgos);
        case muru: return done(SunwellEncounter.muru);
        case anveena: return done(SunwellEncounter.kiljaeden);
        default: return false;
        }
    }

    void on(ref InstanceContext copy, const ref ObjectLoaded e)
    {
        const entry = e.object.entry;
        switch (entry)
        {
        case forcefield: doors["forcefield"] = e.object; break;
        case collision1: doors["collision1"] = e.object; break;
        case collision2: doors["collision2"] = e.object; break;
        case iceBarrier: doors["ice"] = e.object; break;
        case fireBarrier: doors["fire"] = e.object; break;
        case muruGate: doors["muruGate"] = e.object; break;
        case muruExit: doors["muruExit"] = e.object; break;
        default:
            foreach (i, orb; blueOrbs)
                if (entry == orb)
                {
                    orbs[i] = e.object;
                    copy.objectFlags(e.object, orbReady[i] ? 0 : ObjectFlag.noInteract,
                        orbReady[i] ? ObjectFlag.noInteract : 0);
                }
            return;
        }
        setDoors(copy);
    }

    private void setDoors(ref InstanceContext copy)
    {
        void door(string name, bool open)
        {
            if (auto found = name in doors)
                copy.door(*found, open);
        }
        with (SunwellEncounter)
        {
            if (fights[kalecgos] != EncounterState.inProgress)
                foreach (name; ["forcefield", "collision1", "collision2"])
                    door(name, open: true);
            if (done(brutallus))
                door("ice", open: true);
            door("fire", done(felmyst) && (outroStage >= 4 || !steps.pending(Step.felmystOutro)));
            if (fights[muru] != EncounterState.inProgress)
                door("muruGate", open: true);
            door("muruExit", done(muru));
        }
    }

    void on(ref InstanceContext copy, const ref Signal e)
    {
        if (e.id == twinsIntro)
        {
            if (!twinsIntroDone && fights[SunwellEncounter.twins] == EncounterState.notStarted && alythessRef)
            {
                twinsIntroDone = true;
                copy.signal(alythessRef, twinsIntro);
            }
        }
        else if (e.id == ejectRealm)
            ejectAll(copy);
        else if (e.id == realmBegins)
        {
            foreach (one; [sathrovarrRef, kalecHumanRef])
                if (one)
                    copy.signal(one, realmBegins);
        }
        else if (e.id == sathBanished || e.id == realmLost)
        {
            if (kalecgosRef)
                copy.signal(kalecgosRef, e.id);
        }
        else if (e.id == sathDies)
        {
            if (sathrovarrRef)
                copy.signal(sathrovarrRef, sathDies);
        }
        else if (e.id == kalecgosWon)
        {
            setFight(copy, SunwellEncounter.kalecgos, EncounterState.done);
            if (protectorRef) // the Protector on the bridge below walks its round
            {
                copy.removeAura(protectorRef, 10_255); // Stoned
                copy.walkPath(protectorRef, 0);
            }
        }
        else if (e.id == iceBarrierShut)
        {
            if (auto ice = "ice" in doors)
                copy.door(*ice, e.value == 0);
        }
        else if (e.id == muruLost)
        {
            if (fights[SunwellEncounter.muru] == EncounterState.inProgress)
                failMuru(copy);
        }
        else if (e.id == orbActivate)
            foreach (i; 0 .. e.value)
                activateOrb(copy);
    }

    void on(ref InstanceContext copy, const ref PlayerDied e)
    {
        if (fights[SunwellEncounter.kalecgos] == EncounterState.inProgress)
            copy.removeAura(e.player, 46_021); // out of the spectral realm (its end takes the player back)
    }

    /// Every player out of the spectral realm.
    private void ejectAll(ref InstanceContext copy)
    {
        EntityRef[40] players;
        foreach (who; players[0 .. copy.players(players[])])
            copy.removeAura(who, 46_021);
    }

    void on(ref InstanceContext copy, const ref CreatureEngaged e)
    {
        const entry = e.creature.entry;
        if (gauntletRidge(copy, e.creature))
            return beginGauntlet(copy);
        const f = fightOf(entry);
        if (f > SunwellEncounter.max || done(f) || fights[f] == EncounterState.inProgress)
            return;
        if (entry == brutallus && e.enemy.entry == madrigosa)
            return; // (their fight in his intro)
        setFight(copy, f, EncounterState.inProgress);
        final switch (f)
        {
        case SunwellEncounter.kalecgos:
            steps.after(Step.kalecgosDoor, 3.seconds);
            break;
        case SunwellEncounter.muru:
            steps.after(Step.muruGateShut, 10.seconds);
            steps.after(Step.muruBerserk, 600.seconds);
            break;
        case SunwellEncounter.brutallus, SunwellEncounter.felmyst, SunwellEncounter.twins:
        case SunwellEncounter.kiljaeden:
            break;
        }
    }

    void on(ref InstanceContext copy, const ref CreatureEvaded e)
    {
        const entry = e.creature.entry;
        const f = fightOf(entry);
        if (f > SunwellEncounter.max || done(f))
            return;
        if (fights[f] != EncounterState.inProgress && f != SunwellEncounter.kiljaeden)
            return;
        if (f == SunwellEncounter.muru)
            return failMuru(copy);
        setFight(copy, f, EncounterState.failed);
        final switch (f)
        {
        case SunwellEncounter.kalecgos: // all back half a minute on
            ejectAll(copy);
            foreach (one; [kalecgosRef, sathrovarrRef, kalecHumanRef])
                if (one)
                    copy.despawn(one);
            steps.after(Step.kalecgosBack, 30.seconds);
            break;
        case SunwellEncounter.felmyst: // she again half a minute on
            if (felmystRef)
                copy.despawn(felmystRef);
            felmystRef = EntityRef.init;
            steps.after(Step.kalecgosBack, 30.seconds); // (her return shares the step: see `Step.kalecgosBack`)
            break;
        case SunwellEncounter.twins:
            foreach (one; [alythessRef, sacrolashRef])
                if (one)
                    copy.despawn(one);
            steps.after(Step.twinsBack, 30.seconds);
            break;
        case SunwellEncounter.kiljaeden:
            failKiljaeden(copy);
            break;
        case SunwellEncounter.brutallus, SunwellEncounter.muru:
            break;
        }
    }

    /// M'uru's fight lost: he, Entropius and all they called gone, he again half a minute on.
    private void failMuru(ref InstanceContext copy)
    {
        // Shadowsword Berserkers and Fury Mages, Void Sentinels, their summoners and spawn, Dark Fiends, Singularities,
        // Darkness.
        static immutable uint[8] called = [25_798, 25_799, 25_772, 25_782, 25_824, 25_744, 25_855, 25_879];
        setFight(copy, SunwellEncounter.muru, EncounterState.failed);
        foreach (one; [muruRef, entropiusRef])
            if (one)
                copy.despawn(one);
        entropiusRef = EntityRef.init;
        EntityRef[64] near;
        foreach (entry; called)
            foreach (one; near[0 .. copy.creaturesNear(Location(1816.4f, 625.9f, 69.7f), entry, 200, near[])])
                copy.despawn(one);
        steps.cancel(Step.muruBerserk);
        steps.after(Step.muruBack, 30.seconds);
    }

    void on(ref InstanceContext copy, const ref CreatureDied e)
    {
        const entry = e.creature.entry;
        if (entry == commander && e.creature == commanderRef)
            return endGauntlet(copy, standAgain: false);
        if (entry == deceiver)
        {
            if (++deceiversKilled == 3 && controllerRef)
            {
                kiljaedenRef = copy.summon(kiljaeden, Location(1699.5737f, 627.8289f, 28.400253f, 4.049164f));
                if (markerRef)
                    copy.removeAura(markerRef, 46_410); // Anveena Energy Drain
            }
            return;
        }
        const f = fightOf(entry);
        if (f > SunwellEncounter.max || done(f))
            return;
        if (f == SunwellEncounter.kalecgos && entry != sathrovarr)
            return;
        if (f == SunwellEncounter.twins && copy.alive(entry == alythess ? sacrolashRef : alythessRef))
            return;
        if (f == SunwellEncounter.muru && entry != entropius)
            return;
        if (f == SunwellEncounter.kiljaeden && entry != kiljaeden)
            return;
        if (f == SunwellEncounter.felmyst) // (before the doors: the Fire Barrier waits for Kalecgos)
        {
            outroStage = 0;
            steps.after(Step.felmystOutro, 10.seconds);
        }
        setFight(copy, f, EncounterState.done);
        switch (f)
        {
        case SunwellEncounter.brutallus:
            steps.after(Step.felmystComes, 60.seconds);
            break;
        case SunwellEncounter.twins:
            if (muruRef)
                copy.signal(muruRef, muruComes);
            break;
        case SunwellEncounter.muru:
            steps.cancel(Step.muruBerserk);
            break;
        case SunwellEncounter.kiljaeden:
            if (controllerRef)
                copy.signal(controllerRef, outroBegins);
            break;
        default:
        }
    }

    private void setFight(ref InstanceContext copy, SunwellEncounter f, EncounterState state)
    {
        fights[f] = state;
        if (state == EncounterState.inProgress)
            steps.cancel(Step.deceiverWords);
        else if (!done(SunwellEncounter.muru) && !steps.pending(Step.deceiverWords))
            steps.after(Step.deceiverWords, 600.seconds);
        setDoors(copy);
        if (state == EncounterState.done)
            copy.checkpoint();
    }

    void on(ref InstanceContext copy, Step step)
    {
        final switch (step)
        {
        case Step.kalecgosDoor:
            if (fights[SunwellEncounter.kalecgos] == EncounterState.inProgress)
                foreach (name; ["forcefield", "collision1", "collision2"])
                    if (auto door = name in doors)
                        copy.door(*door, open: false);
            break;
        case Step.felmystComes:
            if (madrigosaRef && copy.alive(madrigosaRef))
            {
                copy.castSpell(madrigosaRef, 44_885); // Summon Felblaze Pre-visual
                steps.after(Step.felmystRises, 10.seconds);
            }
            else if (!felmystRef)
                felmystRef = copy.summon(felmyst, felmystAt);
            break;
        case Step.felmystRises:
            if (madrigosaRef)
                copy.despawn(madrigosaRef);
            madrigosaRef = EntityRef.init;
            if (!felmystRef)
                felmystRef = copy.summon(felmyst, felmystAt); // (Summon Felblaze, 45069: her body's fel fire)
            break;
        case Step.felmystOutro: return felmystOutro(copy);
        case Step.gauntletWords:
            if (gauntletOn && commanderRef)
            {
                copy.say(commanderRef, -1_580_116); // "Bring forth the imps!"
                steps.after(Step.imps, 0.seconds);
                steps.after(Step.deathbringers, 0.seconds);
            }
            break;
        case Step.imps:
            if (gauntletOn && impPortalRef)
            {
                copy.castSpell(impPortalRef, 46_214); // Summon Imp
                steps.after(Step.imps, 10.seconds);
            }
            break;
        case Step.deathbringers:
            if (gauntletOn && commanderRef && copy.alive(commanderRef))
            {
                copy.castSpell(commanderRef, 46_245); // Summon Shadowsword Deathbringer
                steps.after(Step.deathbringers, 50.seconds);
            }
            break;
        case Step.gauntletWatch:
            if (!gauntletOn)
                break;
            Location at;
            if (!commanderRef || !copy.locationOf(commanderRef, at) || !anyPlayerNear(copy, at, 142))
                return endGauntlet(copy, standAgain: true);
            steps.after(Step.gauntletWatch, 5.seconds);
            break;
        case Step.muruGateShut:
            if (fights[SunwellEncounter.muru] == EncounterState.inProgress)
                if (auto gate = "muruGate" in doors)
                    copy.door(*gate, open: false);
            break;
        case Step.muruBerserk:
            if (fights[SunwellEncounter.muru] != EncounterState.inProgress)
                break;
            if (const who = entropiusRef && copy.alive(entropiusRef) ? entropiusRef : muruRef)
                copy.castSpell(who, 26_662); // Berserk
            steps.after(Step.muruBerserk, 600.seconds);
            break;
        case Step.muruBack:
            if (muruRef)
                copy.respawnCreature(muruRef);
            break;
        case Step.deceiverWords:
            if (done(SunwellEncounter.muru) || fights[].canFind(EncounterState.inProgress))
                break;
            if (fights[SunwellEncounter.kiljaeden] == EncounterState.notStarted
                || fights[SunwellEncounter.kiljaeden] == EncounterState.failed)
                // "All my plans have led to this!", ...
                copy.zoneYell(kjController, -1_580_064 - cast(int) copy.random(5));
            steps.after(Step.deceiverWords, 600.seconds);
            break;
        case Step.kiljaedenBack:
            foreach (one; deceivers)
                if (one)
                    copy.respawnCreature(one);
            if (anveenaRef)
                copy.respawnCreature(anveenaRef);
            if (markerRef)
                copy.respawnCreature(markerRef);
            break;
        case Step.kalecgosBack:
            if (fights[SunwellEncounter.felmyst] == EncounterState.failed && !felmystRef)
                felmystRef = copy.summon(felmyst, felmystAt);
            if (fights[SunwellEncounter.kalecgos] == EncounterState.failed)
                foreach (one; [kalecgosRef, sathrovarrRef, kalecHumanRef])
                    if (one)
                        copy.respawnCreature(one);
            break;
        case Step.twinsBack:
            foreach (one; [alythessRef, sacrolashRef])
                if (one)
                    copy.respawnCreature(one);
            break;
        }
    }

    private static bool anyPlayerNear(ref InstanceContext copy, Location at, float range)
    {
        EntityRef[40] players;
        foreach (who; players[0 .. copy.players(players[])])
        {
            Location there;
            if (copy.alive(who) && copy.locationOf(who, there) && there.distanceSq(at) <= range * range)
                return true;
        }
        return false;
    }

    // Felmyst's end: Kalecgos comes, mourns Madrigosa, opens the Fire Barrier and flies on.
    private void felmystOutro(ref InstanceContext copy)
    {
        switch (outroStage++)
        {
        case 0:
            kalecOutroRef = copy.summon(kalecOutro, Location(1573.1461f, 755.20245f, 99.524956f, 3.595378f));
            if (kalecOutroRef)
                copy.moveTo(kalecOutroRef, Location(1474.2347f, 624.0703f, 29.32589f), 0, run: true);
            steps.after(Step.felmystOutro, 10.seconds);
            break;
        case 1:
            if (kalecOutroRef) // "Madrigosa deserved a far better fate. ..."
                copy.say(kalecOutroRef, -1_580_043);
            steps.after(Step.felmystOutro, 5.seconds);
            break;
        case 2:
            if (kalecOutroRef)
                copy.moveTo(kalecOutroRef, Location(1511.6547f, 550.70245f, 25.510078f), 0, run: true);
            steps.after(Step.felmystOutro, 5.seconds);
            break;
        case 3:
            if (kalecOutroRef)
                copy.castSpell(kalecOutroRef, 46_650); // Open Brutallus Back Door
            setDoors(copy);
            steps.after(Step.felmystOutro, 9.seconds);
            break;
        case 4:
            if (kalecOutroRef)
            {
                copy.moveTo(kalecOutroRef, Location(1648.255f, 519.3769f, 165.8482f), 0, run: true);
                copy.despawn(kalecOutroRef, 12_000);
            }
            setDoors(copy);
            break;
        default:
        }
    }

    // The gauntlet ---------------------------------------------------------------------------------------------------

    /// Whether `creature` is one of those on the commander's ridge (whose pull begins the gauntlet).
    private bool gauntletRidge(ref InstanceContext copy, EntityRef creature)
    {
        if (done(SunwellEncounter.twins) || !done(SunwellEncounter.felmyst) || gauntletOn
            || !copy.alive(commanderRef))
            return false;
        const entry = creature.entry;
        if (entry != commander && (entry < 25_363 || entry > 25_373) && entry != 25_483 && entry != 25_484)
            return false;
        Location at, ridge;
        return copy.locationOf(creature, at) && copy.locationOf(commanderRef, ridge) && at.distanceSq(ridge) < 60 * 60;
    }

    private void beginGauntlet(ref InstanceContext copy)
    {
        gauntletOn = true;
        steps.after(Step.gauntletWords, 10.seconds);
        steps.after(Step.gauntletWatch, 5.seconds);
    }

    /// A Volatile Fiend or Deathbringer of the gauntlet: down the path, at the raid.
    private void gauntletSummoned(ref InstanceContext copy, EntityRef creature)
    {
        if (creature.entry == volatileFiend)
        {
            copy.castSpell(creature, 46_308); // Burning Winds
            copy.castSpell(creature, 45_211); // (its fire)
        }
        copy.walkPath(creature, 0, run: true);
        if (gauntletSummonCount < gauntletSummons.length)
            gauntletSummons[gauntletSummonCount++] = creature;
        else
        {
            foreach (i; 1 .. gauntletSummons.length)
                gauntletSummons[i - 1] = gauntletSummons[i];
            gauntletSummons[$ - 1] = creature;
        }
    }

    private void endGauntlet(ref InstanceContext copy, bool standAgain)
    {
        gauntletOn = false;
        steps.cancel(Step.imps);
        steps.cancel(Step.deathbringers);
        steps.cancel(Step.gauntletWords);
        steps.cancel(Step.gauntletWatch);
        if (!standAgain)
            return;
        foreach (ref one; gauntletSummons[0 .. gauntletSummonCount])
            copy.despawn(one);
        gauntletSummonCount = 0;
    }

    // Kil'jaeden -----------------------------------------------------------------------------------------------------

    private void failKiljaeden(ref InstanceContext copy)
    {
        deceiversKilled = 0;
        foreach (i, ref ready; orbReady)
        {
            ready = false;
            if (orbs[i])
                copy.objectFlags(orbs[i], ObjectFlag.noInteract);
            if (orbTargets[i])
                copy.removeAura(orbTargets[i], 45_825); // Ring of Blue Flame
        }
        foreach (one; [kiljaedenRef, kalecKJRef])
            if (one)
                copy.despawn(one);
        kiljaedenRef = kalecKJRef = EntityRef.init;
        steps.after(Step.kiljaedenBack, 30.seconds);
    }

    /// Kalecgos empowers an orb, one of those not ready at random: its ring, and it may be used.
    private void activateOrb(ref InstanceContext copy)
    {
        ubyte[4] free;
        ubyte count;
        foreach (i, ready; orbReady)
            if (!ready && orbs[i])
                free[count++] = cast(ubyte) i;
        if (!count)
            return;
        const i = free[copy.random(count)];
        orbReady[i] = true;
        copy.objectFlags(orbs[i], 0, ObjectFlag.noInteract);
        if (const target = nearestOrbTarget(copy, i))
            copy.castSpell(target, 45_825); // Ring of Blue Flame
    }

    /// The Orb Target beside orb `i`.
    private EntityRef nearestOrbTarget(ref InstanceContext copy, size_t i)
    {
        Location orbAt;
        if (!orbs[i] || !copy.locationOf(orbs[i], orbAt))
            return EntityRef.init;
        foreach (one; orbTargets)
        {
            Location at;
            if (one && copy.locationOf(one, at) && at.distanceSq(orbAt) < 5 * 5)
                return one;
        }
        return EntityRef.init;
    }

    void on(ref InstanceContext copy, const ref ObjectUsedHere e)
    {
        foreach (i, orb; orbs)
            if (orb && orb == e.object)
            {
                // Power of the Blue Flight (its spell, 45833, is the orb's own): the ring goes, the orb waits again.
                orbReady[i] = false;
                copy.objectFlags(orb, ObjectFlag.noInteract);
                if (const target = nearestOrbTarget(copy, i))
                    copy.removeAura(target, 45_825);
            }
    }
}

// Area triggers ------------------------------------------------------------------------------------------------------

/// At Brutallus's ice: his intro.
@areaTrigger("at_madrigosa")
struct AtMadrigosa
{
    void on(ref AreaTriggerContext at, const ref TriggerEntered e)
    {
        if (const boss = at.creatureNear(brutallus, e.at, 200))
            at.signal(boss, brutallusIntro);
    }
}

/// Into the twins' hall: their words.
@areaTrigger("at_sunwell_plateau")
struct AtSunwellPlateau
{
    void on(ref AreaTriggerContext at, const ref TriggerEntered e) { at.signalDungeon(twinsIntro); }
}

// The watchers -------------------------------------------------------------------------------------------------------

@creature("npc_sunblade_scout")
struct SunbladeScout
{
    static immutable Ability[] abilities = [
        { label: "sinisterStrike", spell: 46_558, aim: Aim.victim, first: span(7000, 10_000),
          every: span(10_000, 19_000) },
    ];
    Abilities!abilities casts;
    EntityRef protector;
    bool sent;

    void on(ref CreatureContext me, const ref Spawned e) { const Reset r; on(me, r); }

    void on(ref CreatureContext me, const ref Reset e)
    {
        sent = false;
        protector = EntityRef.init;
        foreach (aura; [18_950u, 42_459u, 45_769u]) // Invisibility and Stealth Detection, Dual Wield, Sunwell Radiance
            if (!me.hasAura(me.self, aura))
                me.castSelf(aura, triggered: true);
    }

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        me.zoneCombat();
        EntityRef[11] near;
        float best = float.infinity;
        foreach (one; near[0 .. me.creaturesNearby(sunbladeProtector, 150, near[])])
            if (me.hasAura(one, 10_255) && me.distanceTo(one) < best) // Stoned
            {
                best = me.distanceTo(one);
                protector = one;
            }
        if (!protector)
            return;
        sent = true;
        me.say(-1_580_111); // "Enemies spotted! Attack while I try to activate a Protector!"
        if (best <= 20)
            return wake(me);
        Location at, mine;
        me.locationOf(protector, at);
        me.locationOf(me.self, mine);
        const f = 20 / best; // to twenty yards of it
        me.moveNow(Location(at.x + (mine.x - at.x) * f, at.y + (mine.y - at.y) * f, at.z), 1, run: true);
    }

    void on(ref CreatureContext me, const ref MovementDone e)
    {
        if (e.point == 1 && sent)
            wake(me);
    }

    private void wake(ref CreatureContext me)
    {
        me.face(protector);
        me.castSpell(46_475, protector); // Activate Sunblade Protector
    }
}

@creature("npc_sunblade_protector")
struct SunbladeProtector
{
    static immutable Ability[] abilities = [
        { label: "felLightning", spell: 46_480, aim: Aim.randomPlayer, first: span(4000, 8000),
          every: span(2000, 8000) },
    ];
    Abilities!abilities casts;

    void on(ref CreatureContext me, const ref Spawned e) { const Reset r; on(me, r); }

    void on(ref CreatureContext me, const ref Reset e)
    {
        // Double Attack, Invisibility and Stealth Detection, Sunwell Radiance
        foreach (aura; [18_943u, 18_950u, 45_769u])
            if (!me.hasAura(me.self, aura))
                me.castSelf(aura, triggered: true);
    }

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        if (me.hasAura(me.self, 10_255)) // Stoned: it wakes
        {
            if (me.hasAura(me.self, 46_475))
                me.say(-1_580_113); // "Unit is now operational and attacking targets."
            me.say(-1_580_110); // "Local proximity threat detected. Exiting energy conservation mode."
            me.removeAura(me.self, 10_255);
        }
        else
            me.say(-1_580_112); // "Enemy presence detected."
        me.zoneCombat();
    }
}

/// Activate Sunblade Protector (46475): at its tick, the Protector fights.
@spell("spell_activate_sunblade_protector") @spellIds(46_475)
struct ActivateSunbladeProtector
{
    void on(ref SpellContext s, const ref AuraTickEnded e)
    {
        s.removeAura(e.target, 10_255); // Stoned
        if (const who = s.victimOf(e.caster))
            s.attack(e.target, who);
    }
}

/// The portals' teleports (46877 the Apex Point, 46879 the Witch's Sanctum, 46880 the Sunwell Plateau): its own
/// teleport on the one sent.
@spell("spell_sunwell_teleport") @spellIds(46_877, 46_879, 46_880)
struct SunwellTeleport
{
    void on(ref SpellContext s, const ref EffectHit e)
    {
        static immutable uint[3] spells = [46_881, 46_883, 46_884];
        const which = s.spellId == 46_877 ? 0 : s.spellId == 46_879 ? 1 : 2;
        s.castSpell(e.target, spells[which], e.target, triggered: true);
    }
}
