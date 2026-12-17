/**
 * Naxxramas (map 533): the copy's script (its fifteen encounters and the doors of its four quarters, the
 * eyes and portals each quarter's end opens, the Four Horsemen's chest, Sapphiron's birth and the way to
 * Kel'Thuzad), its area triggers, and the bosses: Anub'Rekhan, Grand Widow Faerlina, Maexxna and her web
 * wraps, Noth the Plaguebringer, Heigan the Unclean, Loatheb, Instructor Razuvious, Gothik the Harvester,
 * the Four Horsemen, Patchwerk, Grobbulus, Gluth, Stalagg, Feugen and Thaddius, Sapphiron and Kel'Thuzad
 * with his Guardians of Icecrown, and the Stoneskin Gargoyles, Living Poison and Diseased Maggots.
 *
 * Maexxna's Web Wrap throws up to three players to the invisible men on her walls (`npc_invible_man`), who
 * wrap them there; Kel'Thuzad dispels the shackles when more than three of his Guardians of Icecrown are
 * shackled (`event_naxxramas`, which also carries Gluth's Decimate).
 *
 * The encounter tests exercise player and creature control, Heigan's floor sections and ice-block shelter.
 * Gluth's original Decimate trigger is still under investigation.
 */
module dmangos.content.naxxramas;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;
import dmangos.scripting.encounter : where;
import dmangos.scripting.state : AppendedSince, appended;

public import dmangos.content.naxxramas_shared;
import dmangos.content.naxxramas_feats;
import dmangos.content.raidfeats;

/// The quarters' doors and what opens them, by entry.
private struct NaxxDoor
{
    uint entry;
    /// Open when: `after` is done (or none), and `during` is not under way (or none).
    byte after, during;
}

private static immutable NaxxDoor[] naxxDoors = [
    NaxxDoor(181_126, -1, NaxxEncounter.anubRekhan),           // Anub'Rekhan's door
    NaxxDoor(181_195, NaxxEncounter.anubRekhan, -1),           // his gate on
    NaxxDoor(181_235, -1, NaxxEncounter.faerlina),             // Faerlina's web
    NaxxDoor(181_167, NaxxEncounter.faerlina, -1),             // to the outer ring
    NaxxDoor(181_209, NaxxEncounter.faerlina, -1),             // before Maexxna
    NaxxDoor(181_197, -1, NaxxEncounter.maexxna),              // Maexxna's inner door
    NaxxDoor(181_200, -1, NaxxEncounter.noth),                 // Noth's entry
    NaxxDoor(181_201, NaxxEncounter.noth, -1),                 // his exit
    NaxxDoor(181_202, NaxxEncounter.noth, NaxxEncounter.heigan), // Heigan's entry
    NaxxDoor(181_496, NaxxEncounter.heigan, -1),               // the hallway past Heigan
    NaxxDoor(181_241, -1, NaxxEncounter.loatheb),              // Loatheb's door
    NaxxDoor(181_124, -1, NaxxEncounter.gothik),               // Gothik's entry gate
    NaxxDoor(goGothikCombatGate, -1, NaxxEncounter.gothik),               // his combat gate
    NaxxDoor(181_125, NaxxEncounter.gothik, -1),               // his exit
    NaxxDoor(181_119, NaxxEncounter.gothik, NaxxEncounter.fourHorsemen), // the Horsemen's door
    NaxxDoor(181_123, NaxxEncounter.patchwerk, -1),            // past Patchwerk
    NaxxDoor(181_120, NaxxEncounter.gluth, -1),                // past Gluth
    NaxxDoor(181_121, NaxxEncounter.gluth, NaxxEncounter.thaddius), // Thaddius' door
    NaxxDoor(181_225, NaxxEncounter.sapphiron, -1),            // the waterfall to Kel'Thuzad
    NaxxDoor(181_228, -1, NaxxEncounter.kelthuzad),            // Kel'Thuzad's exit
    // The eyes of each quarter, opened by its end.
    NaxxDoor(181_212, NaxxEncounter.maexxna, -1), NaxxDoor(181_233, NaxxEncounter.maexxna, -1),
    NaxxDoor(181_211, NaxxEncounter.loatheb, -1), NaxxDoor(181_231, NaxxEncounter.loatheb, -1),
    NaxxDoor(181_210, NaxxEncounter.fourHorsemen, -1), NaxxDoor(181_230, NaxxEncounter.fourHorsemen, -1),
    NaxxDoor(181_213, NaxxEncounter.thaddius, -1), NaxxDoor(181_232, NaxxEncounter.thaddius, -1),
];

/// The portals home each quarter's end opens.
private static immutable uint[4] portals = [181_575, 181_577, 181_578, 181_576];
private static immutable NaxxEncounter[4] wingEnds = [NaxxEncounter.maexxna, NaxxEncounter.loatheb,
    NaxxEncounter.fourHorsemen, NaxxEncounter.thaddius];

/// What the copy remembers: its encounters (saved in `instance.data`).
@instance("instance_naxxramas")
struct Naxxramas
{
    enum int sayThaddiusGreet = -1_533_029;
    enum uint triggerKelthuzad = 4112, triggerThaddiusDoor = 4113, triggerFaerlinaIntro = 4115,
        triggerFrostwyrmTele = 4156;
    static immutable sapphironAt = Location(3521.48f, -5234.87f, 137.626f, 4.53329f);
    static immutable constructPlatforms = Location(3479, -2964, 312);

    EncounterState[NaxxEncounter.max + 1] encounters;
    ubyte horsemenKilled; /// how many of the Four Horsemen lie dead (counted from their deaths, `horsemenSlain`)
    bool faerlinaIntroDone;

    @transient EntityRef[naxxDoors.length] doors;
    @transient EntityRef thaddius, kelthuzad, faerlina, sapphiron;
    /// The Four Horsemen and the spirits the slain left, in the order of `horsemenEntries`.
    @transient EntityRef[4] horsemen, horsemenSpirits;
    @transient bool recoveringHorsemen, respawnHorsemen, horsemenRewardDue;

    /// The events of `event_naxxramas`: Gluth's Decimate; Kel'Thuzad's guardians counted from now; a guardian shackled.
    enum uint decimateEvent = 10_495, clearShacklesEvent = 10_536, guardianShackleEvent = 10_537;
    /// How many shackled Guardians of Icecrown Kel'Thuzad lets be.
    enum ubyte maxShackles = 3;
    ubyte shackled; /// guardians that said so since the last check

    enum Step : ubyte { sapphiron, shackles, tankSwap }
    Schedule!Step steps;

    // Appended to keep earlier lockout saves readable.
    @appended EntityRef[] gothikAdds;
    @transient EntityRef gothik;
    @transient bool recoveringGothik;
    @transient float gothikDividerY = -3360.78f; // center of the combat gate in Classic-DB
    /// The ice blocks of Sapphiron's air phase (saved with his fight under way; appended after Gothik's adds).
    @AppendedSince(2) EntityRef[] iceBlocks;
    /// Kel'Thuzad's living minions and guardians while his fight is under way. They are saved in the checkpoint, not
    /// in this layout: each comes back into the list as it comes back into the world (`CreatureLoaded`).
    @transient EntityRef[] kelthuzadAdds;
    static if (isWotlk)
    {
        @AppendedSince(3) bool raidFell; /// someone died in a boss's fight this lockout (The Undying, The Immortal)
        @transient NaxxFeats feats;
    }

    private bool gothikActive() const
    {
        const state = encounters[NaxxEncounter.gothik];
        return state == EncounterState.inProgress || state == EncounterState.special;
    }

    private bool doorOpen(size_t i) const
    {
        const d = naxxDoors[i];
        if (d.after >= 0 && encounters[d.after] != EncounterState.done)
            return false;
        if (d.during == NaxxEncounter.gothik && gothikActive)
            return d.entry == goGothikCombatGate && encounters[NaxxEncounter.gothik] == EncounterState.special;
        return d.during < 0 || encounters[d.during] != EncounterState.inProgress;
    }

    private void updateDoors(ref InstanceContext copy)
    {
        foreach (i, d; doors)
            if (d)
                copy.door(d, doorOpen(i));
    }

    void on(ref InstanceContext copy, const ref ObjectLoaded e)
    {
        import std.algorithm.searching : canFind;

        foreach (i, d; naxxDoors)
            if (e.object.entry == d.entry)
            {
                doors[i] = e.object;
                if (d.entry == goGothikCombatGate)
                {
                    Location gate;
                    if (copy.locationOf(e.object, gate))
                        gothikDividerY = gate.y;
                }
                copy.door(e.object, doorOpen(i));
            }
        // A clean handoff brings the air phase's blocks in without a signal: they stay in the checkpoint.
        if (e.object.entry == goIceBlock && sapphironActive && iceBlocks.canFind(e.object))
            copy.checkpointObject(e.object);
    }

    void on(ref InstanceContext copy, const ref CreatureLoaded e)
    {
        if (horsemanLoaded(copy, e))
            return;
        switch (e.creature.entry)
        {
        case npcGothik:
            gothik = e.creature;
            break;
        case npcThaddius:
            thaddius = e.creature;
            break;
        case npcStalagg, npcFeugen:
            // The two die together. One that comes back alive with the other slain for the lockout lost its death with
            // a crash between the two deaths' writes: it dies now, or it would rise again by itself for good.
            if (copy.entryKilled(e.creature.entry == npcStalagg ? npcFeugen : npcStalagg))
                copy.signal(e.creature, NaxxSignal.addsDone, 1);
            break;
        case npcKelthuzad:
            kelthuzad = e.creature;
            if (kelthuzadActive) // a clean handoff brings him in without a signal: he stays in the checkpoint
                copy.checkpointCreature(kelthuzad);
            break;
        case npcBlizzard:
            import std.algorithm.searching : canFind;

            // His blizzards as they come, and as a handoff or the checkpoint brings them back: kept with his fight.
            if (e.summoned && sapphironActive && !blizzards.canFind(e.creature))
            {
                blizzards ~= e.creature;
                copy.checkpointCreature(e.creature);
            }
            break;
        case npcSoldierFrozen, npcUnstoppableAbom, npcSoulWeaver, npcGuardianIcecrown, npcShadowFissure:
            import std.algorithm.searching : canFind;

            // His summons as they come, and as a handoff or the checkpoint brings them back: kept with his fight.
            if (e.summoned && kelthuzadActive && !kelthuzadAdds.canFind(e.creature))
            {
                kelthuzadAdds ~= e.creature;
                copy.checkpointCreature(e.creature);
            }
            break;
        case npcFaerlina:
            faerlina = e.creature;
            break;
        case npcSapphiron:
            sapphiron = e.creature;
            if (sapphironActive) // a clean handoff brings him in without a signal: he stays in the checkpoint
                copy.checkpointCreature(sapphiron);
            break;
        default:
            break;
        }
    }

