/// The Shattered Halls on build 8606. July 2008 WoWWiki recorded the four converts, the
/// 20% Dark Spin, O'mrogg's target switches and Blade Dance's 30-second recovery.
/// The world spell lists supply the warlock's and ogre's combat clocks. The converts'
/// 90-second deadline and Bleed cooldown are OregonCore estimates; the period reports
/// give the timeout behavior but no stopwatch measurement. Dialogue pauses, the eight dance
/// stops and the assassins' placements and initial delay are estimates cross-checked with SD2.
///
/// The rest of the halls, after CMaNGOS-tbc's `instance_shattered_halls`, `shattered_hallsScripts`,
/// `boss_nethekurse` and `boss_warchief_kargath_bladefist` (lines, timers, places), the world DB and 2.4.3's
/// Spell.dbc:
/// - Nethekurse's taunting of his converts begins as a player comes to his door (its trigger, or the door used).
/// - The heroic execution: the first player in brings a quest giver of his side to the entrance; past Kargath's
///   trigger, before Omrogg or Kargath fell, three prisoners of that side and their Executioner come, Kargath's words,
///   and Kargath's Executioner on each player; at 55 minutes the first prisoner dies, at ten more the officer, at
///   fifteen more the last, each with Kargath's words and the next debuff. The Executioner is out of reach till
///   Kargath dies; his fight holds the count; his death with the officer alive gives each player the officer's
///   credit. The prisoners left answer the chest's loot conditions.
/// - The gauntlet: the Shattered Hand Scout, a player within 50 yards or attacking him, runs to Porung's hall with
///   his alarm and is gone; Porung's archers form ranks (his words), then a pair of Shattered Hand Zealots runs in
///   every twenty seconds and each archer shoots a flaming arrow every 15 to 17; Porung engaged, it stops; a zealot
///   finding nobody to fight, or nobody left, undoes it.
/// - The Shattered Hand Centurion sets his four gladiators sparring in pairs ("Fight!") now and then; one brought to
///   40% ends it ("That's enough. Now back off!"); a player's blow ends a pair's sparring.
/// - A Shattered Hand Legionnaire: Aura of Discipline, Pummel at a player casting, now and then a word as he is
///   pulled; a creature of his falling near him, he calls a Fel Orc Convert from his nearest door (one at a time) and
///   enrages.
/// - Kargath's Blade Dance Targets stand still, out of the fight.
/// (Own here: the scout's path and the zealots' run, which no database has (CMaNGOS's waypoint rows are not
/// public); a legionnaire's group known by who falls within 20 yards of him (CMaNGOS: its spawn group's string ids);
/// the dance targets kept alive for each dance; Porung's words yelled in his name if his part of the hall is not yet
/// loaded. Not done: the Blaze the flaming arrows leave burning, the sleeping and
/// dummy reinforcements of the sixth to eighth legionnaires, the gauntlet's spawn-group waves.)
module dmangos.content.shatteredhalls;

import std.algorithm.searching : canFind;
import core.time : Duration;
import dmangos.scripting;
import dmangos.scripting.encounter : between, retry;
import dmangos.scripting.state : appended, AppendedSince;

private enum : uint { warlock = 16_807, ogre = 16_809, chief = 16_808, convert = 17_083,
    fissure = 17_471, leftHead = 19_523, rightHead = 19_524, marker = 20_709, assassin = 17_695 }
enum Tag heroicMode = tag!"shatteredhalls.heroic_mode", peonHit = tag!"shatteredhalls.peon_hit",
    peonDied = tag!"shatteredhalls.peon_died", executeConvert = tag!"shatteredhalls.execute_convert",
    resetConverts = tag!"shatteredhalls.reset_converts";
private enum platform = Location(179, 289, -8);
enum Tag startIntro = tag!"shatteredhalls.start_intro", executionStart = tag!"shatteredhalls.execution_start",
    gauntletStart = tag!"shatteredhalls.gauntlet_start", gauntletFail = tag!"shatteredhalls.gauntlet_fail",
    friendFell = tag!"shatteredhalls.friend_fell", spar = tag!"shatteredhalls.spar",
    sparOver = tag!"shatteredhalls.spar_over",
    sparStop = tag!"shatteredhalls.spar_stop", sparBroken = tag!"shatteredhalls.spar_broken",
    heroicDone = tag!"shatteredhalls.heroic_done";
private enum : uint
{
    legionnaire = 16_700, scout = 17_693, zealot = 17_462, archer = 17_427, bloodGuard = 17_461, porung = 20_923,
    gladiator = 17_464, centurion = 17_465, executionerEntry = 17_301,
}

/// The heroic prisoners of each side (CMaNGOS-tbc's `aSoldiersLocs`): the quest giver at the entrance, then the
/// three before Kargath (the soldier, the private or scout, the officer).
private struct Soldier
{
    uint alliance, horde;
    Location at;
}
private immutable Soldier[5] soldiers = [
    Soldier(0, 17_294, Location(119.609, 256.127, -45.254, 5.133)),       // Drisella
    Soldier(17_288, 0, Location(131.106, 254.520, -45.236, 3.951)),       // Randy Whizzlesprocket
    Soldier(17_289, 17_295, Location(151.040, -91.558, 1.936, 1.559)),     // Rifleman Brownbeard, Korag Proudmane
    Soldier(17_292, 17_297, Location(150.669, -77.015, 1.933, 4.705)),     // Private Jacint, Scout Orgarr
    Soldier(17_290, 17_296, Location(138.241, -84.198, 1.907, 0.055)),     // Captain Alina, Captain Boneshatter
];
private immutable executionerPlace = Location(151.443, -84.439, 1.938, 6.283);
private immutable zealotGate = Location(520.062, 255.486, 2.033);
private immutable zealotRun = Location(497.0, 315.0, 2.03);

