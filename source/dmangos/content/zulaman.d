/// Zul'Aman (map 568): its gate, the timed run for the prisoners, its doors, and those who are not bosses.
///
/// Facts from CMaNGOS-tbc's `instance_zulaman`, `zulaman.cpp` and its scripts' timers and choices, its world DB (the
/// walks, in world fix 0009), TrinityCore's world DB (the Hex Lord's place: CMaNGOS-tbc's has not his spawn), 2.4.3's
/// Spell.dbc (each spell below is there) and broadcast_text (each line; the few it has not are script_text's).
/// - Harrison Jones asked walks to the Strange Gong and bangs it. In 2.4.3 five players channel together, as its
///   ritual data and 2008 accounts describe. On he walks, the
///   Massive Gate opens and the run begins (the Hex Lord's words); at its end a guardian's spear fells him, and the
///   two guardians at the gate fight ("More intruders!").
/// - The run: 20 minutes on the frame, 10 more for Akil'zon, 15 for Nalorakk; each of the four first bosses killed in
///   it frees its prisoner's cage (the Hex Lord's words on the count), at five minutes left his warning, at none his
///   last words and the prisoners not freed gone; all four in time, his words on it. Each prisoner's chest gives by
///   the place its rescue took (conditions 243-246).
/// - Doors: Akil'zon's Wind Door shut while he fights, Halazzi's temple while he does (its way out open once he died),
///   the Hex Lord's entrance open once the four died (and shut while he fights), his Wooden Door unlocked once he
///   died; the torches of the four lit as each dies; Zul'jin's Fire Door shut while he fights.
/// - The Hex Lord comes once the four died (with four of his eight at his side, the same each time), back half a
///   minute after a wipe.
/// - The Wooden Door opened: Zul'jin's words and his savages at its opener.
/// - Akil'zon's way: the Amani'shi Lookout seeing a player runs to him ("the invaders approach!"); the Tempest at his
///   stair calls eagles and warriors until it is fought; one of the way fleeing home, all again.
/// - Nalorakk's waves: each of his four guard packs, untouchable, set on those near by his words; each cleared, his
///   laugh and his run to the next; the last cleared, he can be fought. A pack fleeing home stands again.
/// - The prisoners (Tanzar, Kraz, Ashli, Harkor) call for help once their captor died; freed, they walk, find their
///   things and give them; after Zul'jin's death three of them to his terrace.
/// - Amani'shi Scouts run to a drum, beat it, and four reinforcements come from the huts.
/// - Forest Frogs freed of the curse become one of ten (two of them selling, once each a copy) who give a gift, or
///   a Mojo leaps into the freer's pocket.
/// (Not done: the eagles' and the packs' paths (none in the world DB); the trap-like props of the prisoners' walks
/// (hammer, crates, vases) left standing; Zul'jin's terrace dances. The rescued chest is named by its opening.)
module dmangos.content.zulaman;

import core.time : Duration;
import dmangos.clientversion : byVersion;
import dmangos.scripting;
import std.algorithm.searching : canFind;

enum : uint
{
    akilzon = 23_574, nalorakk = 23_576, janalai = 23_578, halazzi = 23_577, halazziTroll = 24_144, malacrass = 24_239,
    zuljin = 23_863, harrison = 24_358, harrisonHat = 24_375, lookout = 24_175, tempest = 24_549, scout = 23_586,
    tanzar = 23_790, harkor = 23_999, kraz = 24_024, ashli = 24_001, guardian = 23_597, savage = 23_889,
    invisMan = 23_746,
    worldTrigger = 22_515, reinforcement = 23_587, amaniEagle = 24_159, amaniWarrior = 24_225,
    strangeGong = 187_359, massiveGate = 186_728, windDoor = 186_858, lynxEntrance = 186_304, lynxExit = 186_303,
    hexlordEntrance = 186_305, woodenDoor = 186_306, fireDoor = 186_859,
}
private enum bool nativeGongRitual = byVersion!(0, 1, 0) != 0;
private enum uint ritualOfPower = 15_897; // send-event effect of the gong's completion spell (45217)

/// The saved fights, and the run (the prisoners' timer) first.
enum ZulAmanEncounter : ubyte { run, akilzon, nalorakk, janalai, halazzi, malacrass, zuljin }

/// The prisoners, by their captor: Nalorakk's, Jan'alai's, Halazzi's, Akil'zon's.
enum Hostage : ubyte { tanzar, kraz, ashli, harkor }
private immutable uint[4] hostageEntries = [tanzar, kraz, ashli, harkor];
private immutable uint[4] captors = [nalorakk, janalai, halazzi, akilzon];
private immutable uint[4] hostageChests = [186_648, 186_667, 186_672, 187_021]; // Trunk, Package, Bag, Satchel
private immutable uint[4] hostageCages = [187_377, 187_379, 187_380, 187_378];
private immutable uint[4] torches = [186_860, 187_036, 187_037, 187_035]; // bear, dragonhawk, lynx, eagle