    void on(ref InstanceContext copy, const ref PlayerEntered e)
    {
        horsemenPlayerEntered(copy);
        // The portals of the quarters ended stand open; Sapphiron, once born, is there.
        foreach (i, wing; wingEnds)
            if (encounters[wing] == EncounterState.done)
                copy.respawnObject(portals[i]);
        const frostwyrm = encounters[NaxxEncounter.sapphiron];
        const sapphironHere = sapphiron && copy.alive(sapphiron);
        if ((frostwyrm == EncounterState.special || frostwyrm == EncounterState.failed) && !sapphironHere
            && !steps.pending(Step.sapphiron))
            steps.after(Step.sapphiron, 0.msecs); // born, and gone with the copy (a restart, a crash): he comes again
        else if (frostwyrm == EncounterState.inProgress && sapphironHere)
            copy.zoneCombat(sapphiron); // back in the copy (after a crash, say): back in his fight
        if (gothikActive)
        {
            if (recoveringGothik)
            {
                recoveringGothik = false;
                if (gothik && !copy.alive(copy.victimOf(gothik)))
                    copy.attack(gothik, e.player);
            }
            foreach (add; gothikAdds)
                if (copy.alive(add) && !copy.alive(copy.victimOf(add)))
                    if (const target = gothikTarget(copy, where(copy, add)))
                        copy.attack(add, target);
        }
        kelthuzadPlayerBack(copy, e.player);
    }

    /// A restore during Stalagg and Feugen's fight keeps their swap going: adds restored still fighting
    /// never enter combat again to restart it. Until a swap finds them fighting, a fresh pull restarts it.
    @transient bool tankSwapRestored;
    /// Restored with Thaddius's fight under way and his adds slain: he wakes, his fight still on.
    @transient bool thaddiusAddsSlain;

    void on(ref InstanceContext copy, const ref Restored e)
    {
        restoreHorsemen(copy);
        // Stalagg or Feugen slain with the fight still under way in the save: Thaddius's own fight, or the adds' with
        // the checkpoint after their deaths lost (their writes reached the database). Either way it goes on, his
        // door shut, and he wakes (`askThaddiusWakes`). A wipe on Thaddius (failed): he waits for nobody but the raid.
        const thaddiusFight = encounters[NaxxEncounter.thaddius];
        const addSlain = copy.entryKilled(npcStalagg) || copy.entryKilled(npcFeugen);
        thaddiusAddsSlain = addSlain && thaddiusFight == EncounterState.inProgress;
        if (thaddiusFight == EncounterState.failed && addSlain)
            encounters[NaxxEncounter.thaddius] = EncounterState.special;
        steps.cancel(Step.tankSwap);
        tankSwapRestored = encounters[NaxxEncounter.thaddius] == EncounterState.inProgress && !thaddiusAddsSlain;
        if (tankSwapRestored)
            steps.every(Step.tankSwap, 21.seconds);
        if (gothikActive)
        {
            import std.algorithm.mutation : remove;

            if (copy.entryKilled(npcGothik))
                setGothik(copy, EncounterState.done);
            else if (copy.hasSavedCreature(npcGothik))
            {
                recoveringGothik = true;
                gothikAdds = gothikAdds.remove!(add => !copy.hasSavedCreature(add));
                copy.waitForPlayer();
            }
            else
                setGothik(copy, EncounterState.failed);
        }
        restoreSapphiron(copy);
        restoreKelthuzad(copy);
    }

    private bool sapphironActive() const
    {
        return encounters[NaxxEncounter.sapphiron] == EncounterState.inProgress;
    }

    /**
     * Sapphiron's encounter in `state`. Born (`special`), he comes 22 seconds later. While his fight is under way he
     * and the ice blocks of his air phase are saved with the copy (a worker's crash resumes it, `Restored`); a
     * wipe or his death lets them go, and the blocks melt. His death is for the rest of the lockout.
     */
    private void setSapphiron(ref InstanceContext copy, EncounterState state)
    {
        const was = encounters[NaxxEncounter.sapphiron];
        if (was == EncounterState.done || (state == EncounterState.special && was != EncounterState.notStarted))
            return;
        encounters[NaxxEncounter.sapphiron] = state;
        if (state == EncounterState.special)
            steps.after(Step.sapphiron, 22.seconds);
        else if (sapphironActive)
        {
            if (sapphiron && copy.alive(sapphiron))
                copy.checkpointCreature(sapphiron);
        }
        else
        {
            if (sapphiron)
                copy.releaseCheckpointActor(sapphiron);
            meltIceBlocks(copy);
            foreach (blizzard; blizzards)
            {
                copy.releaseCheckpointActor(blizzard);
                copy.despawn(blizzard);
            }
            blizzards = null;
        }
        updateDoors(copy);
        copy.checkpoint();
    }

    /// His blizzards while his fight is under way: saved in the checkpoint, not in this layout, each back in the list
    /// as
    /// it comes back into the world (`CreatureLoaded`). His fight over, they go.
    @transient EntityRef[] blizzards;

    /// The air phase's ice blocks go (he lands, a wipe, his death), and out of the checkpoint.
    private void meltIceBlocks(ref InstanceContext copy)
    {
        foreach (block; iceBlocks)
        {
            copy.releaseCheckpointActor(block);
            copy.despawnObject(block);
        }
        iceBlocks = null;
    }

    /**
     * The copy came back from its save. Born and not come yet, his timer waits for the raid. His fight under way
     * resumes from its checkpoint when a player comes back, with the ice blocks it kept; a fight saved without him
     * (an older save) failed, and he comes again (`PlayerEntered`), as after a wipe.
     */
    private void restoreSapphiron(ref InstanceContext copy)
    {
        import std.algorithm.mutation : remove;

        const state = encounters[NaxxEncounter.sapphiron];
        if (state == EncounterState.special)
            copy.waitForPlayer();
        else if (state == EncounterState.inProgress && copy.hasSavedCreature(npcSapphiron))
        {
            iceBlocks = iceBlocks.remove!(block => !copy.hasSavedCreature(block));
            copy.waitForPlayer();
        }
        else if (state == EncounterState.inProgress)
        {
            encounters[NaxxEncounter.sapphiron] = EncounterState.failed;
            meltIceBlocks(copy);
            copy.checkpoint();
        }
    }

    private bool kelthuzadActive() const
    {
        return encounters[NaxxEncounter.kelthuzad] == EncounterState.inProgress;
    }

    /**
     * Kel'Thuzad's encounter in `state`. While it is under way he, his minions and his guardians are saved with the
     * copy: a worker's crash resumes the fight (`Restored`) in its phase, with its timers, its waves and his Chains. A
     * wipe or his death lets them go, and the minions go with it. His death is for the rest of the lockout.
     */
    private void setKelthuzad(ref InstanceContext copy, EncounterState state)
    {
        if (encounters[NaxxEncounter.kelthuzad] == EncounterState.done)
            return;
        encounters[NaxxEncounter.kelthuzad] = state;
        if (kelthuzadActive)
        {
            if (kelthuzad && copy.alive(kelthuzad))
                copy.checkpointCreature(kelthuzad);
        }
        else
        {
            if (kelthuzad)
                copy.releaseCheckpointActor(kelthuzad);
            foreach (add; kelthuzadAdds)
            {
                copy.releaseCheckpointActor(add);
                if (copy.alive(add))
                    copy.despawn(add);
            }
            kelthuzadAdds = null;
        }
        updateDoors(copy);
        copy.checkpoint();
    }

    /**
     * The copy came back from its save. His fight under way resumes from its checkpoint when a player comes back;
     * one saved without him (an older save) failed, and the trigger in his chamber begins it again. His death that
     * reached the database before the checkpoint that counts it is his death.
     */
    private void restoreKelthuzad(ref InstanceContext copy)
    {
        if (!kelthuzadActive)
            return;
        if (copy.entryKilled(npcKelthuzad))
            setKelthuzad(copy, EncounterState.done);
        else if (copy.hasSavedCreature(npcKelthuzad))
            copy.waitForPlayer();
        else
            setKelthuzad(copy, EncounterState.failed);
    }

    /// A player back in the copy (after a crash, say) during his fight: back in it, its minions after whoever is here.
    private void kelthuzadPlayerBack(ref InstanceContext copy, EntityRef player)
    {
        if (!kelthuzadActive)
            return;
        // His first phase's minions are his to send on (some idle in the alcoves by design); his later ones the copy's.
        const channelling = kelthuzad && (copy.unitFlagsOf(kelthuzad) & UnitFlag.uninteractible);
        if (!channelling)
            foreach (add; kelthuzadAdds)
                if (add.entry != npcShadowFissure && copy.alive(add) && !copy.alive(copy.victimOf(add)))
                    copy.attack(add, player);
        if (kelthuzad && copy.alive(kelthuzad))
            copy.signal(kelthuzad, NaxxSignal.kelthuzadPlayerBack, cast(int) player.guid);
    }

    /// The question whether the way to Sapphiron is open (every quarter ended).
    enum uint askFrostwyrm = 100;
    /// Whether Thaddius is to wake: his adds slain, his fight not yet begun or under way (back from a crash).

    void on(ref InstanceContext copy, const ref Asked e)
    {
        if (e.id <= NaxxEncounter.max)
            copy.answer(encounters[e.id]);
        else if (e.id == askFrostwyrm)
            copy.answer(frostwyrmOpen ? 1 : 0);
        else if (e.id == askThaddiusWakes)
            copy.answer(encounters[NaxxEncounter.thaddius] == EncounterState.special
                || (thaddiusAddsSlain && encounters[NaxxEncounter.thaddius] == EncounterState.inProgress) ? 1 : 0);
    }

