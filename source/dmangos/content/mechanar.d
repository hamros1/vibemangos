/// The Mechanar (map 554): the bridge before Pathaleon the Calculator, and Pathaleon himself.
///
/// The bridge, after CMaNGOS-tbc's `instance_mechanar` (the only core that has it: OregonCore and TrinityCore 3.3.5
/// place Pathaleon on the bridge's end instead): a player on the bridge's first stair brings three waves of Pathaleon's
/// servants, each as the one before dies; one past its turn brings three more; then Pathaleon comes ("I have been
/// waiting for you!") and joins the fight thirty seconds later. Each servant comes with Ethereal Teleport's flash.
/// Back in a copy whose bridge was won, Pathaleon is there again until he dies.
///
/// Pathaleon's spells are his imported spell list; his speech is broadcast text. 2.4.3's client has no Summon
/// Nether Wraiths (35284, the list's), so he casts its three summons himself (35285, 35287, 35288: CMaNGOS's
/// `SummonNetherWraiths`) on the list's timers; at Enrage the wraiths die (CMaNGOS: Suicide, 35301), each in a
/// Detonation.
module dmangos.content.mechanar;

import dmangos.scripting;
import dmangos.scripting.encounter : between;

private enum : uint
{
    sepethrea = 19221, pathaleon = 19220, astromage = 19168, physician = 20990, centurion = 19510,
    engineer = 20988, netherbinder = 20059, destroyer = 19735, wraith = 21062,
}
private enum Tag pathaleonIntro = tag!"mechanar.pathaleon_intro", suicide = tag!"mechanar.suicide";
private enum uint etherealTeleport = 34427;

private struct Arrival
{
    uint entry;
    Location at;
}

/// The bridge's seven groups (CMaNGOS-tbc `aBridgeEventLocs`): three waves, three more, then Pathaleon.
private immutable Arrival[][7] bridgeWaves = [
    [Arrival(astromage, Location(243.9323, -24.53621, 26.3284)), Arrival(astromage, Location(240.5847, -21.25438, 26.3284)),
        Arrival(physician, Location(238.4178, -25.92982, 26.3284)), Arrival(centurion, Location(237.1122, -19.14261, 26.3284))],
    [Arrival(destroyer, Location(199.945, -22.85885, 24.95783))],
    [Arrival(engineer, Location(179.8642, -25.84609, 24.8745)), Arrival(engineer, Location(181.9983, -17.56084, 24.8745)),
        Arrival(physician, Location(183.4078, -22.46612, 24.8745))],
    [Arrival(engineer, Location(141.0496, 37.86048, 24.87399, 4.65)), Arrival(astromage, Location(137.6626, 34.89631, 24.8742, 4.65)),
        Arrival(physician, Location(135.3587, 38.03816, 24.87417, 4.65))],
    [Arrival(destroyer, Location(137.8275, 53.18128, 24.95783, 4.65))],
    [Arrival(physician, Location(134.3062, 109.1506, 26.45663, 4.65)), Arrival(astromage, Location(135.3307, 99.96439, 26.45663, 4.65)),
        Arrival(netherbinder, Location(141.3976, 102.7863, 26.45663, 4.65)), Arrival(engineer, Location(140.8281, 112.0363, 26.45663, 4.65))],
    [Arrival(pathaleon, Location(139.5425, 149.3192, 25.65904, 4.63))],
];

/// Whether a player at `at` sets off the bridge's waves `wave` (0: its first stair; 3: past its turn).
private bool startsWaves(uint wave, Location at)
{
    if (wave == 0)
        return at.z > 26.3 && at.y < -12 && at.x < 270;
    return wave == 3 && at.z > 24.5 && at.y > 2.5 && at.x < 155;
}

@instance("instance_mechanar")
struct Mechanar
{
    enum Step : ubyte { watch, engage }
    Schedule!Step steps;
    EncounterState bridge, calculator;
    @transient uint wave; // the next group (a restart begins the bridge again, as CMaNGOS's does)
    @transient EntityRef[] servants;
    @transient EntityRef boss;

    void on(ref InstanceContext copy, const ref Restored e)
    {
        if (calculator != EncounterState.done && copy.entryKilled(pathaleon))
            calculator = EncounterState.done;
        if (bridge == EncounterState.inProgress)
            bridge = EncounterState.notStarted;
        watch(copy);
    }

