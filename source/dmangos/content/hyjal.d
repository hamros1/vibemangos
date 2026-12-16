/// Battle for Mount Hyjal (map 534): the instance's waves, the bases and their leaders.
///
/// Facts from CMaNGOS-tbc's `hyjal.cpp` and `hyjalAI.cpp` (their order of things, waves, timers and places), 2.4.3's
/// Spell.dbc (each spell below is there unless said), broadcast_text (each line) and the world's paths and scripts
/// (the waves' ways into the bases, the retreats).
/// - Jaina asked: eight waves on the Alliance base, the next when one is cleared or its time is up, the frame showing
///   the wave and the invaders left; then Rage Winterchill. Asked again: eight more, then Anetheron. His death opens
///   the portal to the Horde encampment; asked a last time, Jaina's words, the Alliance pulls back (the base overrun
///   behind it: buildings burning, its ghouls and gargoyles; five Ancient Gem Veins).
/// - Thrall the same: Kaz'rogal, Azgalor (8 Giant Infernals raining in three of his waves); Azgalor's death opens the
///   portal to the Night Elf village; asked, the Horde pulls back with Jaina, the encampment overrun (20 infernals),
///   and Archimonde at Nordrassil. His pull: the village overrun.
/// - Jaina and Thrall fight beside their bases (Jaina: Blizzard, Pyroblast, her Water Elementals; Thrall: Chain
///   Lightning, his wolves; Tyrande: Starfall, Trueshot Aura), with their words when struck and to rally their
///   people. Jaina or Thrall falling, or nobody left, the event is lost: all gone, back five minutes on.
/// - Tyrande gives a Tear of the Goddess to a player without one while Archimonde lives.
/// (Not done: the first wave's creatures give experience and loot; Jaina's call for help under 20% (its text is
/// empty here). Done in the script, as 2.4.3 or this engine has it not: Tyrande's Tears given at once (2.4.3 has not
/// Summon Tears of the Goddess); the Giant Infernals summoned where the rain's missiles land (2.4.3 has not their
/// summoning spell); the end of each retreat timed here (the engine's AI events reach EventAI only).)
module dmangos.content.hyjal;

import dmangos.scripting;
import dmangos.scripting.state : appended;
import dmangos.content.hyjaldata;
import core.time : Duration;

enum : uint
{
    winterchill = 17_767, anetheron = 17_808, kazrogal = 17_888, azgalor = 17_842, archimonde = 17_968,
    jaina = 17_772, thrall = 17_852, tyrande = 17_948, despawnTrigger = 18_410, infernalRelay = 18_242,
    infernalTarget = 21_075, giantInfernal = 17_908, toweringInfernal = 17_818, lesserDoomguard = 17_864,
    gemVein = 185_557, roaringFlame = 182_260, hordePortal = 182_060, elfPortal = 182_061, buildingTrigger = 18_304,
}

/// The bases: the Alliance's, the Horde's, the Night Elves'.
enum Base : ubyte { alliance, horde, elf }

/// What a leader starts (to the instance, its value).
enum Begin : ubyte { jainaFirst, jainaSecond, jainaWin, thrallFirst, thrallSecond, thrallWin }

/// Asked of the instance, and the `Begin` after it: whether it may start now.
private enum uint mayBegin = 1;

enum Tag hyjalBegin = tag!"hyjal.begin"; /// a leader asked (to the instance; value: `Begin`)
enum Tag hyjalWon = tag!"hyjal.won"; /// a retreat done: its base gone (to the instance)
enum Tag leaderRetreat = tag!"hyjal.retreat"; /// pull back (to a leader; value 1: walk away)
enum Tag leaderLost = tag!"hyjal.lost"; /// the event lost: its words (to a leader)
enum Tag leaderBossDead = tag!"hyjal.boss_dead"; /// a boss of its base dead: no more rallying (to a leader)
enum Tag soulCharge = tag!"hyjal.soul_charge"; /// a player died near Archimonde (to him; value: its guid)

/// The encounters, in order.
enum HyjalEncounter : ubyte { winterchill, anetheron, kazrogal, azgalor, archimonde }

/// The fight of a boss of `entry`; -1 if none.
int fightOf(uint entry)
{
    switch (entry)
    {
    case winterchill: return HyjalEncounter.winterchill;
    case anetheron: return HyjalEncounter.anetheron;
    case kazrogal: return HyjalEncounter.kazrogal;
    case azgalor: return HyjalEncounter.azgalor;
    case archimonde: return HyjalEncounter.archimonde;
    default: return -1;
    }
}

/// Whether `entry` is of the Scourge and Legion waves (or a boss of them).
bool isWaveEntry(uint entry)
{
    switch (entry)
    {
    case 17_895, 17_899, 17_898, 17_905, 17_897, 17_906, 17_907, giantInfernal, 17_916: return true;
    case winterchill, anetheron, kazrogal, azgalor: return true;
    default: return false;
    }
}