enum Tag gongReady = tag!"zulaman.gong_ready";       /// Harrison at the gong (to the copy); its seal broken (to him)
enum Tag runBegins = tag!"zulaman.run_begins";       /// Harrison at the gate
enum Tag spearThrown = tag!"zulaman.spear_thrown";   /// Harrison at his end
enum Tag bearWave = tag!"zulaman.bear_wave";         /// Nalorakk's words: his pack at those near
enum Tag waveCleared = tag!"zulaman.wave_cleared";   /// to Nalorakk: the pack (value) cleared
enum Tag waveReset = tag!"zulaman.wave_reset";       /// to Nalorakk: the pack fled home
enum Tag wavesGone = tag!"zulaman.waves_gone";       /// to Nalorakk: the packs cleared before the copy was reloaded
enum Tag gauntletBegins = tag!"zulaman.gauntlet";    /// the Lookout's run (to the copy; to the Tempest)
enum Tag gauntletFought = tag!"zulaman.gauntlet_fought"; /// the Tempest fought (to the copy; to it: stop)
enum Tag storm = tag!"zulaman.storm";                /// Akil'zon's storm weather: 1 on, 0 off
enum Tag hostageCalls = tag!"zulaman.hostage_calls"; /// to a prisoner: call for help
enum Tag hostageFreed = tag!"zulaman.hostage_freed"; /// a prisoner (value) freed
enum Tag hostageGift = tag!"zulaman.hostage_gift";   /// a prisoner (value) found its things
enum Tag freedMask = tag!"zulaman.freed";            /// asked: the prisoners freed, a bit each
enum Tag toTerrace = tag!"zulaman.to_terrace";       /// to a prisoner: Zul'jin died
enum Tag addDied = tag!"zulaman.add_died";           /// to the Hex Lord: one of his died
enum Tag runState = tag!"zulaman.run";               /// asked: the run's state
enum Tag vendorFreed = tag!"zulaman.vendor";         /// the frog vendors freed (asked, a bit each; signalled)

/// The fight a boss's entry has; `run` for none.
ZulAmanEncounter fightOf(uint entry)
{
    switch (entry)
    {
    case akilzon: return ZulAmanEncounter.akilzon;
    case nalorakk: return ZulAmanEncounter.nalorakk;
    case janalai: return ZulAmanEncounter.janalai;
    case halazzi, halazziTroll: return ZulAmanEncounter.halazzi;
    case malacrass: return ZulAmanEncounter.malacrass;
    case zuljin: return ZulAmanEncounter.zuljin;
    default: return ZulAmanEncounter.run;
    }
}

/// The Hex Lord's place (TrinityCore's spawn) and his adds', each one of its pair (CMaNGOS-tbc's).
private immutable Location malacrassAt = Location(117.865f, 923.695f, 33.9725f, 1.58825f);
private immutable Location[4] addPlaces = [Location(128.4845f, 923.0428f, 33.97255f, 1.58825f),
    Location(122.6053f, 923.2454f, 33.97256f, 1.570796f), Location(111.6928f, 923.1531f, 33.97258f, 1.570796f),
    Location(105.403f, 923.3421f, 33.97259f, 1.553343f)];
private immutable uint[2][4] addPairs = [[24_240, 24_241], [24_242, 24_243], [24_244, 24_245], [24_246, 24_247]];

@instance("instance_zulaman")
struct ZulAmanCopy
{
    EncounterState[7] fights;
    ubyte minutesLeft;
    ubyte[4] rescued; // each prisoner's place in the rescue, 1-4; 0: not
    ubyte freed;      // the prisoners freed, a bit each
    ubyte addChoice;  // the Hex Lord's adds: the second of its pair, a bit each
    bool addsChosen;
    ubyte wavesCleared; // Nalorakk's packs cleared

    @transient EntityRef harrisonRef, nalorakkRef, zuljinRef, lookoutRef, malacrassRef, gongRef, woodenDoorRef;
    @transient EntityRef[4] hostages, chests, malacrassAdds, spirits;
    @transient EntityRef[2] gongGuardians;
    @transient EntityRef[string] doors; // by name
    @transient EntityRef[12] gauntlet;
    @transient ubyte gauntletCount;
    @transient bool gauntletUnderWay, gauntletDone;
    @transient EntityRef[4][4] waves;
    @transient ubyte[4] waveCount;
    @transient ubyte waveAt, waveKilled;
    @transient bool waveSent;
    @transient EntityRef[8] gongUsers;
    @transient ubyte gongUserCount;
    @transient bool gongOpen;
    @transient byte lootingHostage = -1; // whose chest is being opened (`InstanceCondition` has no source)
    @transient ubyte vendorsFreed;
    // own timers: the run's minutes; Akil'zon's and Zul'jin's doors shut five seconds into their fights; the Hex Lord
    // back half a minute after a wipe; the gate guardians' alarm two seconds after the spear; Nalorakk where
    // his packs left him, the copy reloaded; Zul'jin's spirits fading half a minute after his death; the Lookout back.
    enum Step : ubyte { minute, windDoor, fireDoor, malacrassBack, alarm, waves, spiritsFade, lookoutBack }
    Schedule!Step steps;

    private bool done(ZulAmanEncounter f) const { return fights[f] == EncounterState.done; }
    private bool fourDone() const
    {
        with (ZulAmanEncounter) return done(akilzon) && done(nalorakk) && done(janalai) && done(halazzi);
    }
    private uint bossesDone() const
    {
        uint n;
        foreach (f; ZulAmanEncounter.akilzon .. ZulAmanEncounter.malacrass)
            n += done(f);
        return n;
    }

