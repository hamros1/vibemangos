/// Old Hillsbrad Foothills (map 560): Thrall's escape. The barrels of Durnholde, Lieutenant Drake, Thrall's
/// escort past Captain Skarloc to Tarren Mill, and the Epoch Hunter.
///
/// Facts from OregonCore's `instance_old_hillsbrad`, `npc_thrall_old_hillsbrad`, `npc_taretha`, `erozion_image`,
/// `boss_captain_skarloc` and `boss_epoch_hunter` (positions, paths, waits, texts), checked against CMaNGOS-tbc's:
/// - Erozion hands out Incendiary Bombs. Each barrel set ablaze (event 11111) counts, on the event's frame
///   (world state 2436); at five the lodges burn, Lieutenant Drake comes, and "Taretha's Diversion" is done.
/// - Drake dead, Thrall can be freed: four walks, each started at his word. Ambushes on the way out of Durnholde;
///   Captain Skarloc with two guards where it ends. Then on Skarloc's horse to Tarren Mill, through the barn, the
///   church and the inn, to Taretha. At her word the Epoch Hunter comes: three waves of Tarren Mill's men turned
///   Infinite, then himself. Taretha freed, Erozion wipes Thrall's memory, and the escort quest is done.
/// - Thrall killed, an image of Erozion brings him back where the last walk began (at most twenty times).
///
/// - Southshore: Bartolo Ginsetti, as a player passes (area trigger 4501), boasts of his greatness, flexes and boasts
///   again, a minute between; a beggar beside a passing player (4502-4504) begs a coin, one of seven lines, five
///   seconds at least between two; a player at the inn (4498) has Commander Mograine's EventAI told (its event A).
///   Facts for these from CMaNGOS-tbc's `old_hillsbradScripts.cpp` (timers, lines) and broadcast_text (each line).
///
/// The bosses have no script names here: the dungeon's script places them and lets them fight (their spell lists).
/// Approximations: the Armorer is despawned where Thrall knocks him dead, the prisoners stay in their huts as the
/// lodges burn, and the Epoch Hunter does not fly in.
module dmangos.content.oldhillsbrad;

import dmangos.scripting;
import dmangos.scripting.encounter : between;
import dmangos.scripting.state : appended;

private enum : uint
{
    thrall = 17_876, taretha = 18_887, erozion = 18_723, imageOfErozion = 19_438, drake = 17_848, skarloc = 17_862,
    epochHunter = 18_096, armorer = 18_764, skarlocsMount = 18_798, skarlocsHorse = 18_223 /* its model */,
    warden = 17_833, veteran = 17_860, mage = 18_934,
    sentry = 17_819, millGuardsman = 18_092, millProtector = 18_093, millLookout = 18_094,
    infiniteSlayer = 18_170, infiniteDefiler = 18_171, infiniteSaboteur = 18_172,
    // (a changed entry is the one named, as it is)
    heroicSlayer = 20_534, heroicDefiler = 20_532, heroicSaboteur = 20_533,
    prisonDoor = 184_393, roaringFlame = 182_592, incendiaryBombs = 25_853,
    lodgeCredit = 20_155, escortCredit = 20_156, barrelEvent = 11_111, barrelState = 2436,
}
private enum Tag progressAsked = tag!"oldhillsbrad.progress", reached = tag!"oldhillsbrad.reached",
    started = tag!"oldhillsbrad.started", partDone = tag!"oldhillsbrad.part_done", resume = tag!"oldhillsbrad.resume",
    startPart = tag!"oldhillsbrad.start_part", freeTaretha = tag!"oldhillsbrad.free_taretha",
    spike = tag!"oldhillsbrad.spike", escape = tag!"oldhillsbrad.escape", standUp = tag!"oldhillsbrad.stand_up",
    beggarPassed = tag!"oldhillsbrad.beggar", bartoloPassed = tag!"oldhillsbrad.bartolo";
private enum uint bartolo = 20_365, beggar = 20_432, mograine = 20_345;

/// Where each walk begins: Thrall comes back here after a wipe (OregonCore `erozion_image`).
private immutable Location[4] checkpoints = [Location(2231.51, 119.84, 82.297, 4.15),
    Location(2063.40, 229.512, 64.488, 2.18), Location(2486.91, 626.357, 58.076, 4.66),
    Location(2660.48, 659.409, 61.937, 5.83)];

/// Where Lieutenant Drake comes as the lodges burn.
private immutable drakePlace = Location(2128.43, 71.01, 64.42, 1.74);

/// A point of Thrall's walks, and how long he waits there.
private struct Stop
{
    float x, y, z;
    uint waitMs;
}

/// One creature of an ambush, and where it comes.
private struct Foe
{
    uint entry;
    Location at;
}

/// The ambushes on the way, by the point (part * 100 + point) that brings them (OregonCore `WaypointReached`).
private immutable Foe[4][] ambushes = [
    [Foe(mage, Location(2186.909, 139.8108, 88.21628, 5.75)), Foe(warden, Location(2187.943, 141.6124, 88.21628, 5.73)),
        Foe(veteran, Location(2190.508, 140.4597, 88.21628, 6.04)),
            Foe(veteran, Location(2189.543, 139.0996, 88.23965, 0.21))],
    [Foe(mage, Location(2149.463, 104.9756, 73.63239, 1.71)), Foe(sentry, Location(2147.642, 105.0251, 73.99422, 1.52)),
        Foe(veteran, Location(2149.212, 107.2005, 74.15676, 1.71)),
            Foe(warden, Location(2147.328, 106.7235, 74.34447, 1.69))],
    [Foe(mage, Location(2142.363, 172.4260, 66.30494, 2.54)), Foe(sentry, Location(2138.177, 168.6046, 66.30494, 2.47)),
        Foe(sentry, Location(2142.372, 174.2907, 66.30494, 2.56)),
            Foe(veteran, Location(2140.146, 169.2364, 66.30494, 2.49))],
    [Foe(mage, Location(2107.938, 192.0753, 66.30494, 2.54)), Foe(mage, Location(2109.852, 195.1403, 66.30493, 2.42)),
        Foe(veteran, Location(2108.486, 189.9346, 66.30494, 2.68)),
            Foe(veteran, Location(2112.387, 195.4947, 66.30494, 2.39))],
    [Foe(millProtector, Location(2510.16, 693.98, 55.50, 2.84)),
    Foe(millLookout, Location(2510.02, 697.72, 55.51, 3.38)),
        Foe(millGuardsman, Location(2507.83, 693.76, 55.50, 3.14)),
            Foe(millGuardsman, Location(2508.22, 698.00, 55.50, 3.14))],
    [Foe(23_179, Location(2627.88, 657.63, 55.98, 4.28)), Foe(23_177, Location(2627.27, 655.17, 56.03, 4.50)),
        Foe(23_177, Location(2629.21, 654.81, 56.04, 4.38)), Foe(23_175, Location(2629.98, 656.96, 55.96, 4.34))],
    [Foe(23_180, Location(2652.71, 660.31, 61.93, 1.67)), Foe(23_178, Location(2648.96, 662.59, 61.93, 0.79)),
        Foe(23_178, Location(2657.36, 662.34, 61.93, 2.68)), Foe(23_176, Location(2656.39, 659.77, 61.93, 2.61))],
];
/// The point bringing each ambush, and the line (`broadcast_text`) its first creature calls (0: none).
private immutable uint[7] ambushPoints = [117, 120, 123, 125, 309, 325, 335];
private immutable uint[7] ambushLines = [0, 0, 0, 0, 15_968, 15_976, 15_986];