/// The base a defender of `entry` stands for; -1 if none.
int baseOf(uint entry)
{
    switch (entry)
    {
    case 18_001, 17_931, 17_920, 17_919, 17_921, 17_928, 17_922: return Base.alliance;
    case 17_854, 17_934, 17_936, 17_932, 18_036, 17_933, 17_935, 17_937: return Base.horde;
    case tyrande, 18_502, 3794, 3795, 18_487, 18_486, 18_485, 17_943, 17_945, 17_944: return Base.elf;
    default: return -1;
    }
}

private enum : uint { hudShown = 2453, enemyCount = 2454, waveShown = 2842 }

/// A wave's way: one of its entry's paths (`creature_movement_template.PathId`); 0: none.
uint pathOf(WavePath path, uint roll)
{
    final switch (path)
    {
    case WavePath.none: return 0;
    case WavePath.allyGround, WavePath.hordeGargoyle1: return 1 + roll % 3;
    case WavePath.hordeGround, WavePath.hordeGargoyle2: return 7 + roll % 3;
    case WavePath.hordeFrostWyrm1: return 1;
    case WavePath.hordeFrostWyrm2: return 2;
    case WavePath.nelfGround: return 13 + roll % 3;
    }
}

@instance("instance_hyjal")
struct HyjalSummit
{
    EncounterState[HyjalEncounter.max + 1] fights;
    @transient ubyte waveAt, invasionAt; // the wave last sent, the invasion wave last sent
    @transient EntityRef jainaOne, thrallOne, archimondeOne, trigger;
    @transient EntityRef[64][3] bases; // each base's defenders
    @transient ubyte[3] baseCount;
    @transient EntityRef[64] waveSpawns; // the waves' creatures counted, and their bosses
    @transient ubyte waveCount;
    @transient EntityRef[100][3] overrun; // each base's overrunning creatures
    @transient ubyte[3] overrunCount;
    @transient EntityRef[32] additional; // Towering Infernals, Lesser Doomguards
    @transient ubyte additionalCount;
    @transient uint enemies; // the frame's count of invaders
    @transient bool hud, started;
    @transient EntityRef[8] relays, targets; // the infernal rain's, by spawn
    @transient ubyte relayCount, targetCount;
    @transient EntityRef[2] portals; // to the Horde encampment, to the Night Elf village
    @transient ubyte[20] rain; // each infernal's relay
    @transient ubyte rainCount, rainAt;
    @transient uint[20] landMs; // each infernal's landing, from the rain's start
    @transient ubyte[20] landOrder; // the infernals by their landing
    @transient ubyte landAt;
    // own timers: CMaNGOS-tbc's: the next wave (or invasion wave) at its wave's time; the infernal rain (the first at
    // once, the second two seconds on, then one each 1.2 seconds); the event back five minutes after it is lost;
    // Archimonde back thirty seconds after a wipe; a look each two seconds for players; each Giant Infernal where its
    // missile lands (20 yards a second).
    enum Step : ubyte { wave, invasion, infernal, land, restart, archimondeBack, players }
    Schedule!Step steps;
    @appended bool[2] left; // the Alliance and the Horde pulled back and gone: their placed people stay away
    @transient bool[2] leaving; // their retreat asked

    void on(ref InstanceContext copy, const ref Restored e)
    {
        // The waves' and the overruns' creatures went with the map: what was to follow them too.
        foreach (step; [Step.wave, Step.invasion, Step.infernal, Step.land])
            steps.cancel(step);
        foreach (ref fight; fights)
            if (fight == EncounterState.inProgress)
                fight = EncounterState.notStarted;
    }

    void on(ref InstanceContext copy, const ref CreatureLoaded e)
    {
        const entry = e.creature.entry;
        const base = baseOf(entry);
        if (!e.summoned && ((left[Base.alliance] && (base == Base.alliance || entry == jaina))
            || (left[Base.horde] && (base == Base.horde || entry == thrall))))
        {
            copy.despawn(e.creature);
            return;
        }
        if (entry == jaina) jainaOne = e.creature;
        else if (entry == thrall) thrallOne = e.creature;
        else if (entry == archimonde) archimondeOne = e.creature;
        else if (entry == despawnTrigger) trigger = e.creature;
        else if (entry == infernalRelay && relayCount < relays.length) relays[relayCount++] = e.creature;
        else if (entry == infernalTarget && !e.summoned && targetCount < targets.length)
            targets[targetCount++] = e.creature;
        else if ((entry == toweringInfernal || entry == lesserDoomguard) && additionalCount < additional.length)
            additional[additionalCount++] = e.creature;
        else if (entry == giantInfernal && e.summoned && hud && waveCount < waveSpawns.length)
            waveSpawns[waveCount++] = e.creature; // (a main wave's rain)
        if (base >= 0 && !e.summoned && baseCount[base] < bases[base].length)
            bases[base][baseCount[base]++] = e.creature;
        if (entry == infernalRelay || entry == infernalTarget)
        {
            sortBySpawn(relays[0 .. relayCount]);
            sortBySpawn(targets[0 .. targetCount]);
        }
    }

    private static void sortBySpawn(EntityRef[] refs)
    {
        import std.algorithm.sorting : sort;

        refs.sort!((a, b) => cast(uint) a.guid < cast(uint) b.guid);
    }