/// The heroic execution's stages: its count, and who dies at its end.
enum ExecutionEncounter : ubyte { firstPrisoner, officer, lastPrisoner, over }

@instance("instance_shattered_halls")
struct ShatteredHalls
{
    enum Step : ubyte { armFissure }
    Schedule!Step steps;
    @transient EntityRef[] fissures;
    EncounterState[3] fights;
    EntityRef[] converts;
    @transient EntityRef nethekurse, executioner;
    @transient EntityRef[2] doors;
    @appended EncounterState execution, gauntlet;
    @appended bool sideKnown, hordeSide;
    @appended ExecutionEncounter stage;
    @appended int countdownMs;   // till the next prisoner dies
    @appended bool countHeld;    // the Executioner fights: the count waits
    @appended EntityRef[3] prisoners;
    @transient EntityRef chiefRef, scoutRef, porungRef;
    @transient EntityRef[2] archers;
    @transient EntityRef[] legionnaires, waveZealots;
    // own timers: the execution's count (a beat a second), the gauntlet's words, waves and arrows.
    enum Clock : ubyte { count, porungWords, zealots, secondZealot, leftArrow, rightArrow }
    @appended Schedule!(Clock, 8) beats;
    @appended ubyte porungLine;
    @AppendedSince(2) EntityRef giver; // the heroic quest giver at the entrance

    private int index(uint entry)
    {
        switch (entry)
        {
        case warlock: return 0;
        case ogre: return 1;
        case chief: return 2;
        default: return -1;
        }
    }
    void on(ref InstanceContext copy, const ref Asked e)
    {
        const i = index(e.id);
        if (i >= 0) copy.answer(fights[i]);
        else if (e.id == heroicMode) copy.answer(copy.heroic);
        else if (e.id == heroicDone) copy.answer(fights[1] == EncounterState.done || fights[2] == EncounterState.done);
    }

    /// The chest's loot by the prisoners left (database conditions 0 to 3).
    void on(ref InstanceContext copy, const ref InstanceCondition e)
    {
        if (e.id > 3)
            return;
        uint left;
        foreach (one; prisoners)
            left += one && copy.alive(one);
        if (execution == EncounterState.notStarted)
            left = 3;
        copy.answer(e.id == left);
    }

    void on(ref InstanceContext copy, const ref PlayerEntered e)
    {
        if (!copy.heroic || (sideKnown && copy.alive(giver)))
            return;
        if (!sideKnown)
        {
            sideKnown = true;
            hordeSide = copy.horde(e.player);
        }
        const one = soldiers[hordeSide ? 0 : 1];
        giver = copy.summon(hordeSide ? one.horde : one.alliance, one.at); // (again in a copy loaded anew)
        copy.checkpoint();
    }

    void on(ref InstanceContext copy, const ref Signal e)
    {
        if (e.id == startIntro && fights[0] == EncounterState.notStarted && nethekurse)
            copy.signal(nethekurse, startIntro);
        else if (e.id == executionStart)
            startExecution(copy);
        else if (e.id == gauntletStart && gauntlet == EncounterState.notStarted)
            startGauntlet(copy);
        else if (e.id == gauntletFail && gauntlet == EncounterState.inProgress)
            failGauntlet(copy);
    }

    private void startExecution(ref InstanceContext copy)
    {
        if (!copy.heroic || execution != EncounterState.notStarted || fights[1] == EncounterState.done
                || fights[2] == EncounterState.done)
            return;
        execution = EncounterState.inProgress;
        foreach (k; 0 .. 3)
        {
            const one = soldiers[k + 2];
            prisoners[k] = copy.summon(hordeSide ? one.horde : one.alliance, one.at);
            if (prisoners[k])
                copy.checkpointCreature(prisoners[k]);
        }
        executioner = copy.summon(executionerEntry, executionerPlace);
        if (executioner)
        {
            copy.unitFlags(executioner, UnitFlag.uninteractible | UnitFlag.notAttackable, set: true);
            copy.checkpointCreature(executioner);
        }
        debuff(copy, 39_288); // Kargath's Executioner (55 minutes)
        if (chiefRef) // "The Alliance dares to intrude this far ...", "Thrall's false Horde dares to intrude ..."
            copy.sayText(chiefRef, hordeSide ? 13_722 : 13_721);
        stage = ExecutionEncounter.firstPrisoner;
        countdownMs = 55 * 60_000;
        beats.after(Clock.count, 1.seconds);
        copy.checkpoint();
    }

    private void debuff(ref InstanceContext copy, uint spell)
    {
        EntityRef[40] found;
        foreach (player; found[0 .. copy.players(found[])])
            copy.castSpell(player, spell, player);
    }

    /// A prisoner dies: Kargath's words, the next debuff and count.
    private void execute(ref InstanceContext copy)
    {
        static immutable uint[3] prisonerOf = [0, 2, 1]; // the soldier, the officer, the last
        const victim = prisoners[prisonerOf[stage]];
        if (victim && copy.alive(victim))
            copy.castSpell(victim, 7, victim); // Suicide
        final switch (stage)
        {
        case ExecutionEncounter.firstPrisoner:
            // "Execute one of the prisoners at once! Slay the dwarf first...", "... Slay the tauren first..."
            if (chiefRef)
                copy.sayText(chiefRef, hordeSide ? 13_725 : 13_724);
            debuff(copy, 39_289); // Kargath's Executioner (10 minutes)
            countdownMs = 10 * 60_000;
            break;
        case ExecutionEncounter.officer:
            if (chiefRef) // "It looks like we have a ranking officer among our captives... how amusing. ..."
                copy.sayText(chiefRef, hordeSide ? 13_727 : 13_726);
            debuff(copy, 39_290); // Kargath's Executioner (15 minutes)
            countdownMs = 15 * 60_000;
            break;
        case ExecutionEncounter.lastPrisoner:
            if (chiefRef) // "Slay the last prisoner. Maybe our intruders will reconsider their foolish actions now!"
                copy.sayText(chiefRef, 13_728);
            execution = EncounterState.failed;
            break;
        case ExecutionEncounter.over:
            break;
        }
        ++stage;
        copy.checkpoint();
    }