    static if (isWotlk)
    {
        void on(ref InstanceContext copy, const ref PlayerDied e)
        {
            import std.algorithm.searching : canFind;

            if (encounters[NaxxEncounter.heigan] == EncounterState.inProgress)
                feats.mark(NaxxFeat.deathAtHeigan);
            if (raidFell || !(gothikActive || encounters[].canFind(EncounterState.inProgress)))
                return;
            raidFell = true;
            copy.checkpoint();
        }

        void on(ref InstanceContext copy, const ref InstanceCondition e) { feats.judge(copy, e.id, raidFell); }
    }

    void on(ref InstanceContext copy, const ref Signal e)
    {
        static if (isWotlk)
        {
            if (e.id == featMark)
                return feats.mark(e.value);
            if (e.id <= NaxxEncounter.max && e.value == EncounterState.inProgress && encounters[e.id] != e.value)
                feats.pulled(copy, cast(NaxxEncounter) e.id);
        }
        if (e.id == NaxxSignal.freezePlayer)
        {
            // The block stands until he lands (`clearIceBlocks`): his breath, held for the raid's return after a
            // crash, must find it there, as it finds the frozen player still frozen.
            Location at;
            if (e.from == sapphiron && copy.locationOf(EntityRef(cast(uint) e.value), at))
                if (const block = copy.summonObject(goIceBlock, at))
                {
                    iceBlocks ~= block;
                    if (sapphironActive)
                        copy.checkpointObject(block); // saved with him as he froze its player
                }
            return;
        }
        if (e.id == NaxxSignal.clearIceBlocks)
            return meltIceBlocks(copy);
        if (e.from.isCreature && e.from.entry == npcSapphiron)
        {
            if (e.id == NaxxEncounter.sapphiron)
            {
                sapphiron = e.from;
                return setSapphiron(copy, cast(EncounterState) e.value);
            }
            if (e.id == NaxxSignal.saveSapphiron)
            {
                if (sapphironActive && copy.alive(e.from))
                {
                    sapphiron = e.from;
                    copy.checkpointCreature(sapphiron);
                }
                return;
            }
        }
        if (e.id == NaxxEncounter.sapphiron)
            return setSapphiron(copy, cast(EncounterState) e.value); // his birth
        if (e.from.isCreature && e.from.entry == npcKelthuzad)
        {
            kelthuzad = e.from;
            if (e.id == NaxxEncounter.kelthuzad)
                return setKelthuzad(copy, cast(EncounterState) e.value);
            if (e.id == NaxxSignal.saveKelthuzad)
            {
                if (kelthuzadActive && copy.alive(e.from))
                {
                    copy.checkpointCreature(e.from);
                    foreach (add; kelthuzadAdds)
                        if (copy.alive(add))
                            copy.checkpointCreature(add); // one a player's charm kept out of a snapshot is back in
                }
                return;
            }
        }
        if (e.from.entry == npcGothik)
        {
            if (e.id == NaxxEncounter.gothik)
            {
                gothik = e.from;
                setGothik(copy, cast(EncounterState) e.value);
                return;
            }
            if (gothikActive && (e.id == NaxxSignal.gothikWave || e.id == NaxxSignal.saveGothik))
            {
                gothik = e.from;
                if (e.id == NaxxSignal.gothikWave)
                {
                    spawnGothikAdd(copy, cast(uint) e.value, true);
                    if (e.value == npcUnrelentingTrainee)
                        spawnGothikAdd(copy, npcUnrelentingTrainee, true);
                }
                copy.checkpointCreature(gothik);
                return;
            }
        }
        if (e.id > NaxxSignal.triggerBase)
            return trigger(copy, e.id - NaxxSignal.triggerBase);
        if (e.id > NaxxEncounter.max)
            return;
        const which = cast(NaxxEncounter) e.id;
        auto state = cast(EncounterState) e.value;
        if (which == NaxxEncounter.fourHorsemen)
        {
            // A pull, or a wipe; their deaths make the encounter as the copy hears of them (`CreatureDied`).
            if (state != EncounterState.done)
                setHorsemen(copy, state);
            return;
        }
        if (which == NaxxEncounter.thaddius)
        {
            if (state != EncounterState.inProgress)
            {
                steps.cancel(Step.tankSwap);
                tankSwapRestored = false;
            }
            else if ((e.from.entry == npcFeugen || e.from.entry == npcStalagg)
                && (tankSwapRestored || !steps.pending(Step.tankSwap)))
            {
                // A pull after a restore found the adds idle: time the swap from this pull.
                tankSwapRestored = false;
                steps.every(Step.tankSwap, 21.seconds);
            }
        }
        if (which == NaxxEncounter.thaddius && encounters[which] == state)
            return;
        encounters[which] = state;
        foreach (i, wing; wingEnds)
            if (wing == which && state == EncounterState.done)
                copy.respawnObject(portals[i], 30 * 60);
        if (which == NaxxEncounter.thaddius && state == EncounterState.special && thaddius)
            copy.signal(thaddius, NaxxSignal.addsDone);
        updateDoors(copy);
    }

    // The Four Horsemen ------------------------------------------------------------------------------------------

    private static immutable uint[4] horsemenEntries = [npcBlaumeux, fourthHorseman, npcThane, npcZeliek];
    private static immutable uint[4] spiritEntries = [npcSpiritOfBlaumeux, npcSpiritOfMograine, npcSpiritOfKorthazz,
        npcSpiritOfZeliek];

    private static bool isHorseman(uint entry)
    {
        import std.algorithm.searching : canFind;

        return horsemenEntries[].canFind(entry);
    }

    private bool horsemenActive() const
    {
        return encounters[NaxxEncounter.fourHorsemen] == EncounterState.inProgress;
    }

    /// How many of the Four Horsemen lie dead in the copy: their deaths, not a count a crash could part from them.
    private ubyte horsemenSlain(ref InstanceContext copy)
    {
        ubyte slain;
        foreach (entry; horsemenEntries)
            if (copy.entryKilled(entry))
                ++slain;
        return slain;
    }

    /**
     * A horseman or a slain one's spirit came into the copy: known, and saved with the fight under way. A spirit comes
     * as its horseman dies, before the copy hears of his death: it is saved with that (`horsemanDied`), so no save
     * holds it beside him alive.
     */
    private bool horsemanLoaded(ref InstanceContext copy, const ref CreatureLoaded e)
    {
        foreach (i; 0 .. 4)
        {
            if (e.creature.entry != (e.summoned ? spiritEntries[i] : horsemenEntries[i]))
                continue;
            if (e.summoned)
                horsemenSpirits[i] = e.creature;
            else
                horsemen[i] = e.creature;
            if (horsemenActive && copy.alive(e.creature) && (!e.summoned || copy.entryKilled(horsemenEntries[i])))
                copy.checkpointCreature(e.creature); // a clean handoff, or a restore
            return true;
        }
        return false;
    }

    /**
     * The Four Horsemen's encounter in `state`. While it is under way the living horsemen and the spirits of the slain
     * (who mark the raid on) are saved with the copy, so a worker's crash resumes the fight (`Restored`). A wipe lets
     * them go: the spirits go, and the slain come back for the next pull. The four dead are the encounter, for the
     * lockout: their chest and the quarter's portal appear, and the spirits go.
     */
    private void setHorsemen(ref InstanceContext copy, EncounterState state)
    {
        const was = encounters[NaxxEncounter.fourHorsemen];
        if (was == EncounterState.done || was == state)
            return;
        encounters[NaxxEncounter.fourHorsemen] = state;
        if (horsemenActive)
        {
            foreach (actor; horsemen[] ~ horsemenSpirits[])
                if (actor && copy.alive(actor))
                    copy.checkpointCreature(actor);
        }
        else
        {
            recoveringHorsemen = false;
            foreach (horseman; horsemen)
                if (horseman)
                    copy.releaseCheckpointActor(horseman);
            foreach (ref spirit; horsemenSpirits)
                if (spirit)
                {
                    copy.releaseCheckpointActor(spirit);
                    if (copy.alive(spirit))
                        copy.despawn(spirit);
                    spirit = EntityRef.init;
                }
            if (state == EncounterState.failed)
                foreach (entry; horsemenEntries)
                    if (copy.entryKilled(entry))
                        copy.respawnKilled(entry);
            horsemenKilled = state == EncounterState.done ? 4 : horsemenSlain(copy);
            if (state == EncounterState.done)
                horsemenReward(copy);
        }
        updateDoors(copy);
        copy.checkpoint();
    }

    /// Their chest, once for the lockout (the core keeps it, opened or not, and makes no second), and the portal.
    private void horsemenReward(ref InstanceContext copy)
    {
        copy.respawnObject(isWotlk && copy.heroic ? goChestHorsemen25 : goChestHorsemen, 30 * 60);
        foreach (i, wing; wingEnds)
            if (wing == NaxxEncounter.fourHorsemen)
                copy.respawnObject(portals[i], 30 * 60);
    }

    /// A horseman fell (his death is in the copy's deaths already): his spirit is saved with it; the fourth makes the
    /// encounter.
    private void horsemanDied(ref InstanceContext copy, EntityRef horseman)
    {
        copy.releaseCheckpointActor(horseman);
        foreach (i, entry; horsemenEntries)
            if (entry == horseman.entry && horsemenActive && copy.alive(horsemenSpirits[i]))
                copy.checkpointCreature(horsemenSpirits[i]);
        horsemenKilled = horsemenSlain(copy);
        static if (isWotlk)
            feats.horsemanDied(copy);
        if (horsemenKilled >= 4)
        {
            setHorsemen(copy, EncounterState.done);
            static if (isWotlk)
                feats.horsemenDefeated(copy, horseman);
        }
        else
            copy.checkpoint();
    }

    /**
     * The copy came back from its save. The four dead with the encounter not done (the last death landed, the save
     * after it did not): it is done, and their chest appears once the copy is loaded. A fight under way resumes from
     * its checkpoint when a player comes back, the slain still dead; one saved without the horsemen (an older save)
     * fails. Not under way, the slain come back for the next pull (a crash in the wipe, or a lockout saved before
     * wipes brought them back).
     */
    private void restoreHorsemen(ref InstanceContext copy)
    {
        import std.algorithm.searching : any;

        if (encounters[NaxxEncounter.fourHorsemen] == EncounterState.done)
            return;
        horsemenKilled = horsemenSlain(copy);
        if (horsemenKilled >= 4)
        {
            encounters[NaxxEncounter.fourHorsemen] = EncounterState.done;
            horsemenRewardDue = true;
            copy.checkpoint();
            return;
        }
        if (horsemenActive)
        {
            if (horsemenEntries[].any!(entry => copy.hasSavedCreature(entry)))
            {
                recoveringHorsemen = true;
                copy.waitForPlayer();
                return;
            }
            encounters[NaxxEncounter.fourHorsemen] = EncounterState.failed;
            copy.checkpoint();
        }
        respawnHorsemen = horsemenKilled > 0;
    }