    void on(ref InstanceContext copy, const ref ObjectLoaded e)
    {
        if (e.object.entry == hordePortal || e.object.entry == elfPortal)
            portals[e.object.entry == hordePortal ? 0 : 1] = e.object;
        if (e.object.entry == hordePortal && fights[HyjalEncounter.anetheron] == EncounterState.done)
            copy.objectFlags(e.object, 0, ObjectFlag.locked);
        else if (e.object.entry == elfPortal && fights[HyjalEncounter.azgalor] == EncounterState.done)
            copy.objectFlags(e.object, 0, ObjectFlag.locked);
    }

    void on(ref InstanceContext copy, const ref PlayerEntered e)
    {
        if (started)
            return;
        started = true;
        steps.every(Step.players, 2.seconds);
        if (fights[HyjalEncounter.azgalor] == EncounterState.done
            && fights[HyjalEncounter.archimonde] != EncounterState.done)
            spawnArchimonde(copy);
        if (fights[HyjalEncounter.anetheron] != EncounterState.done)
        {
            if (!jainaOne || !copy.alive(jainaOne))
            {
                spawnBase(copy, Base.alliance, leader: true);
                spawnBase(copy, Base.horde, leader: true);
            }
        }
        else if (fights[HyjalEncounter.azgalor] != EncounterState.done && (!thrallOne || !copy.alive(thrallOne)))
            spawnBase(copy, Base.horde, leader: true);
    }

    void on(ref InstanceContext copy, const ref PlayerDied e)
    {
        if (fights[HyjalEncounter.archimonde] == EncounterState.inProgress && archimondeOne)
            copy.signal(archimondeOne, soulCharge, cast(int) cast(uint) e.player.guid);
    }

    void on(ref InstanceContext copy, const ref Asked e)
    {
        const fight = fightOf(e.id);
        if (fight >= 0)
            copy.answer(fights[fight]);
        else if (e.id == 17_895) // the waves under way
            copy.answer(waveCount > 0);
        else if (e.id >= mayBegin && e.id <= mayBegin + Begin.max)
            copy.answer(canBegin(cast(Begin)(e.id - mayBegin)));
    }

    /// Whether `what` may start now (a gossip window may have stayed open past its time).
    private bool canBegin(Begin what) const
    {
        final switch (what)
        {
        case Begin.jainaFirst: return condition(winterchill);
        case Begin.jainaSecond: return condition(anetheron);
        case Begin.jainaWin: return condition(jaina) && !condition(thrall) && !waveCount && !leaving[Base.alliance];
        case Begin.thrallFirst: return condition(kazrogal);
        case Begin.thrallSecond: return condition(azgalor);
        case Begin.thrallWin: return condition(thrall) && !waveCount && !leaving[Base.horde];
        }
    }

    /// CMaNGOS-tbc's instance conditions (the gossips' in the world database).
    void on(ref InstanceContext copy, const ref InstanceCondition e)
    {
        copy.answer(condition(e.id));
    }

    private bool condition(uint id) const
    {
        bool open(HyjalEncounter f) const
        {
            return fights[f] == EncounterState.notStarted || fights[f] == EncounterState.failed;
        }
        bool done(HyjalEncounter f) const { return fights[f] == EncounterState.done; }
        switch (id)
        {
        case winterchill: return open(HyjalEncounter.winterchill) && !waveCount;
        case anetheron: return done(HyjalEncounter.winterchill) && open(HyjalEncounter.anetheron) && !waveCount;
        case jaina: return done(HyjalEncounter.anetheron);
        case kazrogal: return done(HyjalEncounter.anetheron) && open(HyjalEncounter.kazrogal) && !waveCount;
        case azgalor: return done(HyjalEncounter.kazrogal) && open(HyjalEncounter.azgalor) && !waveCount;
        case thrall: return done(HyjalEncounter.azgalor);
        case archimonde: return done(HyjalEncounter.azgalor) && !done(HyjalEncounter.archimonde);
        case tyrande: return done(HyjalEncounter.archimonde);
        case 17_895: return waveCount > 0;
        default: return false;
        }
    }

    void on(ref InstanceContext copy, const ref CreatureEngaged e)
    {
        if (e.creature.entry != archimonde)
            return;
        set(copy, HyjalEncounter.archimonde, EncounterState.inProgress);
        despawnWaveSpawns(copy);
        overrunBase(copy, Base.elf);
    }

    void on(ref InstanceContext copy, const ref CreatureEvaded e)
    {
        if (e.creature.entry != archimonde || fights[HyjalEncounter.archimonde] == EncounterState.done)
            return;
        set(copy, HyjalEncounter.archimonde, EncounterState.failed);
        despawnOverrun(copy, Base.elf);
        steps.cancel(Step.invasion);
        copy.despawn(e.creature);
        archimondeOne = EntityRef.init;
        steps.after(Step.archimondeBack, 30.seconds);
    }