    private void startGauntlet(ref InstanceContext copy)
    {
        gauntlet = EncounterState.inProgress;
        porungLine = 0;
        beats.after(Clock.porungWords, 0.seconds);
    }

    private void failGauntlet(ref InstanceContext copy)
    {
        gauntlet = EncounterState.notStarted;
        foreach (one; waveZealots)
            copy.despawn(one);
        waveZealots = null;
        foreach (beat; [Clock.porungWords, Clock.zealots, Clock.secondZealot, Clock.leftArrow, Clock.rightArrow])
            beats.cancel(beat);
        if (scoutRef)
            copy.respawnCreature(scoutRef);
    }

    private void sendZealot(ref InstanceContext copy)
    {
        if (auto one = copy.summon(zealot, zealotGate, 150_000))
        {
            waveZealots ~= one;
            copy.moveTo(one, zealotRun, 2, run: true);
        }
    }

    void on(ref InstanceContext copy, Clock beat)
    {
        if (beat == Clock.count)
        {
            if (execution != EncounterState.inProgress)
                return;
            if (!countHeld && (countdownMs -= 1000) <= 0)
                execute(copy);
            if (execution == EncounterState.inProgress)
                beats.after(Clock.count, 1.seconds);
            return;
        }
        if (gauntlet != EncounterState.inProgress)
            return;
        final switch (beat)
        {
        case Clock.count: break;
        case Clock.porungWords:
            static immutable int[4] words = [
                -1_540_052, // "Archers, form ranks! On my mark!"
                -1_540_053, // "Ready!"
                -1_540_054, // "Aim!"
                -1_540_055, // "Fire!"
            ];
            if (porungRef)
                copy.say(porungRef, words[porungLine]);
            else // (his part of the hall not yet loaded: his yell in his name all the same)
                copy.zoneYell(copy.heroic ? porung : bloodGuard, words[porungLine]);
            if (porungLine == 1)
                foreach (one; archers)
                    if (one)
                        copy.castSpell(one, 30_952); // Shoot Flame Arrow
            if (++porungLine < words.length)
                beats.after(Clock.porungWords, porungLine == 1 ? 4.seconds : 1200.msecs);
            else
            {
                beats.after(Clock.zealots, 10.seconds);
                beats.after(Clock.leftArrow, 15.seconds);
                beats.after(Clock.rightArrow, 15.seconds);
            }
            break;
        case Clock.zealots:
            sendZealot(copy);
            beats.after(Clock.secondZealot, 350.msecs);
            beats.after(Clock.zealots, 20.seconds);
            break;
        case Clock.secondZealot: sendZealot(copy); break;
        case Clock.leftArrow, Clock.rightArrow:
            const one = archers[beat == Clock.leftArrow ? 0 : 1] ? archers[beat == Clock.leftArrow ? 0 : 1]
                : archers[0];
            if (one && copy.alive(one))
                copy.castSpell(one, 30_952); // Shoot Flame Arrow
            beats.after(beat, (15_000 + copy.random(2001)).msecs);
            break;
        }
    }