    void on(ref InstanceContext copy, const ref Restored e)
    {
        foreach (ref fight; fights[ZulAmanEncounter.akilzon .. $])
            if (fight == EncounterState.inProgress)
                fight = EncounterState.notStarted;
        if (fights[ZulAmanEncounter.run] == EncounterState.special) // (Harrison is back at his start: the gong again)
            fights[ZulAmanEncounter.run] = EncounterState.notStarted;
        if (fights[ZulAmanEncounter.run] == EncounterState.inProgress)
        {
            copy.worldState(3104, 1);
            copy.worldState(3106, minutesLeft);
            steps.after(Step.minute, 60.seconds);
        }
        gauntletDone = done(ZulAmanEncounter.akilzon);
    }

    void on(ref InstanceContext copy, const ref PlayerEntered e)
    {
        if (fourDone() && !done(ZulAmanEncounter.malacrass) && !malacrassRef)
            spawnMalacrass(copy);
    }

    void on(ref InstanceContext copy, const ref CreatureLoaded e)
    {
        Location at;
        copy.locationOf(e.creature, at);
        const entry = e.creature.entry;
        switch (entry)
        {
        case harrison: harrisonRef = e.creature; break;
        case nalorakk:
            nalorakkRef = e.creature;
            if (wavesCleared && !done(ZulAmanEncounter.nalorakk))
                steps.after(Step.waves, 1.seconds);
            break;
        case zuljin: zuljinRef = e.creature; break;
        case 23_877, 23_878, 23_879, 23_880: // Zul'jin's spirits: lynx, bear, dragonhawk, eagle
            spirits[entry - 23_877] = e.creature;
            break;
        case lookout:
            lookoutRef = e.creature;
            addGauntlet(copy, e.creature);
            break;
        case tempest:
            if (at.z > 50)
                addGauntlet(copy, e.creature);
            break;
        case 24_180, 24_179: // Protector, Wind Walker
            if (at.z > 26)
                addGauntlet(copy, e.creature);
            break;
        case guardian:
            if (at.z > 43)
            {
                gongGuardians[at.x > 130 ? 0 : 1] = e.creature; // the first throws the spear
                copy.unitFlags(e.creature, UnitFlag.immuneToPlayer);
            }
            break;
        case 23_581, 23_582, 23_580, 23_542: // Nalorakk's packs, by their height
            addToWave(copy, e.creature, at.z);
            break;
        case reinforcement, amaniEagle, amaniWarrior:
            if (e.summoned)
                if (const who = copy.anyPlayer())
                    copy.attack(e.creature, who);
            break;
        default:
            foreach (i, hostage; hostageEntries)
                if (entry == hostage)
                {
                    hostages[i] = e.creature;
                    if (fights[ZulAmanEncounter.run] == EncounterState.failed && !rescued[i])
                        copy.despawn(e.creature);
                }
        }
    }

    private void addGauntlet(ref InstanceContext copy, EntityRef creature)
    {
        if (gauntletCount < gauntlet.length && !gauntlet[0 .. gauntletCount].canFind(creature))
            gauntlet[gauntletCount++] = creature;
    }

    private void addToWave(ref InstanceContext copy, EntityRef creature, float z)
    {
        const wave = z > 10 && z < 15 ? 0 : z > 25 && z < 30 ? 1 : z > 40 && z < 41 ? 2 : z > 41 ? 3 : -1;
        if (wave < 0 || waveCount[wave] >= waves[wave].length || waves[wave][0 .. waveCount[wave]].canFind(creature))
            return;
        waves[wave][waveCount[wave]++] = creature;
        if (!done(ZulAmanEncounter.nalorakk))
            copy.unitFlags(creature, UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc);
    }

    void on(ref InstanceContext copy, const ref ObjectLoaded e)
    {
        const entry = e.object.entry;
        switch (entry)
        {
        case strangeGong:
            gongRef = e.object;
            copy.objectFlags(e.object, gongOpen ? 0 : ObjectFlag.noInteract, gongOpen ? ObjectFlag.noInteract : 0);
            break;
        case massiveGate: doors["gate"] = e.object; break;
        case windDoor: doors["wind"] = e.object; break;
        case lynxEntrance: doors["lynxIn"] = e.object; break;
        case lynxExit: doors["lynxOut"] = e.object; break;
        case hexlordEntrance: doors["hexlord"] = e.object; break;
        case fireDoor: doors["fire"] = e.object; break;
        case woodenDoor: woodenDoorRef = e.object; break;
        default:
            foreach (i; 0 .. 4)
            {
                if (entry == hostageChests[i])
                {
                    chests[i] = e.object;
                    if (!rescued[i] || i == Hostage.tanzar && !(freed & 1))
                        copy.objectFlags(e.object, ObjectFlag.noInteract);
                }
                else if (entry == torches[i])
                    doors["torch" ~ cast(char)('0' + i)] = e.object;
            }
        }
        setDoors(copy);
    }