/// The Epoch Hunter's three waves of Tarren Mill's men (OregonCore `boss_epoch_hunterAI::NextWave`).
private immutable Foe[4][3] epochWaves = [
    [Foe(millGuardsman, Location(2639.87, 696.65, 55.803, 4.51)),
    Foe(millLookout, Location(2635.31, 697.35, 56.024, 4.51)),
        Foe(millProtector, Location(2644.64, 697.09, 55.860, 4.51)), Foe(0, Location.init)],
    [Foe(millGuardsman, Location(2594.84, 683.77, 55.826, 5.92)),
    Foe(millLookout, Location(2599.79, 686.86, 55.774, 5.92)),
        Foe(millProtector, Location(2596.47, 679.29, 56.177, 5.92)), Foe(0, Location.init)],
    [Foe(millGuardsman, Location(2639.87, 696.65, 55.803, 4.51)),
    Foe(millLookout, Location(2635.31, 697.35, 56.024, 4.51)),
        Foe(millProtector, Location(2644.64, 697.09, 55.860, 4.51)),
            Foe(millGuardsman, Location(2640.52, 700.75, 55.962, 4.51))],
];

/// Thrall's four walks (OregonCore `npc_thrall_old_hillsbradAI::StartEscort`): where, and how long he waits there.
private immutable Stop[][4] thrallPaths = [
    [ // part 1: 34 points
        Stop(2230.91, 118.765, 82.2947, 2000), Stop(2230.33, 114.980, 82.2946, 0), Stop(2233.36, 111.057, 82.2996, 0),
        Stop(2231.17, 108.486, 82.6624, 0), Stop(2220.22, 114.605, 89.4264, 0), Stop(2215.23, 115.990, 89.4549, 0),
        Stop(2207.97, 105.351, 89.4549, 0), Stop(2202.53, 106.922, 89.4549, 0), Stop(2192.26, 112.618, 89.4549, 2000),
        Stop(2182.96, 117.850, 89.4548, 2000), Stop(2182.11, 120.328, 89.4548, 5000),
        Stop(2182.11, 120.329, 89.4548, 5000), Stop(2182.11, 120.330, 89.4548, 3000),
        Stop(2189.44, 113.922, 89.4549, 0), Stop(2195.63, 110.584, 89.4549, 0), Stop(2201.09, 115.115, 89.4549, 0),
        Stop(2204.34, 121.036, 89.4355, 0), Stop(2208.66, 129.127, 87.9560, 0), Stop(2193.09, 137.940, 88.2164, 0),
        Stop(2173.39, 149.064, 87.9227, 0), Stop(2164.25, 137.965, 85.0595, 0), Stop(2149.31, 125.645, 77.0858, 0),
        Stop(2142.78, 127.173, 75.5954, 0), Stop(2139.28, 133.952, 73.6386, 0), Stop(2139.54, 155.235, 67.1269, 0),
        Stop(2145.38, 167.551, 64.8974, 0), Stop(2134.28, 175.304, 67.9446, 0), Stop(2118.08, 187.387, 68.8141, 0),
        Stop(2105.88, 195.461, 65.1854, 0), Stop(2096.77, 196.939, 65.2117, 0), Stop(2083.90, 209.395, 64.8736, 0),
        Stop(2063.40, 229.509, 64.4883, 25_000), Stop(2063.40, 229.510, 64.4883, 0),
        Stop(2063.40, 229.512, 64.4883, 0),
    ],
    [ // part 2: 32 points
        Stop(2046.70, 251.941, 62.7851, 4000), Stop(2046.70, 251.942, 62.7851, 3000),
        Stop(2011.77, 278.478, 65.3388, 0), Stop(2005.08, 289.676, 66.1179, 0), Stop(2033.11, 337.450, 66.0948, 0),
        Stop(2070.30, 416.208, 66.0893, 0), Stop(2086.76, 469.768, 65.9182, 0), Stop(2101.70, 497.955, 61.7881, 0),
        Stop(2133.39, 530.933, 55.3700, 0), Stop(2157.91, 559.635, 48.5157, 0), Stop(2167.34, 586.191, 42.4394, 0),
        Stop(2174.17, 637.643, 33.9002, 0), Stop(2179.31, 656.053, 34.723, 0), Stop(2183.65, 670.941, 34.0318, 0),
        Stop(2201.50, 668.616, 36.1236, 0), Stop(2221.56, 652.747, 36.6153, 0), Stop(2238.97, 640.125, 37.2214, 0),
        Stop(2251.17, 620.574, 40.1473, 0), Stop(2261.98, 595.303, 41.4117, 0), Stop(2278.67, 560.172, 38.9090, 0),
        Stop(2336.72, 528.327, 40.9369, 0), Stop(2381.04, 519.612, 37.7312, 0), Stop(2412.20, 515.425, 39.2068, 0),
        Stop(2452.39, 516.174, 42.9387, 0), Stop(2467.38, 539.389, 47.4992, 0), Stop(2470.70, 554.333, 46.6668, 0),
        Stop(2478.07, 575.321, 55.4549, 0), Stop(2480.00, 585.408, 56.6921, 0), Stop(2482.67, 608.817, 55.6643, 0),
        Stop(2485.62, 626.061, 58.0132, 2000), Stop(2486.91, 626.356, 58.0761, 2000),
        Stop(2486.91, 626.357, 58.0761, 0),
    ],
    [ // part 3: 39 points
        Stop(2488.58, 660.940, 57.3913, 0), Stop(2502.56, 686.059, 55.6252, 0), Stop(2502.08, 694.360, 55.5083, 0),
        Stop(2491.46, 694.321, 55.7163, 0), Stop(2491.10, 703.300, 55.7630, 0), Stop(2485.64, 702.992, 55.7917, 0),
        Stop(2479.63, 696.521, 55.7901, 0), Stop(2476.24, 696.204, 55.8093, 0), Stop(2475.39, 695.983, 55.8146, 0),
        Stop(2477.75, 694.473, 55.7945, 0), Stop(2481.27, 697.747, 55.7910, 0), Stop(2486.31, 703.131, 55.7861, 0),
        Stop(2490.76, 703.511, 55.7662, 0), Stop(2491.30, 694.792, 55.7195, 0), Stop(2502.08, 694.360, 55.5083, 0),
        Stop(2507.99, 679.298, 56.3760, 0), Stop(2524.79, 669.919, 54.9258, 0), Stop(2543.19, 665.289, 56.2957, 0),
        Stop(2566.49, 664.354, 54.5034, 0), Stop(2592.00, 664.611, 56.4394, 0), Stop(2616.14, 665.499, 55.1610, 0),
        Stop(2623.56, 666.965, 54.3983, 0), Stop(2629.99, 661.059, 54.2738, 0), Stop(2629.00, 656.982, 56.0651, 0),
        Stop(2620.84, 633.007, 56.0300, 3000), Stop(2621.62, 635.352, 56.0300, 0), Stop(2622.99, 639.178, 56.0300, 0),
        Stop(2628.73, 656.693, 56.0610, 0), Stop(2630.34, 661.135, 54.2738, 0), Stop(2635.38, 672.243, 54.4508, 0),
        Stop(2644.13, 668.158, 55.3797, 0), Stop(2646.82, 666.740, 56.9898, 0), Stop(2658.22, 665.432, 57.1725, 0),
        Stop(2661.88, 674.849, 57.1725, 0), Stop(2656.23, 677.208, 57.1725, 0), Stop(2652.28, 670.270, 61.9353, 0),
        Stop(2650.79, 664.290, 61.9302, 0), Stop(2660.48, 659.409, 61.9370, 5000), Stop(2660.48, 659.410, 61.9370, 0),
    ],
    [ // part 4: 14 points
        Stop(2660.48, 659.411, 61.9370, 5000), Stop(2660.48, 659.412, 61.9370, 2000),
        Stop(2652.32, 664.994, 61.9305, 0), Stop(2652.37, 670.561, 61.9368, 0), Stop(2656.05, 676.761, 57.1727, 0),
        Stop(2658.49, 677.166, 57.1727, 0), Stop(2659.28, 667.117, 57.1727, 0), Stop(2649.71, 665.387, 57.1727, 0),
        Stop(2634.79, 672.964, 54.4577, 0), Stop(2635.06, 673.892, 54.4713, 6000),
        Stop(2635.06, 673.893, 54.4713, 6000), Stop(2635.06, 673.890, 54.4713, 0), Stop(2634.30, 661.698, 54.4147, 0),
        Stop(2652.21, 644.396, 56.1906, 0),
    ],
];