    /// A creature fell: each legionnaire within 20 yards of it hears of it.
    private void tellLegionnaires(ref InstanceContext copy, EntityRef fallen)
    {
        Location at, his;
        if (fallen.entry == legionnaire || !copy.locationOf(fallen, at))
            return;
        foreach (one; legionnaires)
            if (copy.alive(one) && copy.locationOf(one, his) && his.distanceSq(at) <= 20 * 20)
                copy.signal(one, friendFell);
    }
    void on(ref InstanceContext copy, const ref CreatureLoaded e)
    {
        if (e.creature.entry == 17_301 && copy.heroic)
        {
            executioner = e.creature;
            if (fights[2] == EncounterState.done) copy.unitFlags(executioner,
                UnitFlag.uninteractible | UnitFlag.notAttackable, set: false);
        }
        if (e.creature.entry == fissure && e.summoned)
        {
            fissures ~= e.creature;
            steps.after(Step.armFissure, 100.msecs);
        }
        if (e.creature.entry == warlock) nethekurse = e.creature;
        switch (e.creature.entry)
        {
        case chief: chiefRef = e.creature; break;
        case scout: if (!e.summoned) scoutRef = e.creature; break;
        case bloodGuard, porung: porungRef = e.creature; break;
        case archer:
            foreach (ref one; archers)
                if (!one || one == e.creature)
                {
                    one = e.creature;
                    break;
                }
            break;
        case legionnaire:
            if (!legionnaires.canFind(e.creature)) legionnaires ~= e.creature;
            break;
        default: break;
        }
        if (e.creature.entry != convert || converts.canFind(e.creature)) return;
        Location at;
        if (copy.locationOf(e.creature, at) && at.distanceSq(platform) < 40*40)
            converts ~= e.creature;
    }
    void on(ref InstanceContext copy, Step step)
    {
        foreach (c; fissures) copy.castSpell(c, 30_497);
        fissures = null;
    }
    void on(ref InstanceContext copy, const ref ObjectLoaded e)
    {
        if (e.object.entry != 182_539 && e.object.entry != 182_540) return;
        doors[e.object.entry - 182_539] = e.object;
        // The entrance also opens with its lock or from the sewers before the kill.
        if (fights[0] == EncounterState.done) copy.door(e.object, true);
    }
    void on(ref InstanceContext copy, const ref CreatureEngaged e)
    {
        if (e.creature.entry == executionerEntry && execution == EncounterState.inProgress)
            countHeld = true;
        if ((e.creature.entry == bloodGuard || e.creature.entry == porung) && gauntlet == EncounterState.inProgress)
        {
            gauntlet = EncounterState.special; // Porung fights: no more waves
            foreach (beat; [Clock.porungWords, Clock.zealots, Clock.secondZealot, Clock.leftArrow, Clock.rightArrow])
                beats.cancel(beat);
        }
        const i = index(e.creature.entry);
        if (i >= 0) fights[i] = EncounterState.inProgress;
        else if (fights[0] != EncounterState.done && converts.canFind(e.creature))
        {
            fights[0] = EncounterState.inProgress;
            copy.signal(nethekurse, peonHit);
        }
        else return;
        copy.checkpoint();
    }
    void on(ref InstanceContext copy, const ref CreatureDied e)
    {
        tellLegionnaires(copy, e.creature);
        if (e.creature.entry == bloodGuard || e.creature.entry == porung)
            gauntlet = EncounterState.done;
        if (e.creature.entry == executionerEntry && execution == EncounterState.inProgress)
        {
            execution = EncounterState.done;
            if (stage <= ExecutionEncounter.officer) // the officer lives: Imprisoned in the Citadel
                copy.killCreditAll(hordeSide ? soldiers[4].horde : soldiers[4].alliance);
            copy.checkpoint();
        }
        const i = index(e.creature.entry);
        if (i >= 0)
        {
            fights[i] = EncounterState.done;
            if (i == 0) foreach (d; doors) copy.door(d, true);
            if (i == 2 && executioner) copy.unitFlags(executioner, UnitFlag.uninteractible | UnitFlag.notAttackable,
                set: false);
        }
        else if (fights[0] != EncounterState.done && converts.canFind(e.creature))
        {
            int remaining;
            foreach (c; converts)
                if (c != e.creature && copy.alive(c)) ++remaining;
            copy.signal(nethekurse, peonDied, remaining);
            if (!remaining) copy.attack(nethekurse, copy.alive(e.killer) ? e.killer : copy.anyPlayer());
        }
        else return;
        copy.checkpoint();
    }
    void on(ref InstanceContext copy, const ref CreatureEvaded e)
    {
        if (e.creature.entry == executionerEntry)
            countHeld = false;
        if (e.creature.entry == zealot && gauntlet == EncounterState.inProgress && waveZealots.canFind(e.creature))
            failGauntlet(copy);
        auto i = index(e.creature.entry);
        if (i < 0)
        {
            if (!converts.canFind(e.creature) || fights[0] != EncounterState.inProgress) return;
            if (copy.alive(copy.victimOf(nethekurse))) return;
            foreach (c; converts)
                if (c != e.creature && copy.alive(c) && copy.alive(copy.victimOf(c))) return;
            i = 0;
        }
        if (fights[i] != EncounterState.inProgress) return;
        fights[i] = EncounterState.failed;
        if (i == 0)
        {
            foreach (c; converts)
            {
                copy.respawnCreature(c);
                copy.signal(c, resetConverts);
            }
            copy.signal(nethekurse, resetConverts);
        }
        copy.checkpoint();
    }
    void on(ref InstanceContext copy, const ref Restored e)
    {
        foreach (i, entry; [warlock, ogre, chief])
            if (fights[i] == EncounterState.inProgress)
            {
                fights[i] = copy.entryKilled(entry) ? EncounterState.done : EncounterState.failed;
                if (i == 0 && fights[i] == EncounterState.failed)
                    foreach (c; converts) copy.respawnCreature(c);
            }
        countHeld = false; // (his fight does not go on)
        bool saved = copy.hasSavedCreature(executionerEntry);
        foreach (one; prisoners)
            saved |= one && copy.hasSavedCreature(one);
        if (saved) // the prisoners and their Executioner come back with the first player
            copy.waitForPlayer();
        copy.checkpoint();
    }
}

@creature("mob_fel_orc_convert")
struct Convert
{
    enum Step : ubyte { bleed }
    Schedule!Step steps;
    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id == executeConvert) me.die();
        if (e.id == resetConverts && me.inCombat) me.evade();
    }
    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        if (me.random(5) == 0) me.sayText(16_697 + me.random(7));
        steps.after(Step.bleed, 3.seconds);
    }
    void on(ref CreatureContext me, Step step)
    {
        if (me.inCombat) steps.after(step, me.castSpell(30_478) == ActionResult.ok ? 15.seconds : retry);
    }
}

@creature("boss_grand_warlock_nethekurse")
struct Nethekurse
{
    enum Step : ubyte { taunt, execute, cleave, fissure, coil }
    Schedule!Step steps;
    int dead;
    bool heroic, spinning, started;