    /// Each door as the fights have it.
    private void setDoors(ref InstanceContext copy)
    {
        void door(string name, bool open)
        {
            if (auto found = name in doors)
                copy.door(*found, open);
        }
        with (ZulAmanEncounter)
        {
            const run = fights[ZulAmanEncounter.run];
            door("gate", run != EncounterState.notStarted && run != EncounterState.special);
            if (fights[akilzon] != EncounterState.inProgress)
                door("wind", open: true);
            door("lynxIn", fights[halazzi] != EncounterState.inProgress);
            door("lynxOut", done(halazzi));
            door("hexlord", fourDone() && fights[malacrass] != EncounterState.inProgress);
            if (fights[zuljin] != EncounterState.inProgress)
                door("fire", open: true);
            foreach (i; 0 .. 4)
                door("torch" ~ cast(char)('0' + i), done(fightOf(captors[i])));
        }
        if (woodenDoorRef)
        {
            if (fights[ZulAmanEncounter.zuljin] != EncounterState.notStarted)
            {
                copy.objectFlags(woodenDoorRef, ObjectFlag.noInteract, ObjectFlag.locked);
                copy.door(woodenDoorRef, open: true);
            }
            else if (done(ZulAmanEncounter.malacrass))
                copy.objectFlags(woodenDoorRef, 0, ObjectFlag.locked);
        }
    }

    void on(ref InstanceContext copy, const ref Asked e)
    {
        if (e.id == freedMask)
            return copy.answer(freed);
        if (e.id == vendorFreed)
            return copy.answer(vendorsFreed);
        if (e.id == gauntletBegins)
            return copy.answer(gauntletUnderWay);
        if (e.id == runState)
            return copy.answer(fights[ZulAmanEncounter.run]);
        const f = fightOf(e.id);
        if (f != ZulAmanEncounter.run)
            copy.answer(fights[f]);
    }

    void on(ref InstanceContext copy, const ref InstanceCondition e)
    {
        copy.answer(lootingHostage >= 0 && rescued[lootingHostage] == e.id);
    }

    void on(ref InstanceContext copy, const ref ObjectUsedHere e)
    {
        const entry = e.object.entry;
        lootingHostage = -1;
        foreach (byte i, chest; hostageChests)
            if (entry == chest)
                lootingHostage = i;
        if (entry == strangeGong)
            return useGong(copy, e.player);
        if (entry == woodenDoor && done(ZulAmanEncounter.malacrass)
            && fights[ZulAmanEncounter.zuljin] == EncounterState.notStarted)
            openWoodenDoor(copy, e.object, e.player);
    }

    private void useGong(ref InstanceContext copy, EntityRef player)
    {
        copy.consume();
        if (!gongOpen || fights[ZulAmanEncounter.run] != EncounterState.notStarted)
            return;
        static if (nativeGongRitual)
            copy.channelRitual(player, gongRef);
        else
        {
            copy.castSpell(player, 45_222, gongRef);
            if (!gongUsers[0 .. gongUserCount].canFind(player) && gongUserCount < gongUsers.length)
                gongUsers[gongUserCount++] = player;
            if (gongUserCount >= 3)
                breakSeal(copy);
        }
    }

    static if (nativeGongRitual)
    void on(ref InstanceContext copy, const ref EventHappened e)
    {
        if (e.event == ritualOfPower && e.target == gongRef && gongOpen && e.source.isPlayer)
        {
            copy.consume();
            breakSeal(copy);
        }
    }

    private void breakSeal(ref InstanceContext copy)
    {
        fights[ZulAmanEncounter.run] = EncounterState.special;
        copy.bindPlayers();
        gongOpen = false;
        copy.objectFlags(gongRef, ObjectFlag.noInteract);
        if (harrisonRef)
            copy.signal(harrisonRef, gongReady);
        copy.checkpoint();
    }

    /// The Wooden Door opened: Zul'jin's words at its opener, his savages near at it.
    private void openWoodenDoor(ref InstanceContext copy, EntityRef door, EntityRef player)
    {
        fights[ZulAmanEncounter.zuljin] = EncounterState.special;
        setDoors(copy);
        if (!zuljinRef || copy.say(zuljinRef, -1_568_056, player) != ActionResult.ok) // "Everybody always wanna ..."
            copy.zoneYell(zuljin, -1_568_056); // (he not yet here)
        Location at;
        copy.locationOf(door, at);
        EntityRef[64] found;
        foreach (one; found[0 .. copy.creaturesNear(at, savage, 200, found[])])
            copy.attack(one, player);
        copy.checkpoint();
    }

    void on(ref InstanceContext copy, const ref Signal e)
    {
        if (e.id == gongReady)
        {
            gongOpen = true;
            if (gongRef)
                copy.objectFlags(gongRef, 0, ObjectFlag.noInteract);
        }
        else if (e.id == runBegins)
            beginRun(copy);
        else if (e.id == spearThrown)
        {
            foreach (one; gongGuardians)
                if (one)
                    copy.unitFlags(one, UnitFlag.immuneToPlayer, set: false);
            steps.after(Step.alarm, 2.seconds);
        }
        else if (e.id == bearWave)
            sendWave(copy);
        else if (e.id == gauntletBegins)
            beginGauntlet(copy);
        else if (e.id == gauntletFought)
            gauntletSignal(copy, gauntletFought);
        else if (e.id == storm)
            copy.weather(e.value ? 1 : 0, e.value ? 0.6f : 0);
        else if (e.id == hostageFreed && e.value >= 0 && e.value < 4)
        {
            freed |= 1 << e.value;
            copy.checkpoint();
        }
        else if (e.id == hostageGift && e.value == Hostage.tanzar && chests[Hostage.tanzar])
            copy.objectFlags(chests[Hostage.tanzar], 0, ObjectFlag.locked | ObjectFlag.noInteract);
        else if (e.id == vendorFreed)
            vendorsFreed |= cast(ubyte) e.value;
    }