    void on(ref InstanceContext copy, const ref CreatureDied e)
    {
        const entry = e.creature.entry;
        const fight = fightOf(entry);
        if (fight >= 0)
        {
            set(copy, fight, EncounterState.done);
            forget(e.creature);
            if (fight <= HyjalEncounter.azgalor)
                if (const leader = fight <= HyjalEncounter.anetheron ? jainaOne : thrallOne)
                {
                    copy.signal(leader, leaderBossDead);
                    copy.unitFlags(leader, UnitFlag.immuneToNpc);
                }
            if (fight == HyjalEncounter.anetheron)
                unlock(copy, hordePortal);
            else if (fight == HyjalEncounter.azgalor)
                unlock(copy, elfPortal);
            return;
        }
        if (entry == jaina || entry == thrall)
            return failEvent(copy);
        if (!isWaveEntry(entry) || !e.summoned || !forget(e.creature))
            return;
        if (enemies)
            copy.worldState(enemyCount, --enemies);
        if (!enemies && steps.pending(Step.wave)) // the wave cleared: the next now
        {
            steps.cancel(Step.wave);
            spawnWave(copy, cast(ubyte)(waveAt + 1));
        }
    }

    /// A portal on to the next base opens (the Horde's after Anetheron, the Night Elves' after Azgalor).
    private void unlock(ref InstanceContext copy, uint entry)
    {
        if (const portal = portals[entry == hordePortal ? 0 : 1])
            copy.objectFlags(portal, 0, ObjectFlag.locked);
    }

    /// The creature leaves the counted wave spawns; false if it was not among them.
    private bool forget(EntityRef creature)
    {
        foreach (i, one; waveSpawns[0 .. waveCount])
            if (one == creature)
            {
                waveSpawns[i] = waveSpawns[--waveCount];
                return true;
            }
        return false;
    }

    private void set(ref InstanceContext copy, int fight, EncounterState state)
    {
        if (fights[fight] == EncounterState.done || fights[fight] == state)
            return;
        fights[fight] = state;
        if (fight <= HyjalEncounter.azgalor && state != EncounterState.inProgress)
            frame(copy, 0, 0);
        copy.checkpoint();
    }

    private void frame(ref InstanceContext copy, uint wave, uint count)
    {
        hud = wave != 0 || count != 0;
        copy.worldState(waveShown, wave);
        copy.worldState(hudShown, hud);
        enemies = count;
        copy.worldState(enemyCount, count);
    }

    void on(ref InstanceContext copy, const ref Signal e)
    {
        if (e.id == hyjalBegin)
            begin(copy, cast(Begin) e.value);
        else if (e.id == hyjalWon)
            win(copy);
    }

    private void begin(ref InstanceContext copy, Begin what)
    {
        if (!canBegin(what))
            return;
        final switch (what)
        {
        case Begin.jainaFirst: return startWaves(copy, Base.alliance, 0);
        case Begin.jainaSecond: return startWaves(copy, Base.alliance, 9);
        case Begin.thrallFirst: return startWaves(copy, Base.horde, 18);
        case Begin.thrallSecond: return startWaves(copy, Base.horde, 27);
        case Begin.jainaWin: return retreat(copy, Base.alliance);
        case Begin.thrallWin:
            retreat(copy, Base.horde);
            spawnArchimonde(copy);
            return;
        }
    }

    private void startWaves(ref InstanceContext copy, Base base, ubyte first)
    {
        spawnBase(copy, base, leader: false);
        spawnWave(copy, first);
    }

    /// The wave `index`: its creatures on their ways, the frame, the next one's time.
    private void spawnWave(ref InstanceContext copy, ubyte index)
    {
        if (index >= mainWaves.length)
            return;
        waveAt = index;
        const wave = mainWaves[index];
        const rained = index == 29 || index == 30 || index == 33 ? 8 : 0;
        const boss = index == 8 || index == 17 || index == 26 || index == 35;
        frame(copy, boss ? 0 : index % 9 + 1, enemies + wave.count + rained);
        if (boss)
            copy.worldState(hudShown, 1);
        foreach (mob; mainMobs[wave.first .. wave.first + wave.count])
        {
            const made = copy.summon(mob.entry, Location(mob.x, mob.y, mob.z, mob.o));
            if (!made)
                continue;
            if (waveCount < waveSpawns.length)
                waveSpawns[waveCount++] = made;
            const run = mob.entry == 17_907 ? index == 6 : mob.entry != kazrogal && mob.entry != azgalor;
            if (const path = pathOf(mob.path, copy.random(3)))
                copy.walkPath(made, path, run);
        }
        if (rained)
            startRain(copy, rained);
        if (wave.timer)
            steps.after(Step.wave, wave.timer.msecs);
    }

    /// The invasion wave `index` (an overrun), from the despawn trigger's place.
    private void spawnInvasion(ref InstanceContext copy, ubyte index)
    {
        if (index >= invasionWaves.length)
            return;
        invasionAt = index;
        const wave = invasionWaves[index];
        const base = index < 7 ? Base.alliance : index < 14 ? Base.horde : Base.elf;
        foreach (mob; invasionMobs[wave.first .. wave.first + wave.count])
        {
            const made = copy.summon(mob.entry, Location(mob.x, mob.y, mob.z, mob.o));
            if (!made)
                continue;
            if (overrunCount[base] < overrun[base].length)
                overrun[base][overrunCount[base]++] = made;
            if (const path = pathOf(mob.path, copy.random(3)))
                copy.walkPath(made, path, run: true);
        }
        if (index == 9)
            startRain(copy, 20);
        if (wave.timer)
            steps.after(Step.invasion, wave.timer.msecs);
    }