    /// A player came into the copy: what the restore left for a loaded copy is done; in a resumed fight, they join it.
    private void horsemenPlayerEntered(ref InstanceContext copy)
    {
        if (horsemenRewardDue)
        {
            horsemenRewardDue = false;
            copy.respawnObject(isWotlk && copy.heroic ? goChestHorsemen25 : goChestHorsemen, 30 * 60);
        }
        if (respawnHorsemen)
        {
            respawnHorsemen = false;
            if (!horsemenActive && encounters[NaxxEncounter.fourHorsemen] != EncounterState.done)
            {
                foreach (entry; horsemenEntries)
                    if (copy.entryKilled(entry))
                        copy.respawnKilled(entry);
                horsemenKilled = 0;
                copy.checkpoint();
            }
        }
        // Back in the fight a crash resumed, each player joins it again (horsemen and spirits).
        if (horsemenActive && recoveringHorsemen)
            foreach (actor; horsemen[] ~ horsemenSpirits[])
                if (actor && copy.alive(actor))
                    copy.zoneCombat(actor);
    }

    /// Gothik gave up his fight, or his checkpoint could not bring him back: his gates must not stay shut on the raid.
    void on(ref InstanceContext copy, const ref CreatureEvaded e)
    {
        if (isHorseman(e.creature.entry) && horsemenActive)
            setHorsemen(copy, EncounterState.failed); // a horseman the checkpoint could not bring back, or a wipe
        if (e.creature.entry == npcGothik && gothikActive)
            setGothik(copy, EncounterState.failed);
        if (e.creature.entry == npcSapphiron && sapphironActive)
            setSapphiron(copy, EncounterState.failed); // he comes again for the next pull (`PlayerEntered`)
        if (e.creature.entry == npcKelthuzad && kelthuzadActive)
            setKelthuzad(copy, EncounterState.failed); // the trigger in his chamber begins it again
    }

    private void setGothik(ref InstanceContext copy, EncounterState state)
    {
        if (encounters[NaxxEncounter.gothik] == EncounterState.done)
            return;
        encounters[NaxxEncounter.gothik] = state;
        updateDoors(copy);
        if (gothikActive)
        {
            if (gothik)
                copy.checkpointCreature(gothik);
        }
        else
        {
            if (gothik)
                copy.releaseCheckpointActor(gothik);
            foreach (add; gothikAdds)
            {
                copy.releaseCheckpointActor(add);
                if (copy.alive(add))
                    copy.despawn(add);
            }
            gothikAdds = null;
        }
        copy.checkpoint();
    }

    void on(ref InstanceContext copy, const ref CreatureDied e)
    {
        import std.algorithm.mutation : remove;
        import std.algorithm.searching : countUntil;

        static if (isWotlk)
            feats.creatureDied(copy, e.creature, encounters[]);
        if (!e.summoned && isHorseman(e.creature.entry))
            return horsemanDied(copy, e.creature);
        if (e.creature.entry == npcGothik && !e.summoned)
            return setGothik(copy, EncounterState.done);
        if (e.creature.entry == npcSapphiron)
            return setSapphiron(copy, EncounterState.done);
        if (e.creature.entry == npcKelthuzad && !e.summoned)
            return setKelthuzad(copy, EncounterState.done);
        const slain = kelthuzadAdds.countUntil(e.creature);
        if (slain >= 0)
        {
            kelthuzadAdds = kelthuzadAdds.remove(slain);
            copy.releaseCheckpointActor(e.creature); // a minion slain stays slain
            return;
        }

        const index = gothikAdds.countUntil(e.creature);
        if (index < 0)
            return;
        gothikAdds = gothikAdds.remove(index);
        copy.releaseCheckpointActor(e.creature);
        switch (e.creature.entry)
        {
        case npcUnrelentingTrainee:
            spawnGothikAdd(copy, npcSpectralTrainee, false);
            break;
        case npcUnrelentingKnight:
            spawnGothikAdd(copy, npcSpectralKnight, false);
            break;
        case npcUnrelentingRider:
            spawnGothikAdd(copy, npcSpectralRider, false);
            spawnGothikAdd(copy, npcSpectralHorse, false);
            break;
        default:
            break;
        }
    }

    private EntityRef gothikTarget(ref InstanceContext copy, Location from)
    {
        EntityRef[40] raid;
        EntityRef target;
        float nearest = 100.0f ^^ 2;
        foreach (player; raid[0 .. copy.players(raid[])])
        {
            Location at;
            if (!copy.alive(player) || !copy.locationOf(player, at))
                continue;
            if (encounters[NaxxEncounter.gothik] != EncounterState.special
                && (at.y <= gothikDividerY) != (from.y <= gothikDividerY))
                continue;
            const distance = at.distanceSq(from);
            if (distance < nearest)
            {
                nearest = distance;
                target = player;
            }
        }
        return target;
    }

    private void spawnGothikAdd(ref InstanceContext copy, uint entry, bool livingSide)
    {
        // Use the floor anchors in that half of the room. The higher triggers are on the balconies.
        Location at = gothikSides[livingSide ? 0 : 1];
        EntityRef[13] anchors;
        Location[13] points;
        uint count;
        foreach (anchor; anchors[0 .. copy.creaturesNear(at, npcSubBossTrigger, 90, anchors[])])
        {
            const where_ = where(copy, anchor);
            if ((where_.y <= gothikDividerY) == livingSide && where_.z < at.z + 5)
                points[count++] = where_;
        }
        if (count)
            at = points[copy.random(count)];
        if (const add = copy.summon(entry, at, 0, gothikTarget(copy, at)))
        {
            gothikAdds ~= add;
            copy.checkpointCreature(add);
        }
    }

    private void trigger(ref InstanceContext copy, uint id)
    {
        switch (id)
        {
        case triggerKelthuzad:
            const kt = encounters[NaxxEncounter.kelthuzad];
            if ((kt == EncounterState.notStarted || kt == EncounterState.failed) && kelthuzad)
            {
                setKelthuzad(copy, EncounterState.inProgress);
                copy.signal(kelthuzad, NaxxSignal.startKt);
            }
            break;
        case triggerFaerlinaIntro:
            if (!faerlinaIntroDone && encounters[NaxxEncounter.faerlina] == EncounterState.notStarted && faerlina)
            {
                faerlinaIntroDone = true;
                copy.signal(faerlina, NaxxSignal.faerlinaIntro);
            }
            break;
        case triggerThaddiusDoor:
            if (encounters[NaxxEncounter.thaddius] == EncounterState.notStarted && thaddius)
                copy.say(thaddius, sayThaddiusGreet);
            break;
        default:
            break;
        }
    }

    void on(ref InstanceContext copy, const ref EventHappened e)
    {
        switch (e.event)
        {
        case decimateEvent:
            // Gluth's own script brings the zombie chows to him and has him eat them; the event's database
            // script (which would too) does not follow.
            copy.consume();
            break;
        case clearShacklesEvent:
            copy.consume();
            shackled = 0;
            steps.every(Step.shackles, 2.seconds);
            break;
        case guardianShackleEvent:
            copy.consume();
            ++shackled;
            break;
        default:
            break;
        }
    }

    void on(ref InstanceContext copy, Step step)
    {
        final switch (step)
        {
        case Step.sapphiron:
            // Born, or failed and gone with the copy: he comes (once: one a clean handoff brought is kept).
            const state = encounters[NaxxEncounter.sapphiron];
            EntityRef[1] here;
            if ((state != EncounterState.special && state != EncounterState.failed) || !copy.playerCount)
                break;
            if (copy.creaturesNear(sapphironAt, npcSapphiron, 150, here[]))
                sapphiron = here[0];
            else
                sapphiron = copy.summon(npcSapphiron, sapphironAt);
            break;
        case Step.shackles:
            // Every two seconds: more than three guardians shackled, and Kel'Thuzad breaks the shackles.
            if (encounters[NaxxEncounter.kelthuzad] != EncounterState.inProgress)
                steps.cancel(Step.shackles);
            else if (shackled > maxShackles && kelthuzad)
                copy.signal(kelthuzad, NaxxSignal.clearShackles);
            shackled = 0;
            break;
        case Step.tankSwap:
            swapConstructTanks(copy);
            break;
        }
    }

    private void swapConstructTanks(ref InstanceContext copy)
    {
        // Look up the current actors so the timer also works after a clean copy handoff.
        EntityRef[1] west, east;
        if (!copy.creaturesNear(constructPlatforms, npcStalagg, 120, west[])
            || !copy.creaturesNear(constructPlatforms, npcFeugen, 120, east[]))
            return;
        const stalagg = west[0], feugen = east[0];
        if ((copy.unitFlagsOf(stalagg) | copy.unitFlagsOf(feugen)) & UnitFlag.uninteractible)
            return;
        // Snapshot both victims before either spell moves a player or changes a threat list.
        const stalaggTank = copy.victimOf(stalagg), feugenTank = copy.victimOf(feugen);
        if (!stalaggTank.isPlayer || !feugenTank.isPlayer || stalaggTank == feugenTank
            || !copy.alive(stalaggTank) || !copy.alive(feugenTank))
            return;
        tankSwapRestored = false; // the restored timer met the fight still on

        enum uint pull = 28_337, stalaggMarker = 28_338, feugenMarker = 28_339;
        copy.castSpell(stalagg, stalaggMarker);
        copy.castSpell(feugen, feugenMarker);
        const stalaggTankMoved = copy.castSpell(feugen, pull, stalaggTank) == ActionResult.ok;
        const feugenTankMoved = copy.castSpell(stalagg, pull, feugenTank) == ActionResult.ok;
        if (stalaggTankMoved)
            copy.signal(stalagg, NaxxSignal.magneticPull, feugenTankMoved ? cast(int) feugenTank.guid : 0);
        if (feugenTankMoved)
            copy.signal(feugen, NaxxSignal.magneticPull, stalaggTankMoved ? cast(int) stalaggTank.guid : 0);
    }