    private void beginRun(ref InstanceContext copy)
    {
        if (fights[ZulAmanEncounter.run] == EncounterState.inProgress || done(ZulAmanEncounter.run))
            return;
        fights[ZulAmanEncounter.run] = EncounterState.inProgress;
        minutesLeft = 20;
        copy.zoneYell(malacrass, 23_253); // "Da spirits gonna feast today! ..."
        copy.worldState(3104, 1);
        copy.worldState(3106, minutesLeft);
        steps.after(Step.minute, 60.seconds);
        setDoors(copy);
    }

    /// A minute of the run gone: at five left the Hex Lord's warning (by the bosses dead), at none the prisoners'
    /// end.
    private void minute(ref InstanceContext copy)
    {
        if (fights[ZulAmanEncounter.run] != EncounterState.inProgress)
            return;
        static immutable uint[4] warnings = [23_326, 23_327, 23_328, 23_329];
        if (minutesLeft == 5)
            copy.zoneYell(malacrass, warnings[bossesDone() < 4 ? bossesDone() : 3]);
        if (minutesLeft == 0)
        {
            fights[ZulAmanEncounter.run] = EncounterState.failed;
            // "Ya make a good try...", "Ya not do too bad..."
            copy.zoneYell(malacrass, copy.random(2) ? 23_335 : 23_333);
            copy.worldState(3104, 0);
            foreach (i, one; hostages)
                if (one && !rescued[i])
                    copy.despawn(one);
            return;
        }
        --minutesLeft;
        copy.worldState(3106, minutesLeft);
        steps.after(Step.minute, 60.seconds);
    }

    void on(ref InstanceContext copy, Step step)
    {
        final switch (step)
        {
        case Step.minute: return minute(copy);
        case Step.windDoor:
            if (fights[ZulAmanEncounter.akilzon] == EncounterState.inProgress)
                if (auto door = "wind" in doors)
                    copy.door(*door, open: false);
            break;
        case Step.fireDoor:
            if (fights[ZulAmanEncounter.zuljin] == EncounterState.inProgress)
                if (auto door = "fire" in doors)
                    copy.door(*door, open: false);
            break;
        case Step.malacrassBack:
            if (!done(ZulAmanEncounter.malacrass) && !malacrassRef)
                spawnMalacrass(copy);
            break;
        case Step.alarm: // the gate's guardians at all, the second one's alarm
            foreach (one; gongGuardians)
                if (one && copy.alive(one))
                    copy.zoneCombat(one);
            if (gongGuardians[1] && copy.alive(gongGuardians[1]))
                copy.sayText(gongGuardians[1], 23_252); // "More intruders! Sound da alarm!"
            break;
        case Step.spiritsFade:
            foreach (one; spirits)
                if (one && copy.alive(one))
                    copy.castSpell(one, 44_035, one); // Return to the Spirit Realm
            break;
        case Step.waves: // (at his first place his own leash would end every fight)
            if (!nalorakkRef || done(ZulAmanEncounter.nalorakk))
                return;
            copy.signal(nalorakkRef, wavesGone, wavesCleared);
            if (wavesCleared >= 4)
                copy.unitFlags(nalorakkRef, UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc, set: false);
            break;
        case Step.lookoutBack:
            copy.respawnCreature(lookoutRef);
            break;
        }
    }

    // Nalorakk's packs -------------------------------------------------------------------------------------------

    /// The pack under way, past those all dead.
    private void sendWave(ref InstanceContext copy)
    {
        while (waveAt < 4 && !waves[waveAt][0 .. waveCount[waveAt]].canFind!(one => copy.alive(one)))
            ++waveAt;
        if (waveAt >= 4) // (all dead in a copy saved before it counted them)
        {
            wavesCleared = 4;
            steps.after(Step.waves, 1.seconds);
            return;
        }
        waveSent = true;
        waveKilled = 0;
        foreach (one; waves[waveAt][0 .. waveCount[waveAt]])
            if (copy.alive(one))
            {
                copy.unitFlags(one, UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc, set: false);
                copy.zoneCombat(one);
            }
    }

    private int waveOf(EntityRef creature) const
    {
        foreach (int w; 0 .. 4)
            if (waves[w][0 .. waveCount[w]].canFind(creature))
                return w;
        return -1;
    }

    private void waveMemberDied(ref InstanceContext copy, EntityRef creature)
    {
        if (!waveSent || waveOf(creature) != waveAt)
            return;
        if (waves[waveAt][0 .. waveCount[waveAt]].canFind!(one => copy.alive(one)))
            return;
        waveSent = false;
        const cleared = waveAt++;
        wavesCleared = waveAt;
        if (nalorakkRef)
        {
            if (waveAt >= 4)
                copy.unitFlags(nalorakkRef, UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc, set: false);
            copy.signal(nalorakkRef, waveCleared, cleared);
        }
    }

    private void waveMemberEvaded(ref InstanceContext copy, EntityRef creature)
    {
        if (!waveSent || waveOf(creature) != waveAt)
            return;
        waveSent = false;
        foreach (one; waves[waveAt][0 .. waveCount[waveAt]])
        {
            if (!copy.alive(one))
                copy.respawnCreature(one);
            copy.unitFlags(one, UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc);
        }
        if (nalorakkRef)
            copy.signal(nalorakkRef, waveReset, waveAt);
    }