    /// Giant Infernals: each relay in turn, then at random, shuffled.
    private void startRain(ref InstanceContext copy, uint count)
    {
        const n = count < rain.length ? count : cast(uint) rain.length;
        if (!relayCount || !targetCount)
            return;
        const pairs = relayCount < targetCount ? relayCount : targetCount;
        foreach (k; 0 .. n)
            rain[k] = cast(ubyte)(k < pairs ? k : copy.random(pairs));
        foreach (k; 0 .. n)
        {
            const j = copy.random(n);
            const t = rain[k];
            rain[k] = rain[j];
            rain[j] = t;
        }
        rainCount = cast(ubyte) n;
        rainAt = landAt = 0;
        // Each lands as its missile does (20 yards a second), the casts at 0, 2 and then each 1.2 seconds.
        foreach (k; 0 .. n)
        {
            Location from, to;
            copy.locationOf(relays[rain[k]], from);
            copy.locationOf(targets[rain[k]], to);
            const castAt = k == 0 ? 0 : 2000 + (k - 1) * 1200;
            landMs[k] = castAt + cast(uint)(from.distanceSq(to) ^^ 0.5f * 1000 / 20);
            landOrder[k] = cast(ubyte) k;
        }
        import std.algorithm.sorting : sort;

        landOrder[0 .. n].sort!((a, b) => landMs[a] < landMs[b]);
        steps.after(Step.infernal, 0.msecs);
        steps.after(Step.land, landMs[landOrder[0]].msecs);
    }

    void on(ref InstanceContext copy, Step step)
    {
        final switch (step)
        {
        case Step.wave: return spawnWave(copy, cast(ubyte)(waveAt + 1));
        case Step.invasion: return spawnInvasion(copy, cast(ubyte)(invasionAt + 1));
        case Step.infernal:
            if (rainAt >= rainCount)
                return;
            const i = rain[rainAt];
            copy.castSpell(relays[i], 32_148, targets[i], triggered: false); // Summon Infernal (its missile)
            steps.after(Step.infernal, (rainAt++ == 0 ? 2000 : 1200).msecs);
            break;
        case Step.land: // where its missile lands, a Giant Infernal (2.4.3 has not the summoning spell, 32151)
            if (landAt >= rainCount)
                return;
            const k = landOrder[landAt++];
            Location at;
            if (copy.locationOf(targets[rain[k]], at))
                copy.summon(giantInfernal, at);
            if (landAt < rainCount)
                steps.after(Step.land, (landMs[landOrder[landAt]] - landMs[k]).msecs);
            break;
        case Step.restart: return restart(copy);
        case Step.archimondeBack: return spawnArchimonde(copy);
        case Step.players:
            if (waveCount && copy.playerCount == 0)
                failEvent(copy);
            break;
        }
    }

    private void spawnArchimonde(ref InstanceContext copy)
    {
        if (archimondeOne && copy.alive(archimondeOne))
            return;
        archimondeOne = copy.summon(archimonde, Location(5601.938, -3446.284, 1577.485, 3.700098));
    }

    private void despawnWaveSpawns(ref InstanceContext copy)
    {
        frame(copy, 0, 0);
        foreach (one; waveSpawns[0 .. waveCount])
            copy.despawn(one);
        foreach (one; additional[0 .. additionalCount])
            copy.despawn(one);
        waveCount = additionalCount = 0;
    }

    private void despawnBase(ref InstanceContext copy, Base base)
    {
        foreach (one; bases[base][0 .. baseCount[base]])
            copy.despawn(one);
        if (base == Base.alliance && jainaOne)
            copy.despawn(jainaOne);
        else if (base == Base.horde && thrallOne)
            copy.despawn(thrallOne);
    }

    private void spawnBase(ref InstanceContext copy, Base base, bool leader)
    {
        foreach (one; bases[base][0 .. baseCount[base]])
        {
            copy.respawnCreature(one);
            copy.unitFlags(one, UnitFlag.immuneToNpc | UnitFlag.immuneToPlayer, set: false);
        }
        if (leader && base == Base.alliance && jainaOne)
            copy.respawnCreature(jainaOne);
        else if (leader && base == Base.horde && thrallOne)
            copy.respawnCreature(thrallOne);
    }

    /// A base pulls back: its people out of the fight, its leader's words, the ores and the fires, the overrun.
    private void retreat(ref InstanceContext copy, Base base)
    {
        leaving[base] = true;
        frame(copy, 0, 0);
        foreach (one; bases[base][0 .. baseCount[base]])
            copy.unitFlags(one, UnitFlag.immuneToNpc | UnitFlag.immuneToPlayer);
        if (base == Base.alliance)
        {
            if (jainaOne)
                copy.signal(jainaOne, leaderRetreat, 1);
        }
        else
        {
            if (thrallOne)
                copy.signal(thrallOne, leaderRetreat, 0);
            const jainaCopy = copy.summon(jaina, Location(5486.305, -2777.72, 1496.687, 1.082104), 120_000);
            if (jainaCopy)
                copy.walkPath(jainaCopy, 2);
            copy.summon(17_920, Location(5489.709, -2781.63, 1497.728, 1.32645), 120_000);
            copy.summon(17_920, Location(5480.393, -2778.908, 1497.069, 1.047198), 120_000);
        }
        spawnOres(copy, base);
        foreach (at; base == Base.alliance ? allianceFlames[] : hordeFlames[])
            copy.spawnObjects(roaringFlame, 604_800, at, 1);
        overrunBase(copy, base);
    }