    /// Whether the way to Sapphiron is open: every quarter ended.
    bool frostwyrmOpen() const
    {
        foreach (wing; wingEnds)
            if (encounters[wing] != EncounterState.done)
                return false;
        return true;
    }
}

/// Naxxramas' scripted events (`event_naxxramas`): Gluth's Decimate and the shackling of Kel'Thuzad's guardians;
/// the copy's script handles them (`EventHappened`), and the event's own script lets them through to it.
@scriptedEvent("event_naxxramas")
struct NaxxramasEvent
{
    void on(ref EventContext c, const ref EventStarted e) {}
}

/// Naxxramas' area triggers: Kel'Thuzad's chamber, Faerlina's greeting, Thaddius' door, and the way up to
/// Sapphiron (only with every quarter ended).
@areaTrigger("at_naxxramas")
struct AtNaxxramas
{
    void on(ref AreaTriggerContext at, const ref TriggerEntered e)
    {
        if (e.trigger == Naxxramas.triggerFrostwyrmTele && !at.askDungeon(Naxxramas.askFrostwyrm))
            return at.consume(); // the quarters first
        at.signalDungeon(NaxxSignal.triggerBase + e.trigger);
    }
}

/// The Anub door: opening it starts Anub'Rekhan's greeting.
@gameObject("go_anub_door")
struct AnubDoor
{
    void on(ref GameObjectContext door, const ref ObjectUsed e)
    {
    }
}

/// The Frostwyrm's birth: used once the quarters are ended, Sapphiron comes.
@gameObject("go_sapphiron_birth")
struct SapphironBirth
{
    void on(ref GameObjectContext birth, const ref ObjectUsed e)
    {
        if (birth.askDungeon(NaxxEncounter.sapphiron) != EncounterState.notStarted)
            return birth.consume();
        birth.signalDungeon(NaxxEncounter.sapphiron, EncounterState.special);
    }
}

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

version (unittest)
{
    import std.typecons : BlackHole;
    import dmangos.scripting.registry : ScriptKind, ScriptRuntime;

    static import dmangos.content.naxxramas_quarters;
    static import dmangos.content.naxxramas_frostwyrm;

    private alias naxxTestRuntime = ScriptRuntime.of!(dmangos.content.naxxramas,
        dmangos.content.naxxramas_quarters, dmangos.content.naxxramas_frostwyrm);

    class FakeNecropolis : BlackHole!InstanceHost
    {
        Signal[] signals;
        bool[ulong] opened;
        uint[] respawned;
        EntityRef[] summoned;
        uint[] castSpells;
        EntityRef[ulong] victims;
        uint[ulong] flags;
        bool[uint] killedEntries; /// the copy's dead spawns, by entry
        override uint hostPlayerCount() { return 1; }
        override bool hostAlive(EntityRef who) { return who && (who.isPlayer || who.entry !in killedEntries); }
        override bool hostEntryKilled(uint entry) { return (entry in killedEntries) !is null; }
        override EntityRef hostVictimOf(EntityRef who) { return victims.get(who.guid, EntityRef.init); }
        override uint hostUnitFlagsOf(EntityRef who) { return flags.get(who.guid, 0); }
        override size_t hostCreaturesNear(Location, uint entry, float, EntityRef[] into)
        {
            foreach (guid; victims.keys)
                if (EntityRef(guid).entry == entry && into.length)
                {
                    into[0] = EntityRef(guid);
                    return 1;
                }
            return 0;
        }
        override ActionResult hostCast(EntityRef, uint spell, EntityRef, bool)
        {
            castSpells ~= spell;
            return ActionResult.ok;
        }
        override ActionResult hostSignal(EntityRef to, uint id, int value)
        {
            signals ~= Signal(to, id, value);
            return ActionResult.ok;
        }
        override ActionResult hostDoor(EntityRef door, bool open)
        {
            opened[door.guid] = open;
            return ActionResult.ok;
        }
        override bool hostRespawnObject(uint entry, uint) { respawned ~= entry; return true; }
        override EntityRef hostSummon(uint entry, Location, uint, EntityRef)
        {
            summoned ~= EntityRef(0xF130_0000_0000_0100UL | (ulong(entry) << 24) | summoned.length);
            return summoned[$ - 1];
        }
    }

    EntityRef naxxObject(uint entry) { return EntityRef(0xF110_0000_0000_0001UL | (ulong(entry) << 24)); }
}

/// One copy timer coordinates the swap. A fake-dead add and an encounter reset suppress it.
unittest
{
    import dmangos.bytes : ByteReader, ByteWriter;

    auto runtime = naxxTestRuntime();
    auto host = new FakeNecropolis;
    auto copy = InstanceContext(host);
    auto h = runtime.create(ScriptKind.instance, "instance_naxxramas");
    const stalagg = EntityRef(0xF130_0000_0000_0001UL | (ulong(npcStalagg) << 24));
    const feugen = EntityRef(0xF130_0000_0000_0002UL | (ulong(npcFeugen) << 24));
    host.victims[stalagg.guid] = EntityRef(7);
    host.victims[feugen.guid] = EntityRef(8);
    runtime.raise(h, copy, Signal(stalagg, NaxxEncounter.thaddius, EncounterState.inProgress));
    runtime.tick(h, copy, 20_999);
    runtime.raise(h, copy, Signal(feugen, NaxxEncounter.thaddius, EncounterState.inProgress));
    assert(host.castSpells.length == 0);
    ByteWriter saved;
    runtime.save(h, saved);
    h = runtime.create(ScriptKind.instance, "instance_naxxramas");
    auto incoming = ByteReader(saved.data);
    assert(runtime.load(h, incoming));
    runtime.tick(h, copy, 1);
    assert(host.castSpells == [28_338, 28_339, 28_337, 28_337]);
    assert(host.signals == [Signal(stalagg, NaxxSignal.magneticPull, 8), Signal(feugen, NaxxSignal.magneticPull, 7)]);

    host.flags[feugen.guid] = UnitFlag.uninteractible;
    runtime.tick(h, copy, 21_000);
    assert(host.castSpells.length == 4, "no half swap during fake death");
    host.flags.remove(feugen.guid);
    host.victims[feugen.guid] = host.victims[stalagg.guid];
    runtime.tick(h, copy, 21_000);
    assert(host.castSpells.length == 4, "one shared tank must not receive two competing pulls");
    host.victims[feugen.guid] = EntityRef(8);
    runtime.raise(h, copy, Signal(feugen, NaxxEncounter.thaddius, EncounterState.failed));
    runtime.tick(h, copy, 21_000);
    assert(host.castSpells.length == 4, "a wipe cancels the swap");

    runtime.raise(h, copy, Signal(feugen, NaxxEncounter.thaddius, EncounterState.inProgress));
    runtime.tick(h, copy, 20_999);
    assert(host.castSpells.length == 4);
    runtime.tick(h, copy, 1);
    assert(host.castSpells.length == 8, "a new pull starts a fresh timer");
    runtime.raise(h, copy, Restored());
    runtime.tick(h, copy, 21_000);
    assert(host.castSpells.length == 12, "adds restored still fighting keep swapping tanks");
    runtime.raise(h, copy, Signal(stalagg, NaxxEncounter.thaddius, EncounterState.inProgress));
    runtime.tick(h, copy, 20_999);
    assert(host.castSpells.length == 12, "a signal during a running swap keeps its timing");
    runtime.tick(h, copy, 1);
    assert(host.castSpells.length == 16);

    // Restored with the adds idle (they came back fresh): the swap waits for the new pull's timing.
    host.victims[stalagg.guid] = host.victims[feugen.guid] = EntityRef.init;
    runtime.raise(h, copy, Restored());
    runtime.tick(h, copy, 15_000);
    host.victims[stalagg.guid] = EntityRef(7);
    host.victims[feugen.guid] = EntityRef(8);
    runtime.raise(h, copy, Signal(stalagg, NaxxEncounter.thaddius, EncounterState.inProgress));
    runtime.tick(h, copy, 20_999);
    assert(host.castSpells.length == 16, "a fresh pull after restoring restarts the swap timer");
    runtime.tick(h, copy, 1);
    assert(host.castSpells.length == 20, "a fresh pull can start after restoring");

    runtime.raise(h, copy, Signal(feugen, NaxxEncounter.thaddius, EncounterState.failed));
    runtime.raise(h, copy, Restored());
    runtime.tick(h, copy, 21_000);
    assert(host.castSpells.length == 20, "a restore after a wipe arms no swap");
}

/// Naxxramas' copy: Anub'Rekhan's door shuts while he fights and his gate opens when he dies; the
/// Horsemen are done with the fourth death (their chest and the quarter's portal appear); Thaddius wakes
/// when his two are dead; Sapphiron comes 22 seconds after his birth; the way up waits for every quarter.
unittest
{
    auto runtime = naxxTestRuntime();
    auto naxx = new FakeNecropolis;
    auto c = InstanceContext(naxx);
    auto h = runtime.create(ScriptKind.instance, "instance_naxxramas");
    const door = naxxObject(181_126), gate = naxxObject(181_195);
    runtime.raise(h, c, ObjectLoaded(door));
    runtime.raise(h, c, ObjectLoaded(gate));
    assert(naxx.opened[door.guid] && !naxx.opened[gate.guid]);
    runtime.raise(h, c, Signal(EntityRef.init, NaxxEncounter.anubRekhan, EncounterState.inProgress));
    assert(!naxx.opened[door.guid]);
    runtime.raise(h, c, Signal(EntityRef.init, NaxxEncounter.anubRekhan, EncounterState.done));
    assert(naxx.opened[door.guid] && naxx.opened[gate.guid]);

    foreach (i, entry; [npcBlaumeux, fourthHorseman, npcThane, npcZeliek])
    {
        const horseman = EntityRef(0xF130_0000_0000_0010UL | (ulong(entry) << 24));
        runtime.raise(h, c, Signal(horseman, NaxxEncounter.fourHorsemen, EncounterState.done));
        naxx.killedEntries[entry] = true;
        runtime.raise(h, c, CreatureDied(horseman, EntityRef.init, false));
        if (i < 3)
            assert(naxx.respawned.length == 0, "three of four");
    }
    assert(naxx.respawned == [goChestHorsemen, 181_578]);

    const thaddius = EntityRef(0xF130_0000_0000_0002UL | (ulong(npcThaddius) << 24));
    runtime.raise(h, c, CreatureLoaded(thaddius));
    runtime.raise(h, c, Signal(EntityRef.init, NaxxEncounter.thaddius, EncounterState.special));
    assert(naxx.signals[$ - 1] == Signal(thaddius, NaxxSignal.addsDone, 0));

    runtime.raise(h, c, Signal(EntityRef.init, NaxxEncounter.sapphiron, EncounterState.special));
    runtime.tick(h, c, 21_000);
    assert(naxx.summoned.length == 0);
    runtime.tick(h, c, 1000);
    assert(naxx.summoned.length == 1 && naxx.summoned[0].entry == npcSapphiron);

    auto ask = InstanceContext(naxx);
    runtime.raise(h, ask, Asked(EntityRef.init, Naxxramas.askFrostwyrm));
    assert(ask.answerGiven == 0, "Maexxna, Loatheb and Thaddius live");
}