    // Akil'zon's way -----------------------------------------------------------------------------------------------

    private void beginGauntlet(ref InstanceContext copy)
    {
        if (gauntletUnderWay || gauntletDone || done(ZulAmanEncounter.akilzon))
            return;
        gauntletUnderWay = true;
        gauntletSignal(copy, gauntletBegins);
    }

    private void gauntletSignal(ref InstanceContext copy, uint id)
    {
        foreach (one; gauntlet[0 .. gauntletCount])
            if (one.entry == tempest && copy.alive(one))
                copy.signal(one, id);
    }

    /// One of the way fled home: all of it again, the Lookout at his post.
    private void gauntletReset(ref InstanceContext copy)
    {
        if (!gauntletUnderWay)
            return;
        gauntletUnderWay = false;
        gauntletSignal(copy, gauntletFought);
        foreach (one; gauntlet[0 .. gauntletCount])
            if (one.entry == lookout)
            {
                if (copy.alive(one)) // (still on his run)
                    copy.despawn(one);
                steps.after(Step.lookoutBack, 1.seconds);
            }
            else if (!copy.alive(one))
                copy.respawnCreature(one);
    }

    // The fights ---------------------------------------------------------------------------------------------------

    void on(ref InstanceContext copy, const ref CreatureEngaged e)
    {
        const f = fightOf(e.creature.entry);
        if (f == ZulAmanEncounter.run || done(f) || fights[f] == EncounterState.inProgress)
            return;
        fights[f] = EncounterState.inProgress;
        if (f == ZulAmanEncounter.akilzon)
            steps.after(Step.windDoor, 5.seconds);
        else if (f == ZulAmanEncounter.zuljin)
            steps.after(Step.fireDoor, 5.seconds);
        setDoors(copy);
    }

    void on(ref InstanceContext copy, const ref CreatureEvaded e)
    {
        if (gauntlet[0 .. gauntletCount].canFind(e.creature) && e.creature.entry != lookout)
            return gauntletReset(copy);
        if (waveOf(e.creature) >= 0)
            return waveMemberEvaded(copy, e.creature);
        const f = fightOf(e.creature.entry);
        if (f == ZulAmanEncounter.run || done(f))
            return;
        fights[f] = EncounterState.failed;
        setDoors(copy);
        if (f == ZulAmanEncounter.malacrass) // he and his go, and come again half a minute on
        {
            foreach (ref one; malacrassAdds)
                if (one)
                {
                    copy.despawn(one);
                    one = EntityRef.init;
                }
            copy.despawn(e.creature, 1000);
            malacrassRef = EntityRef.init;
            steps.after(Step.malacrassBack, 30.seconds);
        }
    }

    void on(ref InstanceContext copy, const ref CreatureDied e)
    {
        const entry = e.creature.entry;
        if (waveOf(e.creature) >= 0)
            return waveMemberDied(copy, e.creature);
        if (malacrassRef && malacrassAdds[].canFind(e.creature) && copy.alive(malacrassRef))
            return cast(void) copy.signal(malacrassRef, addDied);
        const f = fightOf(entry);
        if (f == ZulAmanEncounter.run || done(f))
            return;
        fights[f] = EncounterState.done;
        if (f == ZulAmanEncounter.akilzon)
            gauntletDone = true;
        foreach (i, captor; captors)
            if (fightOf(captor) == f)
                bossDied(copy, cast(Hostage) i);
        if (f == ZulAmanEncounter.malacrass)
            malacrassRef = EntityRef.init;
        if (f == ZulAmanEncounter.zuljin)
            steps.after(Step.spiritsFade, 30.seconds);
        if (f == ZulAmanEncounter.zuljin)
            foreach (i, one; hostages)
                if (one && i != Hostage.kraz && copy.alive(one))
                    copy.signal(one, toTerrace);
        setDoors(copy);
    }

    /// One of the four first bosses died: more time (Akil'zon's, Nalorakk's), its prisoner free in the run; the four
    /// dead, the Hex Lord comes.
    private void bossDied(ref InstanceContext copy, Hostage which)
    {
        if (fights[ZulAmanEncounter.run] == EncounterState.inProgress)
        {
            if (which == Hostage.harkor || which == Hostage.tanzar)
            {
                minutesLeft += which == Hostage.harkor ? 10 : 15;
                copy.worldState(3106, minutesLeft);
            }
            rescued[which] = cast(ubyte) bossesDone();
            static immutable uint[3] progress = [23_316, 23_317, 23_318];
            if (rescued[which] <= 3)
                copy.zoneYell(malacrass, progress[rescued[which] - 1]);
            if (hostages[which])
                copy.signal(hostages[which], hostageCalls);
            if (which != Hostage.tanzar && chests[which]) // (Tanzar opens his trunk himself)
                copy.objectFlags(chests[which], 0, ObjectFlag.noInteract);
        }
        if (!fourDone())
            return;
        if (fights[ZulAmanEncounter.run] == EncounterState.inProgress)
        {
            fights[ZulAmanEncounter.run] = EncounterState.done;
            copy.zoneYell(malacrass, 23_334); // "Watch now. Every offering gonna strengthen our ties ..."
            copy.worldState(3104, 0);
        }
        spawnMalacrass(copy);
    }