    private void reset(ref CreatureContext me)
    {
        steps.clear();
        dead = 0;
        spinning = started = false;
        me.reactState(Reaction.defensive);
        me.rooted(on: false);
        me.melee(on: true);
        me.combatMovement(on: true);
        // Dark Spin's health condition is part of this encounter's phase transition.
        me.spellList(uint.max);
    }
    void on(ref CreatureContext me, const ref Spawned e) { reset(me); }
    void on(ref CreatureContext me, const ref Reset e) { reset(me); }
    void on(ref CreatureContext me, const ref UnitInSight e)
    {
        if (!started && e.unit.isPlayer && me.distanceTo(e.unit) < 45 && !me.inCombat)
        {
            started = true;
            steps.after(Step.taunt, 1.seconds);
        }
    }
    void on(ref CreatureContext me, const ref Signal e)
    {
        if (me.inCombat) return;
        if (e.id == resetConverts) { reset(me); return; }
        if (e.id == startIntro && !started)
        {
            started = true;
            steps.after(Step.taunt, 1.msecs);
            return;
        }
        if (e.id == peonHit)
        {
            enum lines = [15_569u, 15_575u, 15_573u, 15_572u];
            me.sayText(lines[me.random(4)]);
            if (!steps.pending(Step.execute)) steps.after(Step.execute, 90.seconds);
        }
        if (e.id == peonDied)
        {
            enum lines = [15_579u, 15_584u, 15_582u];
            me.sayText(lines[me.random(3)]);
            dead = 4 - e.value;
            if (dead == 4) me.reactState(Reaction.aggressive);
        }
    }
    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        me.sayText(dead == 4 ? 15_589 : dead ? 15_595 : 15_594);
        heroic = me.askDungeon(heroicMode) != 0;
        steps.clear();
        steps.after(Step.cleave, 5.seconds);
        steps.after(Step.fissure, 8.seconds);
        steps.after(Step.coil, 20.seconds);
    }
    private void torture(ref CreatureContext me, Step step)
    {
        EntityRef[8] peers;
        const count = me.creaturesNearby(convert, 40, peers[]);
        if (!count) return;
        if (step == Step.execute)
        {
            foreach (c; peers[0 .. count]) me.signal(c, executeConvert);
            return;
        }
        const which = me.random(3);
        me.sayText([14_130u,14_132u,14_148u][which]);
        const target = peers[me.random(cast(uint)count)];
        if (which == 0) me.castAs(target, 30_735, target, triggered: true);
        else if (which == 1) me.castSpell(30_741, target, triggered: true);
        else me.castSpell(30_744, target, triggered: true);
        steps.after(step, between(me, 30_000, 35_000));
    }
    void on(ref CreatureContext me, Step step)
    {
        if (!me.inCombat) { if (step == Step.taunt || step == Step.execute) torture(me, step); return; }
        if (spinning) return;
        final switch (step)
        {
        case Step.taunt, Step.execute: break;
        case Step.cleave:
            steps.after(step, me.castSpell(heroic ? 35_953 : 30_495) == ActionResult.ok ? between(me, 6000, 8500)
                : retry);
            break;
        case Step.coil:
            steps.after(step, me.castSpell(30_500, me.randomTarget()) == ActionResult.ok ? between(me, 15_000, 20_000)
                : retry);
            break;
        case Step.fissure:
            steps.after(step, me.castSpell(30_496, me.randomTarget()) == ActionResult.ok ? between(me, 7500, 15_000)
                : retry);
            break;
        }
    }
    void on(ref CreatureContext me, const ref Damaged e)
    {
        if (spinning || !e.after || !e.crossed(20)) return;
        spinning = true;
        me.interrupt();
        me.combatMovement(on: false);
        me.rooted(on: true);
        me.castSelf(30_502, triggered: true);
    }
    void on(ref CreatureContext me, const ref KilledUnit e)
    {
        if (e.victim.isPlayer) me.sayText(16_863 + me.random(4));
    }
    void on(ref CreatureContext me, const ref Died e) { me.sayText(16_862); }
}

@creature("mob_omrogg_heads")
struct TalkingHead
{
    enum Step : ubyte { lastLine }
    Schedule!Step steps;
    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.reactState(Reaction.passive);
        me.melee(on: false);
    }
    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id == rightHead) steps.after(Step.lastLine, 2.seconds);
    }
    void on(ref CreatureContext me, Step step) { me.sayText(16_925); me.despawn(3000); }
}

@creature("boss_warbringer_omrogg")
struct Omrogg
{
    enum Step : ubyte { maul, blast, change, fear, clap, reply, retort, slayReply }
    Schedule!Step steps;
    EntityRef left, right;
    uint reply, retort;
    bool heroic, secondBlast, reversed;

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        heroic = me.askDungeon(heroicMode) != 0;
        // The spell-list clocks include the dummy Beatdown. Synchronize its threat change
        // and the heads' dialogue with the successful cast.
        me.spellList(uint.max);
        auto at = me.location;
        at.z += 4;
        left = me.summon(leftHead, at);
        right = me.summon(rightHead, at);
        const line = me.random(3);
        me.sayAs(left, [14_046u,14_048u,19_842u][line]);
        reply = [14_047u,16_916u,16_919u][line];
        reversed = false;
        retort = 0;
        steps.after(Step.reply, 2500.msecs);
        steps.after(Step.maul, 25.seconds);
        steps.after(Step.change, 30.seconds);
        steps.after(Step.fear, 8.seconds);
        steps.after(Step.clap, 15.seconds);
    }
    private void tradeTargets(ref CreatureContext me)
    {
        auto other = me.selectTarget(Pick.random, PickFilter.player | PickFilter.notVictim);
        if (!other) return;
        me.resetThreat();
        me.addThreat(other, 1);
        me.attack(other);
        const line = me.random(4);
        reversed = line == 1;
        me.sayAs(reversed ? right : left, [16_898u,16_901u,16_895u,14_043u][line]);
        reply = [16_899u,16_902u,16_896u,14_044u][line];
        retort = [16_900u,16_903u,16_917u,14_045u][line];
        steps.after(Step.reply, 2500.msecs);
    }
    void on(ref CreatureContext me, Step step)
    {
        if (!me.inCombat) return;
        final switch (step)
        {
        case Step.maul:
            if (me.castSelf(heroic ? 36_056 : 30_598) != ActionResult.ok) { steps.after(step, retry); break; }
            me.sayText(16_402);
            secondBlast = false;
            // Build 8606 has an 18-second periodic trigger on Maul. The server-only
            // child 30620 has no client row. Period guides report a second wave shortly after.
            steps.after(Step.blast, 18.seconds);
            steps.after(step, 40.seconds);
            break;
        case Step.blast:
            if (me.castSelf(30_600) != ActionResult.ok) { steps.after(step, retry); break; }
            // Five seconds between waves is an OregonCore estimate.
            if (!secondBlast) { secondBlast = true; steps.after(step, 5.seconds); }
            break;
        case Step.change:
            if (me.castSelf(30_618) != ActionResult.ok) { steps.after(step, retry); break; }
            tradeTargets(me);
            steps.after(step, between(me, 25_000, 40_000));
            break;
        case Step.fear:
            steps.after(step, me.castSelf(30_584) == ActionResult.ok ? between(me, 15_000, 35_000) : retry);
            break;
        case Step.clap:
            steps.after(step, me.castSelf(30_633) == ActionResult.ok ? between(me, 15_000, 30_000) : retry);
            break;
        case Step.reply:
            me.sayAs(reversed ? left : right, reply);
            if (retort) steps.after(Step.retort, 2500.msecs);
            break;
        case Step.retort: me.sayAs(reversed ? right : left, retort); break;
        case Step.slayReply: me.sayAs(right, 16_923); break;
        }
    }
    void on(ref CreatureContext me, const ref KilledUnit e)
    {
        if (!e.victim.isPlayer) return;
        if (me.random(2)) me.sayAs(right, 16_921);
        else { me.sayAs(left, 16_922); steps.after(Step.slayReply, 2500.msecs); }
    }
    void on(ref CreatureContext me, const ref Evaded e)
    {
        steps.clear();
        me.despawn(left);
        me.despawn(right);
    }
    void on(ref CreatureContext me, const ref Died e)
    {
        steps.clear();
        me.sayAs(left, 16_924);
        me.despawn(left, 3000);
        me.signal(right, rightHead);
    }
}