@instance("instance_old_hillsbrad")
struct OldHillsbrad
{
    enum Step : ubyte
    {
        flames, drakeComes, lodgesDone, skarlocDismounts, skarlocSpeaks, skarlocFights, armorerFalls,
        epochWave, epochTurn, epochCheck, ending, imageSpeaks, thrallBack, imageSpeaksAgain, imageGoes,
    }
    Schedule!(Step, 16) steps;
    uint barrels, partsDone, wipes;
    bool drakeDied, escortDone;
    @transient EntityRef hero, prisoner, door, mount, skarlocNow, armorerNow, epoch, image;
    @transient EntityRef[] foes, wave;
    @transient uint wavesBeaten, endingStep;
    @transient Location fallenAt;
    // own timers: the beggars' five quiet seconds after one begs (CMaNGOS-tbc's `m_beggarScriptTime`).
    enum Quiet : ubyte { over }
    @transient Schedule!(Quiet, 1) beggarsQuiet;
    @appended EntityRef drakeNow;
    @appended EntityRef[2] skarlocsGuards; // the two who ride up with Skarloc

    void on(ref InstanceContext copy, const ref Restored e)
    {
        drakeDied = drakeDied || copy.entryKilled(drake);
        // Whom these would move were not saved: the walk begins again where it last did.
        with (Step)
            foreach (step; [skarlocDismounts, skarlocSpeaks, skarlocFights, armorerFalls, epochWave, epochTurn,
                    epochCheck, ending, imageSpeaks, thrallBack, imageSpeaksAgain, imageGoes])
                steps.cancel(step);
        if (!escortDone)
            copy.respawnKilled(thrall);
    }

    void on(ref InstanceContext copy, const ref PlayerEntered e)
    {
        if (barrels < 5)
            copy.worldState(barrelState, barrels);
        else if (!drakeDied && !copy.alive(drakeNow) && !steps.pending(Step.flames) && !steps.pending(Step.drakeComes))
            copy.summon(drake, drakePlace); // he came before the copy was last loaded, and was not saved
    }

    void on(ref InstanceContext copy, const ref Asked e)
    {
        if (e.id == progressAsked)
            copy.answer(cast(int)(partsDone | (drakeDied ? 0x10 : 0) | (escortDone ? 0x20 : 0)));
    }

    void on(ref InstanceContext copy, const ref ObjectLoaded e)
    {
        if (e.object.entry == prisonDoor)
            door = e.object;
    }

    void on(ref InstanceContext copy, const ref CreatureLoaded e)
    {
        if (e.creature.entry == taretha)
            prisoner = e.creature;
        else if (e.creature.entry == drake)
            drakeNow = e.creature;
        else if (e.creature.entry == thrall)
        {
            if (e.summoned || !(escortDone || partsDone > 0))
                hero = e.creature;
            else // the prison's, a walk or the whole escort behind him: gone, or at the walk's beginning
            {
                copy.despawn(e.creature);
                if (!escortDone && (hero == e.creature || !copy.alive(hero)))
                    bringBackThrall(copy);
            }
        }
    }

    /// A barrel set ablaze (`event_go_barrel_old_hillsbrad`): once each, five for the lodges.
    void on(ref InstanceContext copy, const ref EventHappened e)
    {
        if (e.event != barrelEvent || barrels >= 5)
            return;
        copy.objectFlags(e.target, 0x10); // GO_FLAG_NO_INTERACT: not twice
        copy.worldState(barrelState, ++barrels);
        if (barrels == 5)
            steps.after(Step.flames, 3.seconds);
    }

    void on(ref InstanceContext copy, const ref Signal e)
    {
        if (e.id == reached)
            return arrived(copy, e.value);
        if (e.id == started)
            foes = null;
        else if (e.id == partDone)
        {
            partsDone = e.value;
            escortDone = partsDone == 4;
            copy.checkpoint();
        }
        else if (e.id == freeTaretha && partsDone == 3 && hero)
            copy.signal(hero, startPart, 4);
        else if (e.id == beggarPassed && e.from.isPlayer && !beggarsQuiet.pending(Quiet.over))
            beg(copy, e.from);
    }