    /// Five of the base's Ancient Gem Veins, at random.
    private void spawnOres(ref InstanceContext copy, Base base)
    {
        Location[16] veins;
        const all = base == Base.alliance ? allianceGems[] : hordeGems[];
        const n = all.length < veins.length ? all.length : veins.length;
        veins[0 .. n] = all[0 .. n];
        foreach (k; 0 .. n)
        {
            const j = copy.random(cast(uint) n);
            const t = veins[k];
            veins[k] = veins[j];
            veins[j] = t;
        }
        foreach (at; veins[0 .. n < 5 ? n : 5])
            copy.spawnObjects(gemVein, 604_800, at, 1);
    }

    private void overrunBase(ref InstanceContext copy, Base base)
    {
        final switch (base)
        {
        case Base.alliance: return spawnInvasion(copy, 0);
        case Base.horde: return spawnInvasion(copy, 7);
        case Base.elf: return spawnInvasion(copy, 14);
        }
    }

    private void despawnOverrun(ref InstanceContext copy, Base base)
    {
        foreach (one; overrun[base][0 .. overrunCount[base]])
            copy.despawn(one);
        overrunCount[base] = 0;
    }

    /// A retreat done: its base (and the Alliance's, once the Horde is gone) leaves the summit.
    private void win(ref InstanceContext copy)
    {
        if (fights[HyjalEncounter.azgalor] == EncounterState.done)
        {
            left[] = true;
            despawnBase(copy, Base.horde);
            despawnBase(copy, Base.alliance);
            EntityRef[4] copies;
            foreach (one; copies[0 .. copy.creaturesNear(Location(5486.305, -2777.72, 1496.687), jaina, 60, copies[])])
                copy.despawn(one);
        }
        else if (fights[HyjalEncounter.anetheron] == EncounterState.done)
        {
            left[Base.alliance] = true;
            despawnBase(copy, Base.alliance);
        }
        copy.checkpoint();
    }

    /// The event lost: the bases gone (the Alliance's while its waves came), back five minutes on.
    private void failEvent(ref InstanceContext copy)
    {
        if (waveAt <= 17 && copy.alive(jainaOne))
            copy.signal(jainaOne, leaderLost);
        if (copy.alive(thrallOne))
            copy.signal(thrallOne, leaderLost);
        if (waveAt <= 17)
            despawnBase(copy, Base.alliance);
        despawnBase(copy, Base.horde);
        despawnBase(copy, Base.elf);
        const fight = waveAt <= 8 ? HyjalEncounter.winterchill : waveAt <= 17 ? HyjalEncounter.anetheron
            : waveAt <= 26 ? HyjalEncounter.kazrogal : HyjalEncounter.azgalor;
        set(copy, fight, EncounterState.failed);
        despawnWaveSpawns(copy);
        steps.cancel(Step.wave);
        steps.after(Step.restart, 300.seconds);
    }

    private void restart(ref InstanceContext copy)
    {
        if (fights[HyjalEncounter.anetheron] != EncounterState.done)
            spawnBase(copy, Base.alliance, leader: true);
        if (fights[HyjalEncounter.azgalor] != EncounterState.done)
            spawnBase(copy, Base.horde, leader: true);
        spawnBase(copy, Base.elf, leader: true);
    }
}

/// A leader's words and their timing (CMaNGOS-tbc's `hyjalAI`): struck under 90%, then every one to three minutes;
/// rallying its people every one to four minutes while its waves come.
struct LeaderTalk
{
    uint[2] attacked, rally;
    bool struck, rallying;

    /// Under 90% the first time: its words; true if so (its next words a minute to three on).
    bool struckNow(ref CreatureContext me, const ref Damaged e)
    {
        if (struck || !e.crossed(90))
            return false;
        struck = true;
        sayAttacked(me);
        return true;
    }

    void sayAttacked(ref CreatureContext me)
    {
        me.sayText(attacked[me.random(2)]);
    }

    /// Its rallying words: the first a third of the time, else the second (CMaNGOS-tbc's choice: the third never).
    void sayRally(ref CreatureContext me)
    {
        me.sayText(me.random(3) == 0 ? rally[0] : rally[1]);
    }
}

/// The time to a leader's next words: one to three minutes struck, one to four rallying.
private Duration attackedWait(ref CreatureContext me) { return (60_000 + me.random(120_001)).msecs; }
private Duration rallyWait(ref CreatureContext me) { return (60_000 + me.random(180_001)).msecs; }