version (unittest)
{
    /// The Four Horsemen's room for the copy's script: what it brought back, sent away and pulled into the fight.
    class FakeHorsemenRoom : FakeNecropolis
    {
        uint[] respawnedKilled;
        EntityRef[] despawned, zoned;
        override void hostRespawnKilled(uint entry)
        {
            if (killedEntries.remove(entry))
                respawnedKilled ~= entry;
        }
        override ActionResult hostDespawn(EntityRef c, uint) { despawned ~= c; return ActionResult.ok; }
        override ActionResult hostZoneCombat(EntityRef c) { zoned ~= c; return ActionResult.ok; }
    }

    EntityRef naxxCreature(uint entry, ulong counter = 0x10)
    {
        return EntityRef(0xF130_0000_0000_0000UL | (ulong(entry) << 24) | counter);
    }
}

/**
 * The Four Horsemen's fight in the copy's checkpoint: under way, the living horsemen and the spirits of the slain are
 * saved with it, and each death is a checkpoint. A copy restored mid-fight waits for the raid with them, the slain
 * still dead, and each player back joins the fight. A wipe brings the slain back and sends the spirits away. The four
 * dead are the encounter, with their chest, even when the save after the last death was lost; a save of the fight
 * without the horsemen (an older one), or of a wipe that left the slain dead, brings the slain back for the next pull.
 */
unittest
{
    import std.algorithm.searching : canFind, count;
    import dmangos.bytes : ByteReader, ByteWriter;

    auto runtime = naxxTestRuntime();
    static immutable uint[4] entries = [npcBlaumeux, fourthHorseman, npcThane, npcZeliek];
    EntityRef[4] four;
    foreach (i, entry; entries)
        four[i] = naxxCreature(entry);
    const blaumeuxSpirit = naxxCreature(npcSpiritOfBlaumeux, 0x200), mograineSpirit = naxxCreature(npcSpiritOfMograine,
        0x201);
    int ask(FakeHorsemenRoom host, typeof(runtime.create(ScriptKind.instance, "")) of)
    {
        auto c = InstanceContext(host);
        runtime.raise(of, c, Asked(EntityRef.init, NaxxEncounter.fourHorsemen));
        return c.answerGiven;
    }
    auto restoredFrom(FakeHorsemenRoom room, const(ubyte)[] saved, const(EntityRef)[] summons, out bool waiting)
    {
        auto h = runtime.create(ScriptKind.instance, "instance_naxxramas");
        auto reader = ByteReader(saved);
        assert(runtime.load(h, reader));
        auto c = InstanceContext(room);
        c.savedSummons = summons;
        runtime.raise(h, c, Restored());
        waiting = c.waitingForPlayer;
        return h;
    }

    auto room = new FakeHorsemenRoom;
    auto h = runtime.create(ScriptKind.instance, "instance_naxxramas");
    {
        auto c = InstanceContext(room);
        foreach (horseman; four)
            runtime.raise(h, c, CreatureLoaded(horseman));
        runtime.raise(h, c, Signal(four[0], NaxxEncounter.fourHorsemen, EncounterState.inProgress));
        assert(c.checkpointSummons == four[] && c.checkpointRequested, "the pull saves the four with the copy");
    }
    foreach (i; 0 .. 2)
    {
        auto c = InstanceContext(room);
        runtime.raise(h, c, Signal(four[i], NaxxEncounter.fourHorsemen, EncounterState.done));
        runtime.raise(h, c, CreatureLoaded(i ? mograineSpirit : blaumeuxSpirit, true));
        assert(!c.checkpointSummons.length, "the spirit saved before its horseman's death");
        room.killedEntries[entries[i]] = true;
        runtime.raise(h, c, CreatureDied(four[i], EntityRef(7), false));
        assert(c.releasedCheckpointActors == [four[i]] && c.checkpointSummons == [i ? mograineSpirit : blaumeuxSpirit]
            && c.checkpointRequested, "a death and the spirit it leaves are saved at once");
    }
    assert(ask(room, h) == EncounterState.inProgress && !room.respawned.length, "two of four");
    ByteWriter fighting;
    runtime.save(h, fighting);

    // A worker's crash after two deaths: the survivors and the spirits come back, the slain stay dead.
    auto room2 = new FakeHorsemenRoom;
    room2.killedEntries = room.killedEntries.dup;
    bool waiting;
    auto h2 = restoredFrom(room2, fighting.data, [four[2], four[3], blaumeuxSpirit, mograineSpirit], waiting);
    assert(waiting && ask(room2, h2) == EncounterState.inProgress && !room2.respawnedKilled.length);
    {
        auto c = InstanceContext(room2);
        foreach (actor; [four[2], four[3]])
            runtime.raise(h2, c, CreatureLoaded(actor));
        foreach (actor; [blaumeuxSpirit, mograineSpirit])
            runtime.raise(h2, c, CreatureLoaded(actor, true));
        runtime.raise(h2, c, PlayerEntered(EntityRef(7)));
        runtime.raise(h2, c, PlayerEntered(EntityRef(8)));
    }
    assert(room2.zoned.length == 8 && room2.zoned.canFind(four[2]) && room2.zoned.canFind(mograineSpirit)
        && !room2.zoned.canFind(four[0]), "each player back joins the fight of the living and the spirits");

    // A wipe: the slain come back, the spirits go, and nothing of the fight stays saved.
    {
        auto c = InstanceContext(room2);
        runtime.raise(h2, c, Signal(four[2], NaxxEncounter.fourHorsemen, EncounterState.failed));
        assert(room2.respawnedKilled == entries[0 .. 2] && room2.despawned == [blaumeuxSpirit, mograineSpirit]
            && c.checkpointRequested, "the wipe left the slain dead or the spirits standing");
        foreach (actor; [four[2], four[3], blaumeuxSpirit, mograineSpirit])
            assert(c.releasedCheckpointActors.canFind(actor));
    }
    assert(ask(room2, h2) == EncounterState.failed);
    {
        auto c = InstanceContext(room2);
        foreach (i, horseman; four)
        {
            room2.killedEntries[entries[i]] = true;
            runtime.raise(h2, c, CreatureDied(horseman, EntityRef(7), false));
            assert(room2.respawned.length == (i < 3 ? 0 : 2), "the slain of the wipe counted for the next pull");
        }
    }
    assert(ask(room2, h2) == EncounterState.done && room2.respawned == [goChestHorsemen, 181_578]);

    // The four dead, the save after the last death lost: the encounter is done, the chest comes once the copy loads.
    auto room3 = new FakeHorsemenRoom;
    foreach (entry; entries)
        room3.killedEntries[entry] = true;
    auto h3 = restoredFrom(room3, fighting.data, [four[2], four[3]], waiting);
    assert(ask(room3, h3) == EncounterState.done && !room3.respawned.length);
    foreach (player; [7, 8])
    {
        auto c = InstanceContext(room3);
        runtime.raise(h3, c, PlayerEntered(EntityRef(player)));
    }
    assert(room3.respawned.count(goChestHorsemen) == 1 && room3.respawned.canFind(181_578)
        && !room3.respawnedKilled.length, "the chest not once, or no portal");

    // A fight saved without the horsemen (an older save): it failed, and the slain come back as the raid returns.
    auto room4 = new FakeHorsemenRoom;
    room4.killedEntries = room.killedEntries.dup;
    auto h4 = restoredFrom(room4, fighting.data, null, waiting);
    assert(ask(room4, h4) == EncounterState.failed && !room4.respawnedKilled.length);
    {
        auto c = InstanceContext(room4);
        runtime.raise(h4, c, PlayerEntered(EntityRef(7)));
    }
    assert(room4.respawnedKilled == entries[0 .. 2] && !room4.zoned.length);

    // A lockout saved after a wipe that left two slain (before wipes brought them back): back for the next pull.
    ByteWriter wiped;
    {
        auto old = runtime.create(ScriptKind.instance, "instance_naxxramas");
        auto c = InstanceContext(new FakeHorsemenRoom);
        runtime.raise(old, c, Signal(four[2], NaxxEncounter.fourHorsemen, EncounterState.failed));
        runtime.save(old, wiped);
    }
    auto room5 = new FakeHorsemenRoom;
    room5.killedEntries = room.killedEntries.dup;
    auto h5 = restoredFrom(room5, wiped.data, null, waiting);
    {
        auto c = InstanceContext(room5);
        runtime.raise(h5, c, PlayerEntered(EntityRef(7)));
    }
    assert(ask(room5, h5) == EncounterState.failed && room5.respawnedKilled == entries[0 .. 2]);
}

version (unittest)
{
    class FakeConstruct : BlackHole!CreatureHost
    {
        uint entry = npcStalagg;
        Signal[] dungeon, signals;
        bool dead, preventing;
        uint health = 100;
        StandState stand;
        override EntityRef hostSelf() { return EntityRef(0xF130_0000_0000_0001UL | (ulong(entry) << 24)); }
        override void hostSignalDungeon(uint id, int value) { dungeon ~= Signal(EntityRef.init, id, value); }
        override ActionResult hostSignal(EntityRef to, uint id, int value)
        {
            signals ~= Signal(to, id, value);
            return ActionResult.ok;
        }
        override void hostDie() { dead = true; }
        override void hostDeathPrevention(bool on) { preventing = on; }
        override void hostStandState(StandState s) { stand = s; }
        override void hostSetHealthPercent(EntityRef, uint p) { health = p; }
        override size_t hostCreaturesNearby(uint e, float, EntityRef[] into)
        {
            if (into.length == 0 || (e != npcFeugen && e != npcStalagg))
                return 0;
            into[0] = EntityRef(0xF130_0000_0000_0002UL | (ulong(e) << 24));
            return 1;
        }
    }
}