/// Kargath's numbers that period accounts and ScriptDev2 disagree on, or that are estimates (`.tune show
/// boss_warchief_kargath_bladefist`).
@tunables("boss_warchief_kargath_bladefist")
struct BladefistNumbers
{
    @source("period account (warcraft.wiki.gg oldid 3848340); ScriptDev2: 45 s") Duration firstDance = 30.seconds;
    @source("LittleWigs 2008 timer") Duration danceEvery = 30.seconds;
    @source("estimate: eight points, as ScriptDev2") uint dancePoints = 8;
    @source("estimate: period runs record guards coming faster") uint firstGuardSeconds = 20;
    @source("estimate") uint lastGuardSeconds = 8;
}

@creature("boss_warchief_kargath_bladefist")
struct Bladefist
{
    enum Step : ubyte { dance, charge, strike, guards, assassins }
    Schedule!Step steps;
    EntityRef[] points, adds;
    EntityRef destination;
    uint strikes, guardInterval;
    bool heroic;

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        heroic = me.askDungeon(heroicMode) != 0;
        me.castSelf(19_818, triggered: true);
        me.sayText([17_614u,17_616u,17_617u][me.random(3)]);
        steps.after(Step.assassins, 5.seconds);
        steps.after(Step.guards, 30.seconds);
        steps.after(Step.dance, tuned!BladefistNumbers.firstDance);
        guardInterval = tuned!BladefistNumbers.firstGuardSeconds;
    }
    private void beginDance(ref CreatureContext me)
    {
        EntityRef[40] targets;
        const count = me.creaturesNearby(marker, 60, targets[]);
        if (!count) { steps.after(Step.dance, 1.seconds); return; }
        points = targets[0 .. count].dup;
        strikes = 0;
        me.melee(on: false);
        me.combatMovement(on: false);
        steps.after(Step.charge, 0.msecs);
    }
    private void chargePoint(ref CreatureContext me)
    {
        // The target creatures are map placements. SD2 estimates eight different points per dance.
        const i = me.random(cast(uint)points.length);
        destination = points[i];
        points[i] = points[$-1];
        points.length--;
        Location at;
        if (me.locationOf(destination, at))
        {
            if (me.castSpell(30_751, destination, triggered: true) != ActionResult.ok)
                me.moveNow(at, 1);
            steps.after(Step.strike, 400.msecs);
        }
        else nextPoint(me);
    }
    private void nextPoint(ref CreatureContext me)
    {
        if (++strikes < tuned!BladefistNumbers.dancePoints
            && points.length) { steps.after(Step.charge, 500.msecs); return; }
        me.combatMovement(on: true);
        me.melee(on: true);
        if (heroic)
            if (auto target = me.selectTarget(Pick.farthest, PickFilter.player)) me.castSpell(25_821, target);
        steps.after(Step.dance, tuned!BladefistNumbers.danceEvery);
    }
    private void sendGuard(ref CreatureContext me)
    {
        enum guards = [17_621u, 17_622u, 17_623u];
        auto portal = me.creatureNearby(17_611, 150);
        Location at;
        if (!me.locationOf(portal, at)) at = Location(337, -84, 2);
        if (auto guard = me.summon(guards[me.random(3)], at, 24_000, me.randomTarget())) adds ~= guard;
        steps.after(Step.guards, guardInterval.seconds);
        // Period runs record increasingly frequent guards; the ramp's ends are estimates.
        if (guardInterval > tuned!BladefistNumbers.lastGuardSeconds) --guardInterval;
    }
    void on(ref CreatureContext me, Step step)
    {
        if (!me.inCombat) return;
        final switch (step)
        {
        case Step.dance: beginDance(me); break;
        case Step.charge: chargePoint(me); break;
        case Step.strike:
            if (me.moving && me.distanceTo(destination) > 5) { steps.after(step, 100.msecs); break; }
            me.castSelf(30_739, triggered: true);
            nextPoint(me);
            break;
        case Step.guards: sendGuard(me); break;
        case Step.assassins:
            foreach (x; [275.1f, 184.2f])
                foreach (y; [-76.3f,-92.3f])
                    if (auto guard = me.summon(assassin, Location(x,y,2.3f), 0)) adds ~= guard;
            break;
        }
    }
    void on(ref CreatureContext me, const ref SummonedDied e)
    {
        import std.algorithm.mutation : remove;
        adds = adds.remove!(c => c == e.summoned);
    }
    private void finish(ref CreatureContext me)
    {
        steps.clear();
        const retiring = adds;
        adds = points = null;
        foreach (c; retiring) me.despawn(c);
        me.combatMovement(on: true);
        me.melee(on: true);
    }
    void on(ref CreatureContext me, const ref Evaded e) { finish(me); me.sayText(18_367); }
    void on(ref CreatureContext me, const ref Died e) { finish(me); me.sayText(17_621); }
    void on(ref CreatureContext me, const ref KilledUnit e)
    {
        if (e.victim.isPlayer) me.sayText(17_619 + me.random(2));
    }
}