    void on(ref InstanceContext copy, Quiet step) {}

    /// The beggar nearest `player`, within 25 yards, begs of it.
    private void beg(ref InstanceContext copy, EntityRef player)
    {
        Location at, there;
        EntityRef[4] near;
        if (!copy.locationOf(player, at))
            return;
        EntityRef nearest;
        float best = float.max;
        foreach (one; near[0 .. copy.creaturesNear(at, beggar, 25, near[])])
            if (copy.locationOf(one, there) && there.distanceSq(at) < best)
            {
                best = there.distanceSq(at);
                nearest = one;
            }
        if (!nearest)
            return;
        // "Spare a silver, friend?", "Spare a copper? You won't need it soon...", "Got any food?", "Please, $g
        // sir:madam;,
        // I have three hungry children!...", "Psst... Spare a copper for some grog?", "Will work for food...", "Allow
        // me
        // to shine your shoes!..."
        copy.emote(nearest, 20); // (EMOTE_ONESHOT_BEG)
        copy.sayText(nearest, 18_148 + copy.random(7), player);
        beggarsQuiet.after(Quiet.over, 5.seconds);
    }

    /// What Thrall's arrival at a point (part * 100 + point) brings, where it needs others than himself.
    private void arrived(ref InstanceContext copy, int point)
    {
        foreach (i, p; ambushPoints)
            if (p == point)
                return ambush(copy, i);
        switch (point)
        {
        case 100: copy.useObject(door); break;
        case 107:
            armorerNow = copy.summon(armorer, Location(2180.95, 119.19, 89.456, 5.692), 35_000);
            copy.unitFlags(armorerNow, UnitFlag.notAttackable);
            copy.sayText(armorerNow, 15_891); // "Thrall! Come quickly, guards! Thrall is escaping!"
            break;
        case 109:
            copy.castSpell(hero, 32_890, armorerNow); // Knockout
            steps.after(Step.armorerFalls, 1.seconds);
            break;
        case 131: skarlocComes(copy); break;
        case 201: copy.despawn(mount); break; // Thrall rides it now
        case 229: mount = copy.summon(skarlocsMount, Location(2488.64, 625.77, 58.26, 4.71), 10_000); break;
        case 231: copy.moveTo(mount, Location(2517.504, 506.253, 42.329), 1, run: true); break;
        case 337: copy.sayText(prisoner, 15_979); break;
        case 400:
            epoch = copy.summon(epochHunter, Location(2639.13, 698.55, 65.43, 4.59));
            copy.unitFlags(epoch, UnitFlag.notAttackable | UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc);
            copy.sayText(epoch, 16_016);
            wavesBeaten = 0;
            wave = null;
            steps.after(Step.epochWave, 45.seconds);
            break;
        case 401:
            copy.sayText(epoch, 16_019);
            copy.castSpell(prisoner, 33_125); // Shadow Spike: she falls
            copy.signal(prisoner, spike);
            break;
        case 409: copy.sayText(epoch, 16_021); break;
        case 411:
            copy.signal(prisoner, escape);
            endingStep = 0;
            steps.after(Step.ending, 15.seconds);
            break;
        default: break;
        }
    }

    private void ambush(ref InstanceContext copy, size_t which)
    {
        foreach (i, foe; ambushes[which])
        {
            auto c = copy.summon(foe.entry, foe.at, 0, hero);
            if (!c)
                continue;
            foes ~= c;
            if (foe.entry >= 23_175) // the church's and the inn's men stand immune until they come
                copy.unitFlags(c, UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc, set: false);
            copy.attack(c, hero);
            if (i == 0 && ambushLines[which])
                copy.sayText(c, ambushLines[which]);
            if (which == 4 && i == 1)
                copy.sayText(c, 15_958); // the barn's lookout
        }
    }

    /// Captain Skarloc and two guards ride up to where Thrall waits, speak, and attack after 20 seconds.
    private void skarlocComes(ref InstanceContext copy)
    {
        enum guarded = UnitFlag.notAttackable | UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc;
        const at = Location(2000.201, 277.9190, 66.4911, 6.11);
        skarlocNow = copy.summon(skarloc, at);
        copy.mount(skarlocNow, skarlocsHorse); // on the horse he leaves when he dismounts
        skarlocsGuards[0] = copy.summon(warden, Location(at.x - 2, at.y - 2, at.z, at.orientation));
        skarlocsGuards[1] = copy.summon(veteran, Location(at.x + 2, at.y + 2, at.z, at.orientation));
        copy.unitFlags(skarlocNow, guarded);
        copy.moveTo(skarlocNow, Location(2047.90, 254.85, 62.822), 1, run: true);
        static immutable Location[2] guardPlaces = [Location(2044.12, 253.47, 62.748),
            Location(2049.22, 258.16, 62.754)];
        foreach (i, g; skarlocsGuards)
        {
            copy.unitFlags(g, guarded);
            copy.moveTo(g, guardPlaces[i], 1, run: true);
        }
        steps.after(Step.skarlocDismounts, 8.seconds);
    }

    void on(ref InstanceContext copy, Step step)
    {
        final switch (step)
        {
        case Step.flames:
            copy.respawnObject(roaringFlame, 1800);
            steps.after(Step.drakeComes, 2.seconds);
            break;
        case Step.drakeComes:
            if (!drakeDied)
                copy.sayText(copy.summon(drake, drakePlace), 15_737);
            steps.after(Step.lodgesDone, 7.seconds);
            break;
        case Step.lodgesDone:
            copy.killCreditAll(lodgeCredit);
            copy.worldState(barrelState, 0);
            break;
        case Step.armorerFalls: copy.despawn(armorerNow); break;
        case Step.skarlocDismounts, Step.skarlocSpeaks, Step.skarlocFights: skarlocStep(copy, step); break;
        case Step.epochWave, Step.epochTurn, Step.epochCheck: epochStep(copy, step); break;
        case Step.ending: ending(copy); break;
        case Step.imageSpeaks, Step.thrallBack, Step.imageSpeaksAgain, Step.imageGoes: imageStep(copy, step); break;
        }
    }