/// Lady Jaina Proudmoore: the Alliance base's leader; Brilliance Aura, Blizzard, Pyroblast, her Water Elementals.
@creature("npc_jaina_proudmoore")
struct JainaProudmoore
{
    static immutable Ability[] abilities = [
        { label: "blizzard", spell: 31_266, aim: Aim.random, first: span(15_000, 35_000), every: span(15_000, 35_000) },
        { label: "pyroblast", spell: 31_263, aim: Aim.random, first: span(2000, 9000), every: span(2000, 9000) },
        { label: "elementals", spell: 31_264, aim: Aim.self, first: span(15_000, 45_000), every: span(15_000, 45_000),
          when: check("noElementals") },
    ];
    Abilities!abilities casts;
    // own timers: her words struck (each one to three minutes) and rallying (each one to four); her retreat's end
    // (23 seconds after its last point at the Alliance base, 29 at the Horde's: its database script's length).
    enum Step : ubyte { attacked, rally, won }
    Schedule!Step steps;
    LeaderTalk talk = LeaderTalk([18_537, 18_538], [18_540, 18_541]);

    bool noElementals(ref CreatureContext me)
    {
        return !me.creatureNearby(18_001, 100);
    }

    void on(ref CreatureContext me, const ref Spawned e)
    {
        Reset nothing;
        on(me, nothing);
    }

    void on(ref CreatureContext me, const ref Reset e)
    {
        if (!me.hasAura(me.self, 31_260))
            me.castSelf(31_260, triggered: true); // Brilliance Aura
    }

    void on(ref CreatureContext me, const ref Damaged e)
    {
        if (talk.struckNow(me, e))
            steps.after(Step.attacked, attackedWait(me));
    }

    void on(ref CreatureContext me, const ref Died e)
    {
        me.sayText(18_539);
    }

    void on(ref CreatureContext me, const ref GossipHello e)
    {
        me.consume();
        GossipMenu menu;
        uint text = 9168;
        if (me.askDungeon(17_895))
            text = 9170;
        else if (me.askDungeon(anetheron) == EncounterState.done)
        {
            text = 9387;
            if (me.askDungeon(azgalor) != EncounterState.done)
                menu.add(GossipIcon.chat, "Until we meet again, Lady Proudmoore.", 102);
        }
        else if (me.askDungeon(winterchill) == EncounterState.done)
        {
            text = 9380;
            menu.add(GossipIcon.chat, "We are ready for whatever Archimonde might send our way, Lady Proudmoore.", 101);
        }
        else
            menu.add(GossipIcon.chat, "My companions and I are with you, Lady Proudmoore.", 100);
        me.sendGossip(e.player, text, menu);
    }

    void on(ref CreatureContext me, const ref GossipSelect e)
    {
        me.consume();
        GossipMenu none;
        if (e.action == 100 || e.action == 101)
        {
            const what = e.action == 100 ? Begin.jainaFirst : Begin.jainaSecond;
            if (!me.askDungeon(mayBegin + what))
                return me.closeGossip(e.player);
            me.signalDungeon(hyjalBegin, what);
            me.unitFlags(UnitFlag.immuneToNpc, set: false);
            talk.rallying = true;
            steps.after(Step.rally, rallyWait(me));
            me.sendGossip(e.player, e.action == 100 ? 9169 : 9381, none);
            return;
        }
        me.closeGossip(e.player);
        if (e.action == 102 && me.askDungeon(mayBegin + Begin.jainaWin))
        {
            me.npcFlags(0);
            me.signalDungeon(hyjalBegin, Begin.jainaWin);
        }
    }

    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id == leaderRetreat)
        {
            me.reactState(Reaction.passive);
            me.unitFlags(UnitFlag.immuneToNpc | UnitFlag.immuneToPlayer);
            me.sayText(15_309);
            if (e.value == 1)
                me.walkPath(1);
        }
        else if (e.id == leaderLost)
            me.sayText(18_543);
        else if (e.id == leaderBossDead)
        {
            talk.rallying = false;
            steps.cancel(Step.rally);
        }
    }

    void on(ref CreatureContext me, const ref WaypointReached e)
    {
        if (e.path == 1 && e.point == 3) // her Mass Teleport (the database's script): the base gone 23 seconds on
            steps.after(Step.won, 23.seconds);
        else if (e.path == 2 && e.point == 1) // at the Horde base: 29 seconds on
            steps.after(Step.won, 29.seconds);
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.attacked:
            talk.sayAttacked(me);
            steps.after(Step.attacked, attackedWait(me));
            break;
        case Step.rally:
            if (!talk.rallying)
                return;
            talk.sayRally(me);
            steps.after(Step.rally, rallyWait(me));
            break;
        case Step.won:
            me.signalDungeon(hyjalWon);
            break;
        }
    }
}

/// Thrall: the Horde base's leader; Chain Lightning, his Dire Wolves (Feral Spirit).
@creature("npc_thrall")
struct ThrallHyjal
{
    static immutable Ability[] abilities = [
        { label: "feralSpirit", spell: 31_331, aim: Aim.self, first: span(60_000), every: span(15_000, 45_000),
          when: check("noWolves") },
        { label: "chainLightning", spell: 31_330, aim: Aim.random, first: span(6000, 8000),
          every: span(13_000, 19_000) },
    ];
    Abilities!abilities casts;
    // own timers: his words struck (each one to three minutes) and rallying (each one to four).
    enum Step : ubyte { attacked, rally }
    Schedule!Step steps;
    LeaderTalk talk = LeaderTalk([18_544, 18_545], [18_731, 15_184]);