    /// The Hex Lord at his place with his four (each the same of its pair, chosen once).
    private void spawnMalacrass(ref InstanceContext copy)
    {
        if (!addsChosen)
        {
            foreach (i; 0 .. 4)
                if (copy.random(2))
                    addChoice |= 1 << i;
            addsChosen = true;
            copy.checkpoint();
        }
        malacrassRef = copy.summon(malacrass, malacrassAt);
        foreach (i; 0 .. 4)
            malacrassAdds[i] = copy.summon(addPairs[i][(addChoice >> i) & 1], addPlaces[i]);
    }
}

// Harrison Jones and the gate ---------------------------------------------------------------------------------------

/// His walk (CMaNGOS-tbc's script_waypoint 24358), each point's wait after it.
private immutable Location[14] harrisonPath = [Location(121.19f, 1645.62f, 42.02f), Location(132.05f, 1642.18f, 42.02f),
    Location(132.05f, 1642.18f, 42.02f), Location(127.55f, 1641.87f, 42.36f), Location(123.55f, 1640.12f, 42.36f),
    Location(121.95f, 1639.02f, 42.20f), Location(120.85f, 1637.93f, 42.37f), Location(121.07f, 1623.00f, 43.93f),
    Location(120.79f, 1609.06f, 43.49f), Location(120.79f, 1609.06f, 43.49f), Location(120.99f, 1605.89f, 43.97f),
    Location(120.70f, 1603.71f, 43.45f), Location(120.92f, 1595.82f, 43.97f), Location(120.59f, 1587.59f, 43.43f)];
private immutable ushort[14] harrisonWaits = [0, 4000, 1000, 0, 0, 0, 0, 0, 9000, 2000, 0, 0, 0, 5000];

@creature("npc_harrison_jones_za")
struct HarrisonJones
{
    ubyte at; // the point he is going to
    bool walking, waiting;
    // own timers: his walk's waits; the second guardian's walk.
    enum Step : ubyte { next }
    Schedule!Step steps;

    void on(ref CreatureContext me, const ref GossipHello e)
    {
        me.consume();
        GossipMenu menu;
        if (!walking && at == 0 && me.askDungeon(runState) == EncounterState.notStarted)
            menu.add(GossipIcon.chat, "Thanks for the concern, but we intend to explore Zul'Aman.", 100);
        me.sendGossip(e.player, 11_943, menu);
    }

    void on(ref CreatureContext me, const ref GossipSelect e)
    {
        me.consume();
        me.closeGossip(e.player);
        if (e.action != 100 || walking)
            return;
        walking = true;
        me.npcFlags(0);
        me.sayText(24_294); // "Suit yourself. At least ... of you must assist me ..."
        go(me);
    }

    private void go(ref CreatureContext me)
    {
        me.moveTo(harrisonPath[at], at + 1);
    }

    void on(ref CreatureContext me, const ref MovementDone e)
    {
        if (!walking || e.point != at + 1)
            return;
        arrived(me, at);
        if (waiting)
            return;
        if (++at >= harrisonPath.length)
            return;
        if (harrisonWaits[at - 1])
            steps.after(Step.next, harrisonWaits[at - 1].msecs);
        else
            go(me);
    }

    void on(ref CreatureContext me, Step step) { go(me); }

    /// At point `point` (from 0): its words and deeds.
    private void arrived(ref CreatureContext me, uint point)
    {
        switch (point)
        {
        case 1:
            me.sayText(24_295); // "According to my calculations, if enough of us bang the gong ..."
            if (const gong = me.objectNearby(strangeGong, 30))
                me.face(gong);
            break;
        case 2: // he bangs the gong and waits for the seal to break
            me.castSelf(45_225, triggered: true); // Banging the Gong
            me.equip(5301);
            me.signalDungeon(gongReady);
            waiting = true;
            break;
        case 6:
            me.sayText(23_241); // "I've researched this site extensively ..."
            me.changeEntry(harrisonHat);
            break;
        case 8:
            me.sayText(23_242); // "In fact, it would be best if you just stay here. ..."
            me.emoteState(69); // use standing
            break;
        case 9:
            me.emoteState(0);
            me.signalDungeon(runBegins);
            break;
        case 11, 12: // the first gate guardian to his place
            static immutable Location[2] guard = [Location(138.2242f, 1586.994f, 43.5488f),
                Location(131.8407f, 1590.247f, 43.61384f)];
            if (const spear = thrower(me))
                me.moveCreature(spear, guard[point - 11], 1, run: true);
            break;
        case 13: // the spear
            walking = false;
            if (const spear = thrower(me))
            {
                me.castAs(spear, 43_647, me.self, triggered: true); // Cosmetic - Spear Throw
                me.signalDungeon(spearThrown);
            }
            fall(me);
            break;
        default:
        }
    }

    /// The gate guardian east of the way, who throws the spear.
    private EntityRef thrower(ref CreatureContext me)
    {
        EntityRef[8] found;
        foreach (one; found[0 .. me.creaturesNearby(guardian, 40, found[])])
        {
            Location at;
            if (me.locationOf(one, at) && at.z > 43 && at.x > 130)
                return one;
        }
        return EntityRef.init;
    }