/// Nethekurse's door, its trigger (`at_shh_netherkurse`): his taunting of his converts begins.
@areaTrigger("at_shh_netherkurse")
struct NethekurseTrigger
{
    void on(ref AreaTriggerContext at, const ref TriggerEntered e) { at.signalDungeon(startIntro); }
}

/// The Grand Warlock Chamber Door: used before Nethekurse fell, it begins his taunting and stays shut.
@gameObject("go_netherkurse_door")
struct NethekurseDoor
{
    void on(ref GameObjectContext go, const ref ObjectUsed e)
    {
        if (go.askDungeon(warlock) == EncounterState.done)
            return;
        go.signalDungeon(startIntro);
        go.consume();
    }
}

/// Kargath's trigger on heroic (`at_shattered_halls`): the execution of the prisoners begins, while Omrogg and
/// Kargath live.
@areaTrigger("at_shattered_halls")
struct ExecutionTrigger
{
    void on(ref AreaTriggerContext at, const ref TriggerEntered e)
    {
        if (at.askDungeon(heroicMode) && !at.askDungeon(heroicDone))
            at.signalDungeon(executionStart);
    }
}

/// A Blade Dance Target: a place of Kargath's dance, still and out of every fight (kept alive for the next dance).
@creature("npc_blade_dance_target")
struct BladeDanceTarget
{
    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.reactState(Reaction.passive);
        me.rooted(on: true);
        me.melee(on: false);
        me.deathPrevention(on: true);
    }
}

/// The Shattered Hand Centurion: his four gladiators set sparring in pairs now and then, and stopped when one is
/// down to 40%.
@creature("npc_shattered_hand_centurion")
struct Centurion
{
    // own timers: the next sparring 10 to 25 seconds after the last (CMaNGOS's).
    enum Step : ubyte { spar }
    Schedule!Step steps;
    bool sparring;

    private void wait(ref CreatureContext me)
    {
        sparring = false;
        steps.after(Step.spar, between(me, 10_000, 25_000));
    }

    void on(ref CreatureContext me, const ref Spawned e) { wait(me); }
    void on(ref CreatureContext me, const ref Reset e) { wait(me); }

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        me.sayText(16_697 + me.random(7)); // one of the seven battle cries
    }

    void on(ref CreatureContext me, Step step)
    {
        if (me.inCombat || sparring)
            return;
        EntityRef[8] found;
        const n = me.creaturesNearby(gladiator, 10, found[]);
        if (n != 4)
            return wait(me);
        foreach (pair; 0 .. 2) // each pair on a side of the sparring's own factions
        {
            const a = found[pair * 2], b = found[pair * 2 + 1];
            me.setFactionOf(a, 1693);
            me.setFactionOf(b, 1692);
            me.attack(a, b);
            me.attack(b, a);
            me.signal(a, spar);
            me.signal(b, spar);
        }
        me.sayText(14_134); // "Fight!"
        sparring = true;
    }

    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id != sparOver || me.inCombat || !sparring)
            return;
        me.emote(25); // (points)
        me.sayText(14_135); // "That's enough. Now back off!"
        EntityRef[8] found;
        foreach (one; found[0 .. me.creaturesNearby(gladiator, 20, found[])])
            me.signal(one, sparStop);
        wait(me);
    }
}

/// A Shattered Hand Gladiator: sparring with another at its centurion's word (he sets each on a side of the
/// sparring's own factions), till one is at 40% or a player strikes.
@creature("npc_shattered_hand_gladiator")
struct Gladiator
{
    // own timers: the second between the centurion's word and its return home.
    enum Step : ubyte { home }
    Schedule!Step steps;
    EntityRef partner;
    bool sparring;

    void on(ref CreatureContext me, const ref Spawned e) { doubleAttack(me); }

    void on(ref CreatureContext me, const ref Reset e)
    {
        sparring = false;
        doubleAttack(me);
    }

    private void doubleAttack(ref CreatureContext me)
    {
        if (!me.hasAura(me.self, 19_818))
            me.castSelf(19_818, triggered: true); // Double Attack
    }