    void on(ref InstanceContext copy, const ref PlayerEntered e)
    {
        if (bridge == EncounterState.done && calculator != EncounterState.done && !copy.alive(boss))
            boss = copy.summon(pathaleon, bridgeWaves[6][0].at);
        watch(copy);
    }

    private void watch(ref InstanceContext copy)
    {
        if (bridge != EncounterState.done && (wave == 0 || wave == 3) && !steps.pending(Step.watch))
            steps.after(Step.watch, 2.seconds);
    }

    void on(ref InstanceContext copy, Step step)
    {
        if (step == Step.engage)
        {
            if (copy.alive(boss))
                copy.zoneCombat(boss);
            return;
        }
        if (bridge == EncounterState.done || (wave != 0 && wave != 3) || servants.length)
            return;
        EntityRef[40] found;
        foreach (player; found[0 .. copy.players(found[])])
        {
            Location at;
            if (copy.locationOf(player, at) && startsWaves(wave, at))
                return nextWave(copy);
        }
        steps.after(Step.watch, 2.seconds);
    }

    private void nextWave(ref InstanceContext copy)
    {
        if (wave >= bridgeWaves.length)
            return;
        foreach (arrival; bridgeWaves[wave])
        {
            auto summoned = copy.summon(arrival.entry, arrival.at);
            if (!summoned)
                continue;
            copy.castSpell(summoned, etherealTeleport);
            if (arrival.entry == pathaleon)
            {
                boss = summoned;
                bridge = EncounterState.done;
                copy.signal(boss, pathaleonIntro);
                steps.after(Step.engage, 30.seconds);
                copy.checkpoint();
            }
            else
            {
                servants ~= summoned;
                copy.zoneCombat(summoned);
            }
        }
        if (wave == 0)
            bridge = EncounterState.inProgress;
        ++wave;
    }

    void on(ref InstanceContext copy, const ref CreatureDied e)
    {
        if (e.creature.entry == pathaleon)
        {
            calculator = EncounterState.done;
            copy.checkpoint();
            return;
        }
        foreach (i, servant; servants)
            if (servant == e.creature)
            {
                servants = servants[0 .. i] ~ servants[i + 1 .. $];
                if (servants.length == 0)
                {
                    if (wave == 3)
                        watch(copy); // the second half waits for a player past the turn
                    else
                        nextWave(copy);
                }
                return;
            }
    }
}

@creature("boss_pathaleon_the_calculator")
struct Pathaleon
{
    // own timers: the wraiths' summons stand in for spell-list row 35284, a spell 2.4.3's client lacks, on its timers
    enum Step : ubyte { wraiths }
    Schedule!Step steps;

    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id == pathaleonIntro)
            me.sayText(19059); // "I have been waiting for you!"
    }

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        me.sayText(20041);
        steps.after(Step.wraiths, between(me, 12_000, 23_000));
    }

    void on(ref CreatureContext me, Step step)
    {
        if (me.healthPercent <= 20)
            return;
        foreach (spell; [35285u, 35287, 35288])
            me.castSelf(spell, triggered: true);
        me.sayText(18717);
        steps.after(Step.wraiths, between(me, 45_000, 50_000));
    }

    void on(ref CreatureContext me, const ref CreatureCastFinished e)
    {
        if (e.spell == 35280) // Domination
            me.sayText(me.random(2) ? 18716 : 20040);
        else if (e.spell == 36992) // Enrage: the wraiths go
        {
            EntityRef[16] found;
            foreach (w; found[0 .. me.creaturesNearby(wraith, 100, found[])])
                me.signal(w, suicide); // 35301, an area instakill aimed at them: each dies, and detonates
            me.sayText(18725);
        }
    }

    void on(ref CreatureContext me, const ref KilledUnit e)
    {
        if (e.victim.isPlayer)
            me.sayText(me.random(2) ? 20042 : 20043);
    }

    void on(ref CreatureContext me, const ref Evaded e) { steps.clear(); }
    void on(ref CreatureContext me, const ref Died e) { steps.clear(); me.sayText(20044); }
}

/// A Nether Wraith: Detonation as it dies (CMaNGOS-tbc's `mob_nether_wraith`); Arcane Bolt is its spell list's.
@creature("mob_nether_wraith")
struct NetherWraith
{
    void on(ref CreatureContext me, const ref Died e) { me.castSelf(35058, triggered: true); }

    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id == suicide)
            me.die();
    }
}