/// Stalagg and Feugen: one falling alone rises again after five seconds; both falling together die, and
/// Thaddius' encounter goes on.
unittest
{
    auto runtime = naxxTestRuntime();
    auto host = new FakeConstruct;
    auto me = CreatureContext(host);
    auto h = runtime.create(ScriptKind.creature, "boss_stalagg");
    runtime.raise(h, me, Spawned());
    assert(host.preventing);
    runtime.raise(h, me, EnteredCombat(EntityRef(7)));
    runtime.raise(h, me, Damaged(EntityRef(7), 900, 3, 0));
    assert(host.stand == StandState.dead && host.signals[$ - 1].id == NaxxSignal.addFell);
    foreach (_; 0 .. 50)
        runtime.tick(h, me, 100);
    assert(host.stand == StandState.stand && host.health == 100 && !host.dead, "alone: it rose again");

    runtime.raise(h, me, Damaged(EntityRef(7), 900, 3, 0));
    runtime.raise(h, me, Signal(EntityRef.init, NaxxSignal.addFell, 0)); // Feugen fell too
    assert(host.dead && host.dungeon[$ - 1] == Signal(EntityRef.init, NaxxEncounter.thaddius, EncounterState.special));
}

/// Kel'Thuzad's guardians: counted every two seconds once he starts the count (event 10536); more than three
/// shackled (event 10537 each) and he is told to break the shackles. Gluth's Decimate is the scripts' own.
unittest
{
    auto runtime = naxxTestRuntime();
    auto naxx = new FakeNecropolis;
    auto c = InstanceContext(naxx);
    auto h = runtime.create(ScriptKind.instance, "instance_naxxramas");
    const kt = EntityRef(0xF130_0000_0000_0001UL | (ulong(npcKelthuzad) << 24));
    runtime.raise(h, c, CreatureLoaded(kt));
    runtime.raise(h, c, Signal(kt, NaxxEncounter.kelthuzad, EncounterState.inProgress));
    runtime.raise(h, c, EventHappened(Naxxramas.decimateEvent, EntityRef.init, EntityRef.init));
    assert(c.consumed, "Gluth does what the database script would");
    runtime.raise(h, c, EventHappened(Naxxramas.clearShacklesEvent, kt, EntityRef.init));
    foreach (_; 0 .. 3)
        runtime.raise(h, c, EventHappened(Naxxramas.guardianShackleEvent, EntityRef.init, EntityRef.init));
    runtime.tick(h, c, 2000);
    assert(naxx.signals.length == 0, "three may be shackled");
    foreach (_; 0 .. 4)
        runtime.raise(h, c, EventHappened(Naxxramas.guardianShackleEvent, EntityRef.init, EntityRef.init));
    runtime.tick(h, c, 2000);
    assert(naxx.signals == [Signal(kt, NaxxSignal.clearShackles, 0)]);
}

/// Kel'Thuzad's fight saved without him (a lockout saved before his checkpoint) failed when the copy comes back: his
/// chamber opens, and the trigger begins his fight again.
unittest
{
    import dmangos.bytes : ByteReader, ByteWriter;

    auto runtime = naxxTestRuntime();
    auto naxx = new FakeNecropolis;
    auto c = InstanceContext(naxx);
    auto h = runtime.create(ScriptKind.instance, "instance_naxxramas");
    const kt = EntityRef(0xF130_0000_0000_0001UL | (ulong(npcKelthuzad) << 24));
    runtime.raise(h, c, CreatureLoaded(kt));
    runtime.raise(h, c, Signal(EntityRef.init, NaxxSignal.triggerBase + Naxxramas.triggerKelthuzad, 0));
    assert(naxx.signals == [Signal(kt, NaxxSignal.startKt, 0)]);
    ByteWriter saved;
    runtime.save(h, saved);

    auto back = runtime.create(ScriptKind.instance, "instance_naxxramas");
    auto reader = ByteReader(saved.data);
    assert(runtime.load(back, reader));
    auto restored = InstanceContext(naxx);
    runtime.raise(back, restored, Restored());
    runtime.raise(back, restored, CreatureLoaded(kt));
    runtime.raise(back, restored, Asked(EntityRef.init, NaxxEncounter.kelthuzad));
    assert(restored.answerGiven == EncounterState.failed, "his fight, saved without him, stays under way for good");
    naxx.signals = null;
    runtime.raise(back, restored, Signal(EntityRef.init, NaxxSignal.triggerBase + Naxxramas.triggerKelthuzad, 0));
    assert(naxx.signals == [Signal(kt, NaxxSignal.startKt, 0)], "the trigger does not begin his fight again");
}

/// Maexxna throws up to three players to the invisible men on her walls (one each); a man wraps his player
/// five seconds later.
unittest
{
    import std.algorithm.searching : canFind;

    static class FakeMaexxna : BlackHole!CreatureHost
    {
        uint entry = 15_952; // Maexxna
        EntityRef[] teleported, summoned;
        Signal[] signals;
        uint[] casts;
        uint picks;
        override EntityRef hostSelf() { return EntityRef(0xF130_0000_0000_0001UL | (ulong(entry) << 24)); }
        override EntityRef hostSelectTarget(Pick, uint, uint) { return EntityRef(7 + picks++ % 4); }
        override ActionResult hostTeleportPlayer(EntityRef who, Location) { teleported ~= who; return ActionResult.ok; }
        override ActionResult hostSignal(EntityRef to, uint id, int value)
        {
            signals ~= Signal(to, id, value);
            return ActionResult.ok;
        }
        override ActionResult hostCast(uint spell, EntityRef, bool) { casts ~= spell; return ActionResult.ok; }
        override bool hostAlive(EntityRef) { return true; }
        override EntityRef hostSummon(uint e, Location, uint, EntityRef)
        {
            summoned ~= EntityRef(0xF130_0000_0000_0100UL | (ulong(e) << 24) | summoned.length);
            return summoned[$ - 1];
        }
        override size_t hostCreaturesNearby(uint e, float, EntityRef[] into)
        {
            if (e != npcInvisibleMan)
                return 0;
            foreach (i; 0 .. 6)
                into[i] = EntityRef(0xF130_0000_0000_0000UL | (ulong(e) << 24) | (i + 1));
            return 6;
        }
    }

    auto runtime = naxxTestRuntime();
    auto host = new FakeMaexxna;
    auto me = CreatureContext(host);
    auto h = runtime.create(ScriptKind.creature, "boss_maexxna");
    runtime.raise(h, me, EnteredCombat(EntityRef(7)));
    runtime.tick(h, me, 20_000);
    assert(host.teleported.length == 3 && host.signals.length == 3);
    foreach (i, s; host.signals)
    {
        assert(s.id == NaxxSignal.webWrapPull && s.from.entry == npcInvisibleMan); // `from`: whom it went to
        foreach (t; host.signals[0 .. i])
            assert(t.from != s.from, "a wall each");
    }

    auto man = new FakeMaexxna;
    man.entry = npcInvisibleMan;
    auto manCtx = CreatureContext(man);
    auto m = runtime.create(ScriptKind.creature, "npc_invible_man");
    runtime.raise(m, manCtx, Signal(host.hostSelf(), NaxxSignal.webWrapPull, 9));
    runtime.tick(m, manCtx, 5000);
    import dmangos.content.naxxramas_quarters : Maexxna;

    assert(man.casts.canFind(Maexxna.webWrapStun) && man.summoned.length == 1 && man.signals[$ - 1].value == 9);
}

/// Gothik lost to his fight (he gave it up, or his checkpoint could not bring him back): the gates open again.
unittest
{
    auto runtime = naxxTestRuntime();
    auto host = new FakeNecropolis;
    auto copy = InstanceContext(host);
    auto h = runtime.create(ScriptKind.instance, "instance_naxxramas");
    const entryGate = naxxObject(181_124);
    const gothik = EntityRef(0xF130_0000_0000_0003UL | (ulong(npcGothik) << 24));
    runtime.raise(h, copy, ObjectLoaded(entryGate));
    runtime.raise(h, copy, CreatureLoaded(gothik));
    runtime.raise(h, copy, Signal(gothik, NaxxEncounter.gothik, EncounterState.inProgress));
    assert(!host.opened[entryGate.guid], "shut while he fights");
    runtime.raise(h, copy, CreatureEvaded(gothik));
    assert(host.opened[entryGate.guid], "open once he is gone from the fight");
}

version (unittest)
{
    /// Sapphiron's lair for the copy's script: what it made, fought and let go of.
    class FakeLair : FakeNecropolis
    {
        EntityRef[] objects, despawnedObjects, zoned;
        uint[] objectSeconds;
        override EntityRef hostSummonObject(uint entry, Location, uint seconds)
        {
            objects ~= EntityRef(0xF110_0000_0000_0200UL | (ulong(entry) << 24) | objects.length);
            objectSeconds ~= seconds;
            return objects[$ - 1];
        }
        override ActionResult hostDespawnObject(EntityRef o) { despawnedObjects ~= o; return ActionResult.ok; }
        override bool hostLocationOf(EntityRef, out Location at) { at = Location(3532, -5236, 137.7f); return true; }
        override ActionResult hostZoneCombat(EntityRef c) { zoned ~= c; return ActionResult.ok; }
    }
}

/**
 * Sapphiron's fight in the copy's checkpoint: under way, he and his ice blocks are saved (the blocks stand until he
 * lands). A copy restored mid-fight waits for the raid with them, and each player back joins his fight; one saved
 * without him (an older save) fails, and he comes again as the raid returns, as he does after a wipe. Born and not
 * come yet, his timer waits for the raid; slain, he comes no more.
 */