    private void skarlocStep(ref InstanceContext copy, Step step)
    {
        static immutable Location[3] walkTo = [Location(2056.80, 240.81, 63.538), Location(2052.94, 239.37, 63.219),
            Location(2058.66, 243.99, 63.59)];
        if (step == Step.skarlocDismounts)
        {
            copy.mount(skarlocNow, 0);
            mount = copy.summon(skarlocsMount, Location(2049.90, 256.85, 62.822, 6.11));
            copy.moveTo(skarlocNow, walkTo[0], 1);
            foreach (i, g; skarlocsGuards)
                copy.moveTo(g, walkTo[i + 1], 1);
            steps.after(Step.skarlocSpeaks, 4.seconds);
        }
        else if (step == Step.skarlocSpeaks)
        {
            copy.sayText(skarlocNow, 15_909);
            steps.after(Step.skarlocFights, 8.seconds);
        }
        else
            foreach (c; [skarlocNow, skarlocsGuards[0], skarlocsGuards[1]])
            {
                copy.unitFlags(c, UnitFlag.notAttackable | UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc, set: false);
                copy.attack(c, hero);
            }
    }

    /// The Epoch Hunter's waves: summoned standing, turned Infinite 6 (then 5) seconds later and sent at Thrall; the
    /// next when they are dead (looked at every 5 seconds); after the third, himself.
    private void epochStep(ref InstanceContext copy, Step step)
    {
        if (!copy.alive(hero))
            return;
        if (step == Step.epochWave)
        {
            wave = null;
            foreach (foe; epochWaves[wavesBeaten])
                if (foe.entry)
                {
                    auto c = copy.summon(foe.entry, foe.at);
                    copy.unitFlags(c, UnitFlag.notAttackable | UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc);
                    wave ~= c;
                }
            steps.after(Step.epochTurn, wavesBeaten == 0 ? 6.seconds : 5.seconds);
        }
        else if (step == Step.epochTurn)
        {
            foreach (c; wave)
            {
                copy.castSpell(c, 33_133); // the transformation
                const into = c.entry == millGuardsman ? (copy.heroic ? heroicSlayer : infiniteSlayer)
                    : c.entry == millProtector ? (copy.heroic ? heroicDefiler : infiniteDefiler)
                    : copy.heroic ? heroicSaboteur : infiniteSaboteur;
                copy.changeEntry(c, into);
                copy.unitFlags(c, UnitFlag.notAttackable | UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc, set: false);
                copy.attack(c, hero);
            }
            steps.every(Step.epochCheck, 5.seconds);
        }
        else
        {
            foreach (c; wave)
                if (copy.alive(c))
                    return;
            steps.cancel(Step.epochCheck);
            if (++wavesBeaten < 3)
            {
                steps.after(Step.epochWave, 0.msecs);
                return;
            }
            copy.unitFlags(epoch, UnitFlag.notAttackable | UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc, set: false);
            copy.moveTo(epoch, Location(2638.60, 686.948, 58.245), 1);
            copy.attack(epoch, hero);
            copy.attack(hero, epoch);
        }
    }

    /// After the Epoch Hunter: Taretha and Thrall speak, Erozion comes and wipes his memory, she goes.
    private void ending(ref InstanceContext copy)
    {
        static immutable uint[11] waits = [10_000, 10_000, 5000, 5000, 5000, 10_000, 5000, 6000, 3000, 0, 0];
        switch (endingStep++)
        {
        case 0: copy.sayText(hero, 16_083); break;
        case 1: copy.sayText(prisoner, 16_085); break;
        case 2: copy.sayText(hero, 16_084); break;
        case 3:
            image = copy.summon(erozion, Location(2648.47, 684.43, 55.713, 3.86), 300_000);
            copy.castSpell(image, 7791); // Teleport: he appears
            copy.sayText(image, 16_086); // "I believe I can explain everything to you two..."
            break;
        case 4: copy.castSpell(image, 33_336); break; // Memory Wipe
        case 5: copy.sayText(image, 16_087); break;
        case 6: copy.sayText(image, 16_088); break;
        case 7:
            copy.castSpell(image, 33_337); // Memory Wipe Resume
            copy.sayText(hero, 16_089);
            break;
        case 8:
            copy.sayText(prisoner, 16_090);
            copy.signal(hero, resume);
            copy.killCreditAll(escortCredit);
            break;
        case 9:
            copy.moveTo(prisoner, Location(2639.96, 703.66, 56.056), 1);
            copy.despawn(prisoner, 11_000);
            return;
        default: return;
        }
        steps.after(Step.ending, waits[endingStep - 1].msecs);
    }

    void on(ref InstanceContext copy, const ref CreatureDied e)
    {
        switch (e.creature.entry)
        {
        case drake: drakeDied = true; copy.checkpoint(); break;
        case skarloc: if (partsDone == 0) partsDone = 1; copy.checkpoint(); break;
        case epochHunter: copy.signal(hero, resume); break;
        case thrall: if (e.creature == hero && !escortDone) thrallFell(copy); break;
        default: break;
        }
    }

    /// Thrall dead on his way: what came for him goes, and an image of Erozion brings him back.
    private void thrallFell(ref InstanceContext copy)
    {
        steps.clear();
        copy.locationOf(hero, fallenAt);
        foreach (c; foes ~ wave ~ skarlocsGuards[] ~ [skarlocNow, epoch, armorerNow])
            if (c && copy.alive(c))
                copy.despawn(c);
        foes = wave = null;
        skarlocNow = epoch = EntityRef.init;
        skarlocsGuards[] = EntityRef.init;
        if (++wipes > 20)
        {
            escortDone = true; // twenty times: the escort is over
            return;
        }
        image = copy.summon(imageOfErozion, Location(fallenAt.x + 2, fallenAt.y + 2, fallenAt.z, fallenAt.orientation));
        copy.castSpell(image, 7791);
        steps.after(Step.imageSpeaks, 2.seconds);
    }

    private void imageStep(ref InstanceContext copy, Step step)
    {
        final switch (step)
        {
        case Step.imageSpeaks: // the last time he can: his own words for it
            copy.sayText(image, wipes == 20 ? 16_731 : 16_729);
            steps.after(Step.thrallBack, 15.seconds);
            break;
        case Step.thrallBack:
            copy.despawn(hero);
            bringBackThrall(copy);
            copy.signal(prisoner, standUp);
            steps.after(Step.imageSpeaksAgain, 5.seconds);
            break;
        case Step.imageSpeaksAgain:
            steps.after(Step.imageGoes, 15.seconds);
            break;
        case Step.imageGoes:
            copy.castSpell(image, 7791);
            copy.despawn(image, 1500);
            break;
        case Step.flames, Step.drakeComes, Step.lodgesDone, Step.skarlocDismounts, Step.skarlocSpeaks,
                Step.skarlocFights, Step.armorerFalls, Step.epochWave, Step.epochTurn, Step.epochCheck, Step.ending:
            break;
        }
    }