    /// Felled (CMaNGOS's Spear Throw on him: not to be touched, lying dead).
    private void fall(ref CreatureContext me)
    {
        me.unitFlags(UnitFlag.uninteractible | 0x8100);
        me.standState(StandState.dead);
    }

    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id != gongReady || !waiting)
            return;
        waiting = false;
        me.removeAura(me.self, 45_225);
        me.restoreEquipment();
        ++at;
        go(me);
    }
}

// Akil'zon's way ---------------------------------------------------------------------------------------------------

@creature("npc_amanishi_lookout")
struct AmanishiLookout
{
    static immutable Area[] areas = [around("invaders", 25, once: true, outOfCombat: true)];
    Watched!areas watched;
    bool running;

    void on(ref CreatureContext me, Arrived!"invaders" e)
    {
        if (running || me.askDungeon(akilzon) == EncounterState.done)
            return;
        running = true;
        me.sayText(22_971); // "Akil'zon, the invaders approach!"
        me.signalDungeon(gauntletBegins);
        me.walkPath(1, run: true);
    }

    void on(ref CreatureContext me, const ref WaypointReached e)
    {
        if (e.point == 11)
            me.despawn();
    }
}

@creature("npc_amanishi_tempest")
struct AmanishiTempest
{
    static immutable Ability[] abilities = [
        { label: "thunderclap", spell: 44_033, aim: Aim.self, first: span(9000), every: span(9000, 11_000) },
    ];
    Abilities!abilities casts;
    // own timers: its eagles and warriors called while the way is under way, in or out of a fight.
    enum Step : ubyte { eagles, warriors }
    Schedule!Step steps;

    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id == gauntletBegins)
        {
            steps.after(Step.eagles, 25.seconds);
            steps.after(Step.warriors, 40.seconds);
        }
        else if (e.id == gauntletFought)
            steps.clear();
    }

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        if (me.askDungeon(gauntletBegins))
            me.signalDungeon(gauntletFought);
    }

    void on(ref CreatureContext me, Step step)
    {
        if (step == Step.eagles)
        {
            foreach (i; 0 .. 5)
                me.castSelf(43_487, triggered: true); // Summon Amani Eagle
            steps.after(Step.eagles, (29_000 + me.random(24_001)).msecs);
        }
        else
        {
            foreach (i; 0 .. 2)
                me.castSelf(43_486, triggered: true); // Summon Amani'shi Warriors
            steps.after(Step.warriors, 40.seconds);
        }
    }
}

// Scouts ------------------------------------------------------------------------------------------------------------

@creature("npc_amanishi_scout")
struct AmanishiScout
{
    static immutable Ability[] abilities = [
        { label: "shoot", spell: 16_496, aim: Aim.victim, first: span(2000), every: span(4000, 5000),
          when: check("free") },
        { label: "multiShot", spell: 43_205, aim: Aim.victim, first: span(6000), every: span(20_000, 24_000),
          when: check("free") },
    ];
    Abilities!abilities casts;
    bool alarm; // to the drum and beating it
    EntityRef hut;
    // own timers: Alert Drums' beats that call (its first two and last two of ten), its end.
    enum Step : ubyte { beat, done }
    Schedule!Step steps;
    ubyte beats;

    bool free(ref CreatureContext me) { return !alarm; }

    void on(ref CreatureContext me, const ref Reset e)
    {
        alarm = false;
        steps.clear();
    }

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        me.zoneCombat();
        Location drum;
        if (!nearestTrigger(me, drumOne: true, drum))
            return;
        alarm = true;
        me.combatMovement(on: false);
        me.sayText(23_109); // "Invaders! Sound the alarm!"
        me.moveNow(drum, 1, run: true);
    }

    /// The nearest World Trigger marking a drum (or, `drumOne` false, a hut: facing past 2.7).
    private bool nearestTrigger(ref CreatureContext me, bool drumOne, out Location at, EntityRef* which = null)
    {
        EntityRef[16] found;
        float best = float.infinity;
        foreach (one; found[0 .. me.creaturesNearby(worldTrigger, 120, found[])])
        {
            Location there;
            if (!me.locationOf(one, there) || (there.orientation > 2.7f) == drumOne || me.distanceTo(one) >= best)
                continue;
            best = me.distanceTo(one);
            at = there;
            if (which)
                *which = one;
        }
        return best < float.infinity;
    }

    void on(ref CreatureContext me, const ref MovementDone e)
    {
        if (!alarm || e.point != 1)
            return;
        me.castSelf(42_177); // Alert Drums
        Location unused;
        nearestTrigger(me, drumOne: false, unused, &hut);
        beats = 0;
        steps.after(Step.beat, 500.msecs);
        steps.after(Step.done, 5.seconds);
    }

    void on(ref CreatureContext me, Step step)
    {
        if (step == Step.done)
        {
            alarm = false;
            me.combatMovement(on: true);
            return;
        }
        // Beats 1, 2, 9 and 10 call one each: a hut's trigger summons a reinforcement on one of its sides.
        ++beats;
        if (hut && (beats < 3 || beats > 8))
            me.castAs(hut, 42_180 + me.random(4), hut, triggered: true); // Summon Amani'shi Sentries
        if (beats < 10)
            steps.after(Step.beat, 500.msecs);
    }
}