    /// Back to its own faction, the partner off its list.
    private void end(ref CreatureContext me)
    {
        if (!sparring)
            return;
        sparring = false;
        me.modifyThreat(partner, -100);
        me.setFaction(0); // its template's again
    }

    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id == spar)
        {
            sparring = true;
            partner = me.victim;
        }
        else if (e.id == sparStop && sparring)
        {
            me.emote(2); // (bows)
            end(me);
            steps.after(Step.home, 1.seconds);
        }
        else if (e.id == sparBroken)
            end(me);
    }

    void on(ref CreatureContext me, Step step) { me.evade(); }

    void on(ref CreatureContext me, const ref Damaged e)
    {
        if (!sparring)
            return;
        if (!e.attacker.isPlayer)
            partner = e.attacker;
        if (e.attacker.isPlayer)
        {
            me.signal(partner, sparBroken);
            end(me);
        }
        else if (e.crossed(40))
            if (const boss = me.creatureNearby(centurion, 15))
                me.signal(boss, sparOver);
    }
}

/// A Shattered Hand Legionnaire: Aura of Discipline, Pummel at a casting player, a fel orc called as one of his
/// falls near him, and Enrage.
@creature("npc_shattered_hand_legionnaire")
struct Legionnaire
{
    static immutable Ability[] abilities = [
        { label: "discipline", spell: 30_472, aim: Aim.self, first: span(0, 5000), every: span(240_000) },
        { label: "pummel", spell: 15_615, aim: Aim.randomPlayer, first: span(10_000, 15_000),
            every: span(10_000, 15_000),
          when: When(Who.target, UnitTest(33, 5, 0)) }, // a player casting
    ];
    Abilities!abilities casts;
    // own timers: a called fel orc's 5 to 15 seconds' wait after the last one fell.
    enum Step : ubyte { ready }
    Schedule!Step steps;
    EntityRef reinforcement;
    bool waiting;

    /// The doors his fel orcs come from (CMaNGOS-tbc's `FelOrcSpawnCoords`).
    static immutable Location[5] doors = [
        Location(79.9949, 111.5607, -13.1384, 4.6949), Location(61.1264, 110.8250, -13.1384, 6.1784),
        Location(88.4735, 187.3315, -13.1929, 3.144), Location(78.6885, 218.2196, -13.2166, 4.013),
        Location(83.5307, 250.5344, -13.1131, 3.060),
    ];

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        static immutable uint[7] cries = [16_700, 16_703, 16_698, 16_701, 16_702, 16_697, 16_699];
        if (me.random(5) > 2)
            me.sayText(cries[me.random(7)]);
    }

    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id != friendFell)
            return;
        if (!waiting && !reinforcement)
            callFelOrc(me);
        if (me.inCombat && me.victim && !me.hasAura(me.self, 30_485))
        {
            me.castSelf(30_485); // Enrage
            me.sayText(1151); // "%s goes into a rage after seeing a friend fall in battle!"
        }
    }

    private void callFelOrc(ref CreatureContext me)
    {
        const here = me.location;
        int best = -1;
        foreach (i, door; doors)
            if (here.distanceSq(door) <= 60 * 60 && (best < 0 || here.distanceSq(door) < here.distanceSq(doors[best])))
                best = cast(int) i;
        if (best < 0)
            return;
        reinforcement = me.summon(convert, doors[best], 20_000 + me.random(5001),
            me.victim ? me.victim : me.playerNearby(60));
        if (!reinforcement)
            return;
        static immutable uint[7] calls = [16_356, 16_357, 16_358, 16_359, 16_360, 16_361, 16_362];
        me.sayText(calls[me.random(7)]); // "Fighter down!", "Replacement, quickly!", ...
    }

    void on(ref CreatureContext me, const ref SummonedDied e)
    {
        if (e.summoned != reinforcement)
            return;
        reinforcement = EntityRef.init;
        waiting = true;
        steps.after(Step.ready, between(me, 5000, 15_000));
    }

    void on(ref CreatureContext me, Step step) { waiting = false; }
}

/// The Shattered Hand Scout: a player near or striking him, he runs to Porung's hall with his alarm, the gauntlet
/// begins, and he is gone.
@creature("npc_shattered_hand_scout")
struct Scout
{
    static immutable Area[] areas = [around("seen", 50, once: true)];
    Watched!areas watched;
    /// His run along the hall (own: the world DB has no path for him).
    static immutable Location[4] run = [
        Location(380, 315, 2.0), Location(420, 315, 2.0), Location(460, 315, 2.0), Location(497, 315, 2.0),
    ];
    bool running;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        running = false;
        me.reactState(Reaction.passive);
    }

    void on(ref CreatureContext me, Arrived!"seen" e) { start(me); }
    void on(ref CreatureContext me, const ref EnteredCombat e) { start(me); }

    private void start(ref CreatureContext me)
    {
        if (running)
            return;
        running = true;
        me.say(-1_540_051); // "Invaders have breached the defenses!"
        me.combatMovement(on: false);
        next(me, 0);
    }

    private void next(ref CreatureContext me, uint point)
    {
        if (me.inCombat)
            me.moveNow(run[point], point + 1, run: true);
        else
            me.moveTo(run[point], point + 1, run: true);
    }

    void on(ref CreatureContext me, const ref MovementDone e)
    {
        if (!running || e.point == 0 || e.point > run.length)
            return;
        if (e.point < run.length)
            return next(me, e.point);
        me.signalDungeon(gauntletStart);
        me.despawn();
    }
}

/// A Shattered Hand Zealot of the gauntlet: run in from the gate, it fights whoever is in the copy, or the gauntlet
/// is undone.
@creature("npc_shattered_hand_zealot")
struct Zealot
{
    void on(ref CreatureContext me, const ref Spawned e)
    {
        if (me.owner || me.location.distanceSq(zealotGate) < 4)
            me.emoteState(333); // (ready, one-handed)
    }

    void on(ref CreatureContext me, const ref MovementDone e)
    {
        if (e.point != 2 || !me.alive(me.self))
            return;
        me.zoneCombat();
        if (!me.inCombat)
            me.signalDungeon(gauntletFail);
    }
}