unittest
{
    import std.algorithm.searching : canFind;
    import dmangos.bytes : ByteReader, ByteWriter;

    auto runtime = naxxTestRuntime();
    auto lair = new FakeLair;
    auto h = runtime.create(ScriptKind.instance, "instance_naxxramas");
    int ask(FakeLair host, typeof(h) of)
    {
        auto c = InstanceContext(host);
        runtime.raise(of, c, Asked(EntityRef.init, NaxxEncounter.sapphiron));
        return c.answerGiven;
    }
    {
        auto c = InstanceContext(lair);
        runtime.raise(h, c, Signal(EntityRef.init, NaxxEncounter.sapphiron, EncounterState.special));
        assert(c.checkpointRequested, "his birth is saved at once");
    }
    ByteWriter born;
    runtime.save(h, born);
    {
        auto c = InstanceContext(lair);
        runtime.tick(h, c, 22_000);
    }
    assert(lair.summoned.length == 1 && lair.summoned[0].entry == npcSapphiron);
    const sap = lair.summoned[0];
    {
        auto c = InstanceContext(lair);
        runtime.raise(h, c, CreatureLoaded(sap, true));
        runtime.raise(h, c, Signal(sap, NaxxEncounter.sapphiron, EncounterState.inProgress));
        assert(c.checkpointSummons == [sap], "his fight under way: he is saved with the copy");
    }
    {
        auto c = InstanceContext(lair);
        runtime.raise(h, c, Signal(sap, NaxxSignal.freezePlayer, 7));
        assert(lair.objects.length == 1 && lair.objects[0].entry == goIceBlock && lair.objectSeconds == [0],
            "the block stands until he lands");
        assert(c.checkpointSummons == lair.objects, "the block is saved with him");
    }
    const block = lair.objects[0];
    ByteWriter fighting;
    runtime.save(h, fighting);

    // A worker's crash with the player frozen: he and the block come back; each player back joins his fight.
    auto lair2 = new FakeLair;
    auto h2 = runtime.create(ScriptKind.instance, "instance_naxxramas");
    auto reader = ByteReader(fighting.data);
    assert(runtime.load(h2, reader));
    {
        auto c = InstanceContext(lair2);
        c.savedSummons = [sap, block];
        runtime.raise(h2, c, Restored());
        assert(c.waitingForPlayer && !c.releasedCheckpointActors.length);
    }
    assert(ask(lair2, h2) == EncounterState.inProgress);
    {
        auto c = InstanceContext(lair2);
        runtime.raise(h2, c, CreatureLoaded(sap, true));
        runtime.raise(h2, c, ObjectLoaded(block));
        runtime.raise(h2, c, PlayerEntered(EntityRef(7)));
        runtime.raise(h2, c, PlayerEntered(EntityRef(8)));
        runtime.tick(h2, c, 1000);
    }
    assert(lair2.zoned == [sap, sap] && !lair2.summoned.length, "back in his fight, and no second Sapphiron");
    {
        auto c = InstanceContext(lair2);
        runtime.raise(h2, c, Signal(sap, NaxxSignal.clearIceBlocks));
        assert(lair2.despawnedObjects == [block] && c.releasedCheckpointActors == [block],
            "he landed: the block melts");
    }
    {
        auto c = InstanceContext(lair2);
        runtime.raise(h2, c, Signal(sap, NaxxSignal.freezePlayer, 8));
        runtime.raise(h2, c, Signal(sap, NaxxEncounter.sapphiron, EncounterState.failed));
        assert(lair2.despawnedObjects.length == 2 && c.releasedCheckpointActors.canFind(sap)
            && c.releasedCheckpointActors.canFind(lair2.objects[0]), "a wipe lets him and his blocks go");
    }
    assert(ask(lair2, h2) == EncounterState.failed);

    // A save of his fight without him (an older one, or he was lost): the fight failed, and he comes again.
    auto lair3 = new FakeLair;
    auto h3 = runtime.create(ScriptKind.instance, "instance_naxxramas");
    reader = ByteReader(fighting.data);
    assert(runtime.load(h3, reader));
    {
        auto c = InstanceContext(lair3);
        c.savedSummons = [block];
        runtime.raise(h3, c, Restored());
        assert(c.releasedCheckpointActors == [block], "the block of a fight not resumed is let go");
        runtime.raise(h3, c, PlayerEntered(EntityRef(7)));
        runtime.tick(h3, c, 200);
    }
    assert(ask(lair3, h3) == EncounterState.failed && lair3.summoned.length == 1
        && lair3.summoned[0].entry == npcSapphiron, "the wing is shut: no Sapphiron to fight again");
    {
        auto c = InstanceContext(lair3);
        runtime.raise(h3, c, CreatureLoaded(lair3.summoned[0], true));
        runtime.raise(h3, c, PlayerEntered(EntityRef(8)));
        runtime.tick(h3, c, 200);
    }
    assert(lair3.summoned.length == 1, "he came twice");

    // Born before the crash, not come yet: he comes on the birth's timer, once.
    auto lair4 = new FakeLair;
    auto h4 = runtime.create(ScriptKind.instance, "instance_naxxramas");
    reader = ByteReader(born.data);
    assert(runtime.load(h4, reader));
    {
        auto c = InstanceContext(lair4);
        runtime.raise(h4, c, Restored());
        assert(c.waitingForPlayer, "his timer waits for the raid");
        runtime.raise(h4, c, PlayerEntered(EntityRef(7)));
        runtime.tick(h4, c, 21_000);
    }
    assert(!lair4.summoned.length, "he came before the birth's 22 seconds");
    {
        auto c = InstanceContext(lair4);
        runtime.tick(h4, c, 1000);
    }
    assert(lair4.summoned.length == 1);

    // Slain: his death is for the lockout, and nothing comes back.
    {
        auto c = InstanceContext(lair2);
        runtime.raise(h2, c, Signal(sap, NaxxEncounter.sapphiron, EncounterState.inProgress));
        runtime.raise(h2, c, CreatureDied(sap, EntityRef(7), true));
        assert(c.releasedCheckpointActors.canFind(sap));
    }
    ByteWriter slain;
    runtime.save(h2, slain);
    auto lair5 = new FakeLair;
    auto h5 = runtime.create(ScriptKind.instance, "instance_naxxramas");
    reader = ByteReader(slain.data);
    assert(runtime.load(h5, reader));
    {
        auto c = InstanceContext(lair5);
        runtime.raise(h5, c, Restored());
        runtime.raise(h5, c, PlayerEntered(EntityRef(7)));
        runtime.tick(h5, c, 30_000);
    }
    assert(ask(lair5, h5) == EncounterState.done && !lair5.summoned.length);
}

/**
 * Sapphiron asks the copy to save him after each change his crash must not lose, never before it: as he freezes a
 * player his saved state already counts the Icebolt and has the next one pending. Born he takes the raid at once;
 * come again after a wipe and a restart, he waits to be pulled. His breath, landed, is saved.
 */
unittest
{
    import dmangos.bytes : ByteReader, ByteWriter;
    import dmangos.scripting.state : loadScript;

    static class FakeFrostwyrm : BlackHole!CreatureHost
    {
        int lair = EncounterState.failed;
        bool zoned;
        Signal[] dungeon;
        void delegate(uint id) onSignal;
        override EntityRef hostSelf() { return EntityRef(0xF130_0000_0000_0100UL | (ulong(npcSapphiron) << 24)); }
        override uint hostHealthPercent() { return 80; }
        override int hostAskDungeon(uint) { return lair; }
        override void hostZoneCombat() { zoned = true; }
        override ActionResult hostCast(uint, EntityRef, bool) { return ActionResult.ok; }
        override ActionResult hostCastAs(EntityRef, uint, EntityRef, bool) { return ActionResult.ok; }
        override bool hostHasAura(EntityRef who, uint spell)
        {
            import dmangos.content.naxxramas_frostwyrm : Sapphiron;

            return who.isPlayer && spell == Sapphiron.icebolt;
        }
        override bool hostAlive(EntityRef) { return true; }
        override bool hostLocationOf(EntityRef who, out Location at)
        {
            at = Location(3532, -5236 + cast(float)(who.guid % 100), 137.7f);
            return true;
        }
        override size_t hostThreatList(EntityRef[] into)
        {
            into[0] = EntityRef(7);
            into[1] = EntityRef(8);
            return 2;
        }
        override void hostSignalDungeon(uint id, int value)
        {
            dungeon ~= Signal(EntityRef.init, id, value);
            if (onSignal !is null)
                onSignal(id);
        }
    }

    auto runtime = naxxTestRuntime();
    auto host = new FakeFrostwyrm;
    auto me = CreatureContext(host);
    auto h = runtime.create(ScriptKind.creature, "boss_sapphiron");
    runtime.raise(h, me, Spawned());
    assert(!host.zoned, "come again after a wipe, he waits to be pulled");
    auto born = new FakeFrostwyrm;
    born.lair = EncounterState.special;
    auto bornMe = CreatureContext(born);
    auto bh = runtime.create(ScriptKind.creature, "boss_sapphiron");
    runtime.raise(bh, bornMe, Spawned());
    assert(born.zoned, "born, he takes the raid in his lair");

    runtime.raise(h, me, EnteredCombat(EntityRef(7)));
    assert(host.dungeon[$ - 1].id == NaxxSignal.saveSapphiron, "his timers saved as the fight begins");
    runtime.tick(h, me, 46_000);
    assert(host.dungeon[$ - 1].id == NaxxSignal.saveSapphiron, "his rise saved");

    // What the copy saves as it makes the block.
    import dmangos.content.naxxramas_frostwyrm : Sapphiron;

    Sapphiron atFreeze;
    host.onSignal = (uint id) {
        if (id != NaxxSignal.freezePlayer)
            return;
        ByteWriter w;
        runtime.save(h, w);
        auto r = ByteReader(w.data);
        assert(loadScript(atFreeze, r));
    };
    runtime.tick(h, me, 8000);
    assert(host.dungeon[$ - 1].id == NaxxSignal.freezePlayer, "nobody frozen");
    assert(atFreeze.icebolts == 1 && atFreeze.frozen.length == 1 && atFreeze.splashed.length == 2
        && atFreeze.steps.remaining(Sapphiron.Step.icebolt) == 3000,
        "saved with the block before he counted the Icebolt and timed the next: a crash leaves him in the air "
        ~ "for good");
    host.onSignal = null;
    host.dungeon = null;
    runtime.raise(h, me, CreatureCastFinished(Sapphiron.frostBreath));
    assert(host.dungeon == [Signal(EntityRef.init, NaxxSignal.saveSapphiron, 0)], "his breath landed is not saved");
}