    /// Thrall where the next walk begins (Skarloc's horse waiting beside him after the first).
    private void bringBackThrall(ref InstanceContext copy)
    {
        hero = copy.summon(thrall, checkpoints[partsDone]);
        if (partsDone == 1)
            mount = copy.summon(skarlocsMount, Location(2047.90, 254.85, 62.822, 5.94));
    }
}

/// Thrall: his four walks, each begun at a player's word (his gossip), what he does on the way, and his fighting.
@creature("npc_thrall_old_hillsbrad")
struct Thrall
{
    // own timers: Strike and Shield Block are his script's (OregonCore), and his walks' waits
    enum Step : ubyte { next, strike, shieldBlock, emoteOff }
    Schedule!Step steps;
    ubyte part;     /// the walk under way (1-4), 0: none
    uint point;     /// its point he goes to, or waits at
    bool running, paused, remount, lowHealth;
    bool atPoint, nextAfterFight; /// arrived at `point`; its wait ran out in a fight
    EntityRef hero; /// the player who sent him off

    private static int progress(ref CreatureContext me) { return me.askDungeon(progressAsked); }

    void on(ref CreatureContext me, const ref Spawned e)
    {
        if ((progress(me) & 0xF) > 0)
            armed(me);
    }

    private static void armed(ref CreatureContext me)
    {
        me.display(18_165);
        me.equip(927, 2129); // a Double Axe and a Large Round Shield: his armory's
    }

    void on(ref CreatureContext me, const ref GossipHello e)
    {
        const p = progress(me);
        GossipMenu menu;
        if (part || (p & 0x20))
            return me.sendGossip(e.player, 0, menu);
        switch (p & 0xF)
        {
        case 0:
            if (p & 0x10) // Lieutenant Drake dead
                menu.add(GossipIcon.chat, "We are ready to get you out of here, Thrall. Let's go!", 1);
            return me.sendGossip(e.player, 9568, menu);
        case 1: return me.sendGossip(e.player, 9614, menu.add(GossipIcon.chat, "Taretha cannot see you, Thrall.", 2));
        case 2: return me.sendGossip(e.player, 9597, menu.add(GossipIcon.chat, "We're ready, Thrall.", 3));
        default: return me.sendGossip(e.player, 0, menu);
        }
    }

    void on(ref CreatureContext me, const ref GossipSelect e)
    {
        if (!offered(me, actionOf(e)))
            return me.closeGossip(e.player); // another sent him off while this player's menu was open
        GossipMenu menu;
        switch (actionOf(e))
        {
        case 1:
            me.closeGossip(e.player);
            me.sayText(17_622);
            return begin(me, 1, e.player);
        case 2:
            return me.sendGossip(e.player, 9579,
                menu.add(GossipIcon.chat, "The situation is rather complicated, Thrall. "
                ~ "It would be best for you to head into the mountains now, before more of Blackmoore's men show up. "
                ~ "We'll make sure Taretha is safe.", 20));
        case 20: return me.sendGossip(e.player, 9580, menu.add(GossipIcon.chat, "Tarren Mill.", 22));
        case 22:
            me.closeGossip(e.player);
            me.sayText(15_916);
            return begin(me, 2, e.player);
        case 3:
            me.closeGossip(e.player);
            return begin(me, 3, e.player);
        default: break;
        }
    }

    /// Whether his menu has `action` now.
    private bool offered(ref CreatureContext me, uint action)
    {
        const p = progress(me);
        if (part || (p & 0x20))
            return false;
        switch (p & 0xF)
        {
        case 0: return action == 1; // (offered with Drake dead, who stays so)
        case 1: return action == 2 || action == 20 || action == 22;
        case 2: return action == 3;
        default: return false;
        }
    }

    private static uint actionOf(const ref GossipSelect e)
    {
        switch (e.action)
        {
        case 1, 2, 20, 22, 3: return e.action;
        default: return 0;
        }
    }

    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id == startPart && !part)
            begin(me, cast(ubyte) e.value, EntityRef.init);
        else if (e.id == resume && part)
        {
            paused = false;
            steps.after(Step.next, 0.msecs);
        }
    }

    private void begin(ref CreatureContext me, ubyte which, EntityRef player)
    {
        part = which;
        point = 0;
        running = true;
        paused = nextAfterFight = false;
        hero = player;
        me.npcFlags(0);
        me.signalDungeon(started, which);
        go(me);
    }

    private void go(ref CreatureContext me)
    {
        atPoint = false;
        const s = thrallPaths[part - 1][point];
        me.moveTo(Location(s.x, s.y, s.z), point, run: running);
    }

    /// Back to the point he had reached before a fight, without arriving there again.
    private void back(ref CreatureContext me)
    {
        const s = thrallPaths[part - 1][point];
        me.moveTo(Location(s.x, s.y, s.z), uint.max, run: running);
    }

    void on(ref CreatureContext me, const ref MovementDone e)
    {
        if (!part || e.point != point || atPoint)
            return;
        atPoint = true;
        const which = part, at = point, wait = thrallPaths[part - 1][point].waitMs;
        switch (which)
        {
        case 1: atPrison(me); break;
        case 2: onHorse(me); break;
        case 3: atTarrenMill(me); break;
        default: atTheInn(me); break;
        }
        me.signalDungeon(reached, which * 100 + cast(int) at);
        if (part && !paused) // (the walk may have ended there)
            steps.after(Step.next, wait.msecs);
    }

    private void atPrison(ref CreatureContext me)
    {
        switch (point)
        {
        case 8: running = false; break;
        case 9: me.sayText(15_892); break;
        case 10:
            me.sayText(15_893);
            me.standState(StandState.kneel);
            break;
        case 11:
            armed(me);
            me.standState(StandState.stand);
            running = true;
            break;
        case 12:
            if (hero)
                me.face(hero);
            me.sayText(15_894);
            break;
        case 31:
            me.emoteState(25); // pointing
            steps.after(Step.emoteOff, 2.seconds);
            me.sayText(15_908);
            break;
        case 33:
            me.npcFlags(1); // gossip: the next walk waits for Skarloc's death and a word
            part = 0;
            break;
        default: break;
        }
    }

    private void onHorse(ref CreatureContext me)
    {
        switch (point)
        {
        case 1:
            me.sayText(15_948);
            me.mount(18_223); // Skarloc's horse
            break;
        case 29:
            me.mount(0);
            running = false;
            break;
        case 30:
            me.sayText(15_969);
            me.emoteState(5); // exclamation
            steps.after(Step.emoteOff, 2.seconds);
            break;
        case 31: done(me, 2); break;
        default: break;
        }
    }

    private void atTarrenMill(ref CreatureContext me)
    {
        switch (point)
        {
        case 3, 36: running = false; break;
        case 6: me.sayText(15_970); break;
        case 13:
            me.sayText(15_974);
            running = true;
            break;
        case 24:
            if (hero)
                me.face(hero);
            me.sayText(15_975);
            break;
        case 27: me.sayText(15_977); break;
        case 38:
            me.sayText(15_978);
            done(me, 3);
            break;
        default: break;
        }
    }

    private void atTheInn(ref CreatureContext me)
    {
        switch (point)
        {
        case 0: me.sayText(16_017); break;
        case 1: me.sayText(16_020); break;
        case 9, 11: paused = true; break; // the Epoch Hunter; Taretha's freedom and Erozion
        case 13: done(me, 4); break;
        default: break;
        }
    }

    /// The walk is over: the dungeon counts it, and he is a gossip again (but after the last).
    private void done(ref CreatureContext me, ubyte which)
    {
        part = 0;
        me.signalDungeon(partDone, which);
        if (which < 4)
            me.npcFlags(1);
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.next:
            if (!part || paused)
                return;
            if (me.inCombat) // he goes on once the fight is over
            {
                nextAfterFight = true;
                return;
            }
            if (++point >= thrallPaths[part - 1].length)
                return done(me, part);
            go(me);
            break;
        case Step.strike:
            if (!me.inCombat)
                return;
            me.castSpell(14_516, me.victim);
            steps.after(step, between(me, 4000, 7000));
            break;
        case Step.shieldBlock:
            if (!me.inCombat)
                return;
            me.castSelf(12_169);
            steps.after(step, between(me, 8000, 15_000));
            break;
        case Step.emoteOff: me.emoteState(0); break;
        }
    }

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        static immutable uint[4] aggro = [17_600, 17_601, 17_602, 17_603];
        me.sayText(aggro[me.random(4)]);
        if (part == 2 && point >= 1 && point < 29)
        {
            me.mount(0);
            remount = true;
        }
        steps.after(Step.strike, between(me, 3000, 7000));
        steps.after(Step.shieldBlock, between(me, 6000, 11_000));
    }

    void on(ref CreatureContext me, const ref Evaded e)
    {
        lowHealth = false;
        if (!part)
            return;
        static immutable uint[3] leave = [17_607, 17_608, 17_609];
        me.sayText(leave[me.random(3)]);
        if (remount)
        {
            remount = false;
            me.mount(18_223);
        }
        if (nextAfterFight)
        {
            nextAfterFight = false;
            steps.after(Step.next, 0.msecs);
        }
        else if (atPoint)
            back(me);
        else
            go(me);
    }

    void on(ref CreatureContext me, const ref Damaged e)
    {
        if (!lowHealth && e.after < 20)
        {
            lowHealth = true;
            me.sayText(me.random(2) ? 17_610 : 17_611);
        }
    }

    void on(ref CreatureContext me, const ref KilledUnit e)
    {
        static immutable uint[3] kills = [17_604, 17_605, 17_606];
        me.sayText(kills[me.random(3)]);
    }

    void on(ref CreatureContext me, const ref Died e) { me.sayText(me.random(2) ? 17_612 : 17_613); }
}