    bool noWolves(ref CreatureContext me)
    {
        return !me.creatureNearby(17_854, 100);
    }

    void on(ref CreatureContext me, const ref Damaged e)
    {
        if (talk.struckNow(me, e))
            steps.after(Step.attacked, attackedWait(me));
    }

    void on(ref CreatureContext me, const ref GossipHello e)
    {
        me.consume();
        GossipMenu menu;
        uint text = 9224;
        if (me.askDungeon(17_895))
            text = 9230;
        else if (me.askDungeon(azgalor) == EncounterState.done)
        {
            text = 9398;
            menu.add(GossipIcon.chat, "Until we meet again, Thrall.", 102);
        }
        else if (me.askDungeon(kazrogal) == EncounterState.done)
        {
            text = 9396;
            menu.add(GossipIcon.chat, "We have nothing to fear.", 101);
        }
        else if (me.askDungeon(anetheron) == EncounterState.done)
        {
            text = 9225;
            menu.add(GossipIcon.chat, "I am with you, Thrall.", 100);
        }
        me.sendGossip(e.player, text, menu);
    }

    void on(ref CreatureContext me, const ref GossipSelect e)
    {
        me.consume();
        GossipMenu none;
        if (e.action == 100 || e.action == 101)
        {
            const what = e.action == 100 ? Begin.thrallFirst : Begin.thrallSecond;
            if (!me.askDungeon(mayBegin + what))
                return me.closeGossip(e.player);
            me.signalDungeon(hyjalBegin, what);
            me.unitFlags(UnitFlag.immuneToNpc, set: false);
            talk.rallying = true;
            steps.after(Step.rally, rallyWait(me));
            me.sendGossip(e.player, e.action == 100 ? 9228 : 9397, none);
            return;
        }
        me.closeGossip(e.player);
        if (e.action == 102 && me.askDungeon(mayBegin + Begin.thrallWin))
        {
            me.npcFlags(0);
            me.signalDungeon(hyjalBegin, Begin.thrallWin);
        }
    }

    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id == leaderRetreat)
        {
            me.reactState(Reaction.passive);
            me.unitFlags(UnitFlag.immuneToNpc | UnitFlag.immuneToPlayer);
            me.sayText(15_312);
        }
        else if (e.id == leaderLost)
            me.sayText(18_734);
        else if (e.id == leaderBossDead)
        {
            talk.rallying = false;
            steps.cancel(Step.rally);
        }
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.attacked:
            talk.sayAttacked(me);
            steps.after(Step.attacked, attackedWait(me));
            break;
        case Step.rally:
            if (!talk.rallying)
                return;
            talk.sayRally(me);
            steps.after(Step.rally, rallyWait(me));
            break;
        }
    }
}

/// Tyrande Whisperwind: the Night Elf village's; Starfall, Trueshot Aura; a Tear of the Goddess for a player without
/// one while Archimonde lives.
@creature("npc_tyrande_whisperwind")
struct TyrandeWhisperwind
{
    static immutable Ability[] abilities = [
        { label: "starfall", spell: 20_687, aim: Aim.victim, first: span(60_000, 70_000), every: span(60_000, 70_000) },
        { label: "trueshotAura", spell: 31_519, aim: Aim.self, first: span(4000), every: span(4000) },
    ];
    Abilities!abilities casts;

    void on(ref CreatureContext me, const ref GossipHello e)
    {
        me.consume();
        GossipMenu menu;
        uint text = 9408;
        if (me.askDungeon(archimonde) == EncounterState.done)
            text = 9415;
        else if (me.askDungeon(azgalor) == EncounterState.done)
        {
            text = 9410;
            if (!me.itemCount(e.player, 24_494))
                menu.add(GossipIcon.chat, "I would be grateful for any aid you can provide, Priestess.", 1);
        }
        else if (me.askDungeon(anetheron) == EncounterState.done)
            text = 9409;
        me.sendGossip(e.player, text, menu);
    }

    void on(ref CreatureContext me, const ref GossipSelect e)
    {
        me.consume();
        if (e.action != 1 || me.itemCount(e.player, 24_494))
            return me.closeGossip(e.player);
        me.giveItem(e.player, 24_494); // Tears of the Goddess (2.4.3 has not its summoning spell, 39118)
        GossipMenu none;
        me.sendGossip(e.player, 10_675, none);
    }
}

/// A building of a base overrun (an unseen target): the first ghoul or gargoyle at it spars with it.
@creature("npc_building_trigger")
struct BuildingTrigger
{
    bool taken;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        Reset nothing;
        on(me, nothing);
    }

    void on(ref CreatureContext me, const ref Reset e)
    {
        me.reactState(Reaction.passive);
        me.deathPrevention(on: true);
        if (!me.hasAura(me.self, 8149))
            me.castSelf(8149, triggered: true); // Super Invisibility
    }

    void on(ref CreatureContext me, const ref Damaged e)
    {
        if (taken || (e.attacker.entry != 17_895 && e.attacker.entry != 17_906))
            return;
        taken = true;
        me.setFactionOf(e.attacker, 1692); // (spar)
        me.setFaction(1693); // (spar buddy)
    }
}