/// Taretha: in her Shadow Prison at the inn; her word sends Thrall to his last walk, and she walks free.
@creature("npc_taretha")
struct Taretha
{
    bool walking;
    uint point;

    void on(ref CreatureContext me, const ref Spawned e) { me.castSelf(33_071, triggered: true); } // Shadow Prison

    void on(ref CreatureContext me, const ref GossipHello e)
    {
        GossipMenu menu;
        if ((me.askDungeon(progressAsked) & 0xF) == 3)
            menu.add(GossipIcon.chat, "Strange wizard?", 1);
        me.sendGossip(e.player, 9610, menu);
    }

    void on(ref CreatureContext me, const ref GossipSelect e)
    {
        GossipMenu menu;
        if (e.action == 1)
            me.sendGossip(e.player, 9613, menu.add(GossipIcon.chat,
                "We'll get you out. Taretha. Don't worry. I doubt the wizard would wander too far away.", 2));
        else if (e.action == 2)
        {
            me.closeGossip(e.player);
            me.signalDungeon(freeTaretha);
        }
    }

    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id == spike)
            me.standState(StandState.dead);
        else if (e.id == standUp)
            me.standState(StandState.stand);
        else if (e.id == escape && !walking)
        {
            walking = true;
            point = 0;
            walk(me);
        }
    }

    private void walk(ref CreatureContext me)
    {
        Waypoint w;
        if (me.waypoint(point, w))
            me.moveTo(w.at, point);
    }

    void on(ref CreatureContext me, const ref MovementDone e)
    {
        if (!walking || e.point != point)
            return;
        if (point == 0)
        {
            me.standState(StandState.stand);
            me.removeAura(me.self, 33_071);
        }
        else if (point == 6)
            me.sayText(16_082);
        else if (point == 7)
            me.emote(4); // cheer
        if (++point < me.waypointCount)
            walk(me);
        else
            walking = false;
    }
}

/// Erozion: a pack of Incendiary Bombs for whoever has none while the lodges stand.
@creature("npc_erozion")
struct Erozion
{
    void on(ref CreatureContext me, const ref GossipHello e)
    {
        GossipMenu menu;
        if (me.itemCount(e.player, incendiaryBombs) == 0)
            menu.add(GossipIcon.chat, "I need a pack of Incendiary Bombs.", 1);
        me.sendGossip(e.player, 9778, menu);
    }

    void on(ref CreatureContext me, const ref GossipSelect e)
    {
        if (e.action != 1)
            return;
        me.giveItem(e.player, incendiaryBombs);
        GossipMenu none;
        me.sendGossip(e.player, 9515, none);
    }
}

/// Bartolo Ginsetti: a player passing (his area trigger) hears of his greatness, and sees his muscles; once a minute.
@creature("npc_bartolo_ginsetti")
struct BartoloGinsetti
{
    // own timers: his flex five seconds on, his second boast and flex eight, a minute before he boasts again.
    enum Step : ubyte { flex, boast, ready }
    Schedule!Step steps;
    bool boasting;

    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id != bartoloPassed || boasting)
            return;
        boasting = true;
        me.face(e.from);
        me.emote(25); // (EMOTE_ONESHOT_POINT)
        me.sayText(18_137, e.from); // "You there! Yes, you, peasant $g boy:girl;. Come quickly, I must tell you ..."
        steps.after(Step.flex, 5.seconds);
        steps.after(Step.boast, 8.seconds);
        steps.after(Step.ready, 60.seconds);
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.flex: me.emote(23); break; // (EMOTE_ONESHOT_FLEX)
        case Step.boast:
            me.emote(23);
            me.sayText(18_138); // "Ooooh, YAH! Gaze upon my rippling musculature. Bask in the glow of my physique."
            break;
        case Step.ready: boasting = false; break;
        }
    }
}

/// Area trigger 4501, before Bartolo Ginsetti: he boasts at the living player passing.
@areaTrigger("at_bartolo_ginsetti")
struct AtBartoloGinsetti
{
    void on(ref AreaTriggerContext at, const ref TriggerEntered e)
    {
        if (at.healthPercentOf(e.player) == 0)
            return;
        if (const him = at.creatureNear(bartolo, e.at, 60))
            at.signal(him, bartoloPassed);
    }
}

/// Area triggers 4502-4504, by Southshore's beggars: the nearest begs of the living player passing (the dungeon's
/// script keeps their quiet seconds).
@areaTrigger("at_beggar")
struct AtBeggar
{
    void on(ref AreaTriggerContext at, const ref TriggerEntered e)
    {
        if (at.healthPercentOf(e.player) != 0)
            at.signalDungeon(beggarPassed);
    }
}

/// Area trigger 4498, at Southshore's inn: Commander Mograine's EventAI hears of the player (its event A: his relay,
/// once each ten minutes by its own phase).
@areaTrigger("at_southshore_inn")
struct AtSouthshoreInn
{
    void on(ref AreaTriggerContext at, const ref TriggerEntered e)
    {
        if (const him = at.creatureNear(mograine, e.at, 80))
            at.aiEvent(him, 5, e.player); // (AI_EVENT_CUSTOM_EVENTAI_A)
    }
}

/// A barrel of Durnholde set ablaze: the dungeon's script counts it (`EventHappened`).
@scriptedEvent("event_go_barrel_old_hillsbrad")
struct BarrelEvent
{
    void on(ref EventContext c, const ref EventStarted e) {}
}

unittest
{
    import dmangos.content.testing;

    alias self = dmangos.content.oldhillsbrad;
    auto copy = runInstance!self("instance_old_hillsbrad");

    // Five barrels: the frame counts them; the lodges burn, Drake comes, the quest's credit.
    foreach (n; 1 .. 6)
        copy.raise(EventHappened(barrelEvent, playerRef, objectRef(182_589, n)));
    assert(copy.host.done("world state 2436 5"));
    copy.raise(EventHappened(barrelEvent, playerRef, objectRef(182_589, 6)));
    assert(copy.host.times("world state 2436 5") == 1, "no sixth");
    copy.run(5000);
    assert(copy.host.done("summon 17848") && copy.host.done("text 17848 15737"));
    copy.run(7000);
    assert(copy.host.done("credit 20155") && copy.host.done("world state 2436 0"));
    copy.raise(CreatureDied(creatureRef(drake)));
    assert(copy.state!OldHillsbrad.drakeDied);

    // Thrall's first walk: the Armorer, then Skarloc and his guards, who fight after 20 seconds.
    copy.raise(CreatureLoaded(creatureRef(thrall)));
    copy.raise(Signal(creatureRef(thrall), reached, 107));
    assert(copy.host.done("summon 18764") && copy.host.done("text 18764 15891"));
    copy.raise(Signal(creatureRef(thrall), reached, 117));
    assert(copy.host.times("summon 17860") == 2 && copy.host.done("attack 17833"), "the first ambush");
    copy.raise(Signal(creatureRef(thrall), reached, 131));
    assert(copy.host.done("summon 17862") && copy.host.done("move 17862 1"));
    assert(copy.host.done("mount 17862 18223"), "Skarloc rides in");
    copy.run(12_000);
    assert(copy.host.done("mount 17862 0"), "and dismounts");
    assert(copy.host.done("summon 18798") && copy.host.done("text 17862 15909"));
    copy.run(8000);
    assert(copy.host.done("attack 17862"));
    copy.raise(CreatureDied(creatureRef(skarloc, 1009)));
    assert(copy.state!OldHillsbrad.partsDone == 1);

    // Thrall falls: Erozion's image brings him back where the second walk begins, his horse beside him.
    copy.host.forget();
    copy.raise(CreatureDied(creatureRef(thrall)));
    assert(copy.host.done("summon 19438"));
    copy.run(2000);
    assert(copy.host.done("text 19438 16729"));
    copy.run(15_000);
    assert(copy.host.done("summon 17876") && copy.host.done("summon 18798"));
    assert(copy.state!OldHillsbrad.wipes == 1);

    // The Epoch Hunter: the first wave after 45 seconds, turned Infinite 6 seconds later.
    copy.raise(Signal(creatureRef(thrall), reached, 400));
    assert(copy.host.done("summon 18096") && copy.host.done("text 18096 16016"));
    copy.run(45_000);
    assert(copy.host.done("summon 18092") && copy.host.done("summon 18094") && copy.host.done("summon 18093"));
    copy.run(6000);
    assert(copy.host.done("become 18092 18170") && copy.host.done("become 18093 18171")
        && copy.host.done("become 18094 18172"));

    // Southshore: a beggar begs of a passing player, then is quiet five seconds; Bartolo boasts once a minute.
    copy.host.forget();
    copy.host.near = [creatureRef(beggar)];
    copy.raise(Signal(playerRef, beggarPassed));
    copy.raise(Signal(playerRef, beggarPassed));
    assert(copy.host.times("emote 20432 20") == 1, "one beggar's begging, then quiet");
    copy.run(5000);
    copy.raise(Signal(playerRef, beggarPassed));
    assert(copy.host.times("emote 20432 20") == 2, "and again five seconds on");
    auto boaster = runCreature!self("npc_bartolo_ginsetti", bartolo);
    boaster.raise(Signal(playerRef, bartoloPassed));
    boaster.raise(Signal(playerRef, bartoloPassed));
    assert(boaster.host.times("text 18137") == 1 && boaster.host.done("emote 25"));
    boaster.run(8000);
    assert(boaster.host.times("emote 23") == 2 && boaster.host.done("text 18138"));
    boaster.run(52_000);
    boaster.raise(Signal(playerRef, bartoloPassed));
    assert(boaster.host.times("text 18137") == 2, "a minute on, again");

    // Thrall himself: sent off, he says so and walks; at the door's point the dungeon hears of it.
    auto him = runCreature!self("npc_thrall_old_hillsbrad", thrall);
    him.raise(GossipSelect(playerRef, 0, 0, 1));
    assert(him.host.done("text 17622") && him.host.done("dungeon oldhillsbrad.started 1") && him.host.done("move 0"));
    him.raise(MovementDone(0));
    assert(him.host.done("dungeon oldhillsbrad.reached 100"));
    him.run(2000);
    assert(him.host.done("move 1"), "on after his 2 seconds there");
}
