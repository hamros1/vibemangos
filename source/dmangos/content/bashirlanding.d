/**
 * Bash'ir Landing's raid (Blade's Edge Mountains): every two hours the Skyguard's Aether-Tech, their lieutenant and
 * three rangers gather at the Skyguard Outpost, hear the lieutenant out, mount their nether rays and fly to the
 * Bash'ir crystalforge, where the raiders and spell-thieves about it are gone; three fights there (Slavering Slaves
 * and the Flesh Fiend; Subprimals and three Disruptor Towers; Controllers, Reckoners and the Grand Collector with his
 * inquisitors), the Bash'ir sending one of theirs at the Aether-Tech every few seconds, each fight won bringing an
 * Aether-tech vendor down on its ray; the last, a few minutes to trade, and the Skyguard fly home. The Aether-Tech's
 * death ends it.
 *
 * Facts from CMaNGOS-tbc's `bashir_landing.cpp` and `world_outland.cpp` (its places, its spawn points and their
 * phases, the counts, the timers of the intro and the waves, the lines), the world DB (the paths of the Skyguard and
 * the vendors, the texts) and 2.4.3's Spell.dbc (each spell cast below is there). The continent's part is
 * `BashirRaid`, a component of `dmangos.content.outlandmap`'s script; the creatures' parts are here. The apprentice,
 * once loaded, keeps the outpost loaded (as CMaNGOS-tbc's active object): the Skyguard's home while they are away.
 * Done otherwise: the raid starts on even hours of the server's local time (CMaNGOS-tbc: UTC); a fight's boss called,
 * no more replacements come (CMaNGOS-tbc spawns on for every later death); the Grand Collector's inquisitors and the
 * Disruptor Tower's bolt bunny are found near after the summoning cast (no event tells a creature of a spell's summon).
 * The rangers' aggro lines (the world DB's -1015055 to -1015061, which CMaNGOS-tbc defines and never says) are said,
 * one at random, now and then as they engage.
 * Not done: the Flesh Fiend eating a slave's corpse (no script call finds a dead creature); the Signal Flare's height
 * (its destination is not a script's to change); the mana-debt slaves at the quarter hours (relay 10140: a continent's
 * script cannot run a relay); 3.3.5a's timer world state (2.4.3 has none).
 */
module dmangos.content.bashirlanding;

import dmangos.scripting;

/// The Skyguard's raid's signals: the continent's to its creatures, theirs back.
enum Tag bashirStart = tag!"bashir.start", bashirMount = tag!"bashir.mount", bashirFly = tag!"bashir.fly",
    bashirRangerPath = tag!"bashir.ranger_path", bashirLanded = tag!"bashir.landed", bashirReady = tag!"bashir.ready",
    bashirFlare = tag!"bashir.flare", bashirVendorDone = tag!"bashir.vendor_done", bashirOutro = tag!"bashir.outro",
    bashirGone = tag!"bashir.gone";

private enum uint mountNetherRay = 21_156, spellSpiritSpawnIn = 17_321, spellEtherealTeleport = 34_427,
    emoteUseStandingNoSheathe = 233, emoteUseStanding = 69;

/// The creatures of the raid.
enum BashirNpc : uint
{
    apprentice = 23_473, aetherTech = 23_241, ranger = 23_242, lieutenant = 23_430,
    assistant = 23_243, adept = 23_244, master = 23_245,
    slave = 23_246, subprimal = 23_247, controller = 23_368, reckoner = 23_332, inquisitor = 23_414,
    fleshFiend = 23_249, disruptorTower = 23_250, grandCollector = 23_333,
    raider = 22_241, spellThief = 22_242, boltBunny = 23_307,
}

/// Where the raid's fights stand.
enum BashirStage : ubyte { idle, gathering, wave1, interlude1, wave2, interlude2, wave3, interlude3, trading }

private struct SpawnPoint
{
    Location at;
    ubyte phase; /// 1, 2 or 3: the fight whose creature comes here (a slave, a subprimal, a controller or reckoner)
}

/// The continent's part of the raid: its clock, its intro, its fights (`dmangos.content.outlandmap` holds it).
struct BashirRaid
{
    static immutable Location apprenticeAt = Location(2522.06f, 7332.36f, 373.52f),
        crystalforge = Location(4020.64f, 5895.31f, 267.32f),
        techAt = Location(2515.963f, 7331.445f, 375.0656f, 4.08407f),
        lieutenantAt = Location(2511.741f, 7324.75f, 374.971f, 1.832596f);
    static immutable Location[3] rangersAt = [Location(2508.059f, 7327.602f, 375.2871f, 5.51524f),
        Location(2509.62f, 7328.884f, 375.582f, 5.61996f), Location(2510.918f, 7330.019f, 375.7001f, 5.5676f)];
    static immutable Location[3] vendorsAt = [Location(3941.35f, 5911.558f, 383.8647f),
        Location(3942.124f, 5913.187f, 385.3546f), Location(3942.078f, 5911.988f, 384.3665f)];
    static immutable Location fiendAt = Location(3971.717f, 5844.253f, 266.7054f, 3.682645f),
        collectorAt = Location(3982.51f, 5840.563f, 266.6467f, 1.27409f);
    static immutable Location[3] towersAt = [Location(3950.263f, 5872.112f, 266.1565f, 0.0698f),
        Location(3959.747f, 5844.606f, 266.2597f, 2.86234f), Location(3985.801f, 5824.674f, 265.8477f, 3.543018f)];
    static immutable Location[9] defendersAt = [Location(3987.066f, 5828.364f, 266.4626f, 1.117011f),
        Location(3982.202f, 5826.089f, 265.8585f, 0.9948376f), Location(3988.97f, 5822.692f, 265.44f, 1.27409f),
        Location(3953.648f, 5874.088f, 266.0405f, 0.2268928f), Location(3949.731f, 5876.353f, 265.7751f, 0.1745329f),
        Location(3952.306f, 5868.657f, 266.1395f, 0.3141593f), Location(3962.829f, 5846.46f, 266.5654f, 0.715585f),
        Location(3956.881f, 5847.137f, 266.8138f, 0.6632251f), Location(3961.659f, 5841.467f, 265.6436f, 0.7679449f)];
    /// The fights' spawn points (CMaNGOS-tbc's, from sniffs): a fight uses its own and the one's before it.
    static immutable SpawnPoint[30] points = [
        { Location(3954.099f, 5896.103f, 265.4047f, 4.263914f), 2 },
        { Location(3954.123f, 5895.753f, 265.333f, 4.513785f), 1 },
        { Location(3954.14f, 5883.52f, 265.8082f, 3.529384f), 3 },
        { Location(3954.405f, 5883.173f, 265.7686f, 3.341078f), 1 },
        { Location(3956.501f, 5867.157f, 265.7953f, 2.243402f), 2 },
        { Location(3956.555f, 5867.063f, 265.7869f, 0.1047198f), 1 },
        { Location(3960.026f, 5851.23f, 267.0371f, 3.263047f), 1 },
        { Location(3960.457f, 5851.486f, 267.0367f, 2.412842f), 3 },
        { Location(3960.875f, 5901.212f, 266.748f, 3.714837f), 2 },
        { Location(3961.224f, 5901.752f, 266.8205f, 0.4712389f), 1 },
        { Location(3962.268f, 5880.346f, 264.35f, 0.6926048f), 3 },
        { Location(3963.943f, 5891.918f, 265.5939f, 3.599896f), 3 },
        { Location(3964.152f, 5891.268f, 265.5515f, 0.9250245f), 1 },
        { Location(3964.454f, 5865.78f, 265.7123f, 4.060629f), 3 },
        { Location(3965.698f, 5852.543f, 267.077f, 3.417504f), 3 },
        { Location(3966.984f, 5837.517f, 265.152f, 0.721127f), 1 },
        { Location(3967.059f, 5837.698f, 265.1926f, 0.5973462f), 2 },
        { Location(3970.29f, 5873.223f, 265.2673f, 0.3797616f), 2 },
        { Location(3972.134f, 5859.938f, 266.3955f, 5.842862f), 2 },
        { Location(3975.669f, 5849.6f, 267.0623f, 6.156796f), 2 },
        { Location(3980.986f, 5834.263f, 266.3177f, 1.282679f), 1 },
        { Location(3981.247f, 5834.633f, 266.3542f, 5.053397f), 3 },
        { Location(3991.14f, 5839.3f, 266.884f, 1.796547f), 2 },
        { Location(3995.316f, 5832.168f, 266.8185f, 4.12309f), 1 },
        { Location(3995.352f, 5832.272f, 266.8245f, 2.670354f), 2 },
        { Location(4006.729f, 5821.15f, 266.9615f, 5.000666f), 1 },
        { Location(4007.123f, 5821.586f, 267.0208f, 1.544307f), 3 },
        { Location(4008.742f, 5831.805f, 267.5115f, 4.939476f), 1 },
        { Location(4017.789f, 5832.946f, 267.5005f, 4.570905f), 1 },
        { Location(4018.153f, 5833.46f, 267.4955f, 6.131096f), 2 },
    ];
    /// The intro's beats: each the time after the one before (CMaNGOS-tbc's, from sniffs).
    static immutable ushort[16] introDelays = [5000, 14_000, 2450, 12_000, 14_500, 6500, 4300, 2450, 6500, 2400, 2000,
        1100, 1300, 1200, 1200, 2600];
    enum ubyte[3] killsForBoss = [15, 15, 40], firstWave = [5, 15, 18];

    // own timers: the clock (each ten seconds), the intro's beats, the fights' spawns and sendings, the trading's end.
    enum Step : ubyte { intro, spawn, send, outro }
    Schedule!Step steps;
    BashirStage stage;
    ubyte introBeat, kills, towersDead;
    bool bossCalled;
    int sinceClock;
    uint startedMinute = uint.max; /// the minute of the day it last started (not twice in one)
    EntityRef tech, lieutenant;
    EntityRef[3] rangers;
    EntityRef[30] mobs;   /// the living creature at each spawn point
    uint waiting;         /// the spawn points whose creature has not yet been sent at the Aether-Tech (bits)
    EntityRef[20] others; /// the fights' other creatures: bosses, towers and their defenders, the vendors

    /// Always: it watches the clock.
    @property bool busy() const { return true; }

    void tick(ref WorldMapContext w, int ms)
    {
        steps.advance(ms, (Step step) { on(w, step); });
        sinceClock += ms;
        if (sinceClock < 10_000)
            return;
        sinceClock = 0;
        EntityRef[1] apprentice;
        if (w.creaturesNear(apprenticeAt, BashirNpc.apprentice, 30, apprentice[]))
            w.keepLoaded(apprentice[0], on: true); // (its outpost stays: the Skyguard's home while they are away)
        const minute = w.minuteOfDay;
        if (stage == BashirStage.idle && minute % 120 == 0 && minute != startedMinute)
            start(w, minute);
    }

    /// The raid begins (if the outpost is loaded: its apprentice there).
    void start(ref WorldMapContext w, uint minute)
    {
        EntityRef[1] found;
        if (stage != BashirStage.idle || !w.creaturesNear(apprenticeAt, BashirNpc.apprentice, 30, found[]))
            return;
        startedMinute = minute;
        tech = w.summon(BashirNpc.aetherTech, techAt);
        lieutenant = w.summon(BashirNpc.lieutenant, lieutenantAt);
        foreach (i, at; rangersAt)
        {
            rangers[i] = w.summon(BashirNpc.ranger, at);
            w.signal(rangers[i], bashirRangerPath, cast(int) i + 2); // its own path from the landing (2, 3, 4)
        }
        stage = BashirStage.gathering;
        introBeat = 0;
        steps.after(Step.intro, introDelays[0].msecs);
    }

    void on(ref WorldMapContext w, const ref Signal e)
    {
        switch (e.id)
        {
        case bashirStart: return start(w, uint.max);
        case bashirLanded: return clearForge(w);
        case bashirReady: return fight(w, BashirStage.wave1);
        case bashirVendorDone:
            if (stage == BashirStage.interlude1 || stage == BashirStage.interlude2)
                fight(w, cast(BashirStage)(stage + 1));
            else if (stage == BashirStage.interlude3)
            {
                stage = BashirStage.trading;
                steps.after(Step.outro, (4 * 60 + 40).seconds);
            }
            return;
        case bashirGone: return end(w, all: false);
        default: return;
        }
    }

    void on(ref WorldMapContext w, const ref CreatureDied e)
    {
        if (stage == BashirStage.idle || !e.summoned)
            return;
        switch (e.creature.entry)
        {
        case BashirNpc.aetherTech: return end(w, all: true); // the raid fails without him
        case BashirNpc.slave, BashirNpc.subprimal, BashirNpc.controller, BashirNpc.reckoner:
            foreach (i, mob; mobs)
                if (mob == e.creature)
                {
                    mobs[i] = EntityRef.init;
                    waiting &= ~(1u << i);
                    break;
                }
            if (bossCalled || !fighting)
                return;
            if (++kills >= killsForBoss[fightIndex])
                callBoss(w);
            else
                spawnOne(w);
            return;
        case BashirNpc.fleshFiend, BashirNpc.grandCollector: return won(w);
        case BashirNpc.disruptorTower:
            if (++towersDead == 3)
                won(w);
            return;
        default: return;
        }
    }

    void on(ref WorldMapContext w, Step step)
    {
        final switch (step)
        {
        case Step.intro: return introStep(w);
        case Step.spawn:
            spawnOne(w);
            steps.after(Step.spawn, 20.seconds);
            return;
        case Step.send:
            sendOne(w);
            steps.after(Step.send, stage == BashirStage.wave3 ? 5.seconds : 15.seconds);
            return;
        case Step.outro:
            w.say(tech, -1_015_054); // "Our studies are complete!  Well fought!  Headquarters will pour over ..."
            w.signal(tech, bashirOutro);
            return end(w, all: false);
        }
    }

    private @property bool fighting() const
    {
        return stage == BashirStage.wave1 || stage == BashirStage.wave2 || stage == BashirStage.wave3;
    }
    private @property ubyte fightIndex() const { return cast(ubyte)((stage - BashirStage.wave1) / 2); }

    /// The intro's beat `introBeat`: the lieutenant's speech, the mounting, the flight.
    private void introStep(ref WorldMapContext w)
    {
        switch (introBeat)
        {
        case 0: w.say(lieutenant, -1_015_039); break; // "Rangers, listen up! We stand ready to take the pain ..."
        case 1:
            w.moveTo(lieutenant, Location(2514.943f, 7329.165f, 375.3175f));
            w.say(lieutenant, -1_015_040); // "But don't underestimate our enemies. We are invading them. ..."
            break;
        case 2: w.setFacing(lieutenant, 2.80998f); break;
        case 3: w.say(lieutenant, -1_015_041); break; // "We are Skyguard!  This is what we are trained to do. ..."
        case 4: w.say(lieutenant, -1_015_042); break; // "Anyone have any questions?"
        case 5: w.say(rangers[2], -1_015_043, lieutenant); break; // "Look man, I only need to know one thing, ..."
        case 6:
            w.moveTo(lieutenant, lieutenantAt);
            w.say(lieutenant, -1_015_044); // "You are about to find out!"
            break;
        case 7: w.setFacing(lieutenant, lieutenantAt.orientation); break;
        case 8: w.say(lieutenant, -1_015_045); break; // "Skyguard Rangers, MOUNT UP!!"
        case 9: w.signal(lieutenant, bashirMount); break;
        case 10:
            w.signal(lieutenant, bashirFly);
            w.signal(tech, bashirMount);
            foreach (r; rangers)
                w.signal(r, bashirMount);
            break;
        case 11, 12, 13: w.signal(rangers[introBeat - 11], bashirFly); break;
        case 14: break;
        default: w.signal(tech, bashirFly); return; // the last: the Aether-Tech follows
        }
        ++introBeat;
        steps.after(Step.intro, introDelays[introBeat].msecs);
    }

    /// The raiders and spell-thieves about the crystalforge go as the lieutenant lands.
    private void clearForge(ref WorldMapContext w)
    {
        EntityRef[32] found;
        foreach (entry; [BashirNpc.raider, BashirNpc.spellThief])
            foreach (c; found[0 .. w.creaturesNear(crystalforge, entry, 60, found[])])
                w.despawn(c);
    }

    /// Fight `which` (a wave stage) begins: its first creatures, a new one each 20 seconds, one sent each few.
    private void fight(ref WorldMapContext w, BashirStage which)
    {
        if (stage != BashirStage.gathering && stage + 1 != which)
            return;
        stage = which;
        kills = 0;
        bossCalled = false;
        foreach (_; 0 .. firstWave[fightIndex])
            spawnOne(w);
        steps.after(Step.spawn, 20.seconds);
        steps.after(Step.send, 10.seconds);
    }

    /// A creature of the fight at a free spawn point of its phase or the one's before.
    private void spawnOne(ref WorldMapContext w)
    {
        const phase = fightIndex + 1;
        ubyte[30] free;
        ubyte n;
        foreach (ubyte i, p; points)
            if (!mobs[i] && (p.phase == phase || p.phase + 1 == phase))
                free[n++] = i;
        if (!n)
            return;
        const i = free[w.random(n)];
        uint entry = BashirNpc.slave;
        if (points[i].phase == 2)
            entry = BashirNpc.subprimal;
        else if (points[i].phase == 3)
            entry = w.random(2) ? BashirNpc.controller : BashirNpc.reckoner;
        mobs[i] = w.summon(entry, points[i].at);
        if (!mobs[i])
            return;
        waiting |= 1u << i;
        w.castSpell(mobs[i], points[i].phase == 3 ? spellEtherealTeleport : spellSpiritSpawnIn, mobs[i],
            triggered: false);
    }

    /// One waiting creature (in the second fight, a slave and a subprimal) goes at the Aether-Tech.
    private void sendOne(ref WorldMapContext w)
    {
        bool slaveSent, subprimalSent;
        foreach (_; 0 .. 2)
        {
            ubyte[30] ready;
            ubyte n;
            foreach (ubyte i, mob; mobs)
                if ((waiting & (1u << i)) && !(slaveSent && mob.entry == BashirNpc.slave)
                    && !(subprimalSent && mob.entry == BashirNpc.subprimal))
                    ready[n++] = i;
            if (!n)
                return;
            const i = ready[w.random(n)];
            waiting &= ~(1u << i);
            w.attack(mobs[i], tech);
            if (stage != BashirStage.wave2)
                return;
            slaveSent |= mobs[i].entry == BashirNpc.slave;
            subprimalSent |= mobs[i].entry == BashirNpc.subprimal;
        }
    }

    /// The fight's boss: the Flesh Fiend; three towers and their defenders; the Grand Collector.
    private void callBoss(ref WorldMapContext w)
    {
        bossCalled = true;
        steps.cancel(Step.spawn);
        if (stage == BashirStage.wave1)
            keep(w, w.summon(BashirNpc.fleshFiend, fiendAt), spellSpiritSpawnIn);
        else if (stage == BashirStage.wave3)
            keep(w, w.summon(BashirNpc.grandCollector, collectorAt), spellSpiritSpawnIn);
        else
        {
            towersDead = 0;
            foreach (at; defendersAt)
                keep(w, w.summon(BashirNpc.subprimal, at), spellSpiritSpawnIn);
            foreach (at; towersAt)
                keep(w, w.summon(BashirNpc.disruptorTower, at), spellSpiritSpawnIn);
        }
    }

    /// `c` is one of the fight's other creatures; it comes in with `spell`.
    private void keep(ref WorldMapContext w, EntityRef c, uint spell)
    {
        if (!c)
            return;
        if (spell)
            w.castSpell(c, spell, c, triggered: false);
        foreach (ref slot; others)
            if (!slot)
                return cast(void)(slot = c);
    }

    /// The fight is won: the Aether-Tech's words and flare, those not fighting gone, a vendor flies down.
    private void won(ref WorldMapContext w)
    {
        if (!fighting)
            return;
        steps.cancel(Step.spawn);
        steps.cancel(Step.send);
        static immutable int[3] words = [-1_015_046, -1_015_048, -1_015_052];
        // "A discovery!  I need aid with these measurements... I'll send a signal to my colleague!"
        // "The disruptor towers over charged the crystalforge, and uncovered more secrets!  Hold them! ..."
        // "At last!  The information we seek!  Gather quickly, skyguard.  We must soon return to headquarters ..."
        const i = fightIndex;
        w.say(tech, words[i]);
        foreach (j, mob; mobs)
            if (mob && !w.victimOf(mob))
            {
                w.despawn(mob);
                mobs[j] = EntityRef.init;
            }
        waiting = 0;
        stage = cast(BashirStage)(stage + 1);
        static immutable uint[3] vendors = [BashirNpc.assistant, BashirNpc.adept, BashirNpc.master];
        keep(w, w.summon(vendors[i], vendorsAt[i]), 0);
        w.signal(tech, bashirFlare);
    }

    /// The raid is over: everyone but the Aether-Tech goes (`all`: he too, the raid lost).
    private void end(ref WorldMapContext w, bool all)
    {
        steps.cancel(Step.intro);
        steps.cancel(Step.spawn);
        steps.cancel(Step.send);
        steps.cancel(Step.outro);
        foreach (c; mobs[] ~ others[] ~ rangers[] ~ [lieutenant])
            if (c)
                w.despawn(c);
        if (all)
            w.despawn(tech);
        mobs[] = EntityRef.init;
        others[] = EntityRef.init;
        rangers[] = EntityRef.init;
        lieutenant = EntityRef.init;
        if (all || stage == BashirStage.trading)
            tech = EntityRef.init;
        waiting = 0;
        stage = BashirStage.idle;
    }
}

// ---------------------------------------------------------------------------------------------------------------
// The Skyguard
// ---------------------------------------------------------------------------------------------------------------

/// Its ride: on its nether ray, flying (`on`), or down from it.
private void ride(ref CreatureContext me, bool on)
{
    me.mount(on ? mountNetherRay : 0);
    me.flying(on);
}

/// Stops where it is (a path walked to its end goes round again otherwise).
private void halt(ref CreatureContext me) { me.moveTo(me.location, 0); }

/// The Skyguard Aether-Tech: flies with the raid, lands and walks to the crystalforge, where the fights begin; sends
/// his flare as each is won; flies home at the end.
@creature("npc_skyguard_aether_tech")
struct SkyguardAetherTech
{
    void on(ref CreatureContext me, const ref Spawned e) { me.reactState(Reaction.passive); }

    void on(ref CreatureContext me, const ref Signal e)
    {
        switch (e.id)
        {
        case bashirMount: return ride(me, on: true);
        case bashirFly:
            me.unitFlags(UnitFlag.immuneToNpc);
            return me.walkPath(1, run: true);
        case bashirFlare: return cast(void) me.castSelf(41_293); // Ethereal Ring, Signal Flare Burst
        case bashirOutro: return me.walkPath(3, run: true);
        default: return;
        }
    }

    void on(ref CreatureContext me, const ref WaypointReached e)
    {
        if (e.path == 1 && e.point == 101) // landed
        {
            ride(me, on: false);
            me.unitFlags(UnitFlag.immuneToNpc, set: false);
            me.walkPath(2);
        }
        else if (e.path == 2 && e.point == 3) // at the crystalforge
        {
            halt(me);
            me.emoteState(emoteUseStandingNoSheathe);
            me.signalDungeon(bashirReady);
        }
        else if (e.path == 3 && e.point == 1)
        {
            me.emoteState(0);
            ride(me, on: true);
        }
        else if (e.path == 3 && e.point == 102)
        {
            me.signalDungeon(bashirGone);
            me.despawn();
        }
    }
}

/// A Skyguard Ranger (and their lieutenant): flies with the raid, lands, walks to its own place at the crystalforge,
/// and fights with Whirlwind.
private mixin template SkyguardFighter()
{
    static immutable Ability[] abilities = [
        { label: "whirlwind", spell: 38_618, aim: Aim.self, first: span(15_000, 30_000), every: span(15_000, 30_000) },
    ];
    Abilities!abilities casts;
    ubyte landingPath = 2; /// its path from the landing (a ranger's is told by the raid)

    void on(ref CreatureContext me, const ref Signal e)
    {
        switch (e.id)
        {
        case bashirRangerPath: landingPath = cast(ubyte) e.value; return;
        case bashirMount: return ride(me, on: true);
        case bashirFly:
            me.unitFlags(UnitFlag.immuneToNpc);
            return me.walkPath(1, run: true);
        default: return;
        }
    }

    void on(ref CreatureContext me, const ref WaypointReached e)
    {
        if (e.path == 1 && e.point == 101)
        {
            ride(me, on: false);
            me.unitFlags(UnitFlag.immuneToNpc, set: false);
            me.walkPath(landingPath);
            landed(me);
        }
        else if (e.path > 1 && e.point == 3)
            halt(me);
    }

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        static immutable int[7] lines = [-1_015_055, -1_015_056, -1_015_057, -1_015_058, -1_015_059, -1_015_060,
            -1_015_061]; // "LET'S ROCK!", "Heads up!", "Let's go!", "Who's next?", "Come on!", "Oh, you want some ..."
        if (me.random(4) == 0)
            me.say(lines[me.random(7)]);
    }
}

/// A Skyguard Ranger of the raid.
@creature("npc_skyguard_ranger")
struct SkyguardRanger
{
    mixin SkyguardFighter;
    private void landed(ref CreatureContext me) {}
}

/// The Skyguard Lieutenant: as a ranger; as he lands, the crystalforge's guardians go.
@creature("npc_skyguard_lieutenant")
struct SkyguardLieutenant
{
    mixin SkyguardFighter;
    private void landed(ref CreatureContext me) { me.signalDungeon(bashirLanded); }
}

/// An Aether-tech vendor: flies down on its ray after a fight won, lands, walks to its place, sets up and offers its
/// wares; 19 seconds on, the next fight.
@creature("npc_aether_tech_vendor")
struct AetherTechVendor
{
    // own timers: the next fight 19 seconds after it set up.
    enum Step : ubyte { next }
    Schedule!Step steps;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.reactState(Reaction.passive);
        ride(me, on: true);
        me.walkPath(1, run: true);
    }

    void on(ref CreatureContext me, const ref WaypointReached e)
    {
        if (e.path == 1 && e.point == 14)
        {
            ride(me, on: false);
            me.walkPath(2, run: true);
        }
        else if (e.path == 2 && e.point == 4)
            me.castSelf(41_457); // Ethereal Ring Visual, Lightning Start (DND)
        else if (e.path == 2 && e.point == 5)
        {
            halt(me);
            switch (me.entryOf(me.self))
            {
            case BashirNpc.assistant:
                // "This forge can make unstable concoctions... to study them, I need Apexis Shards!"
                me.say(-1_015_047);
                break;
            case BashirNpc.adept:
                me.say(-1_015_049); // "I am growing amazing crystals from these waters.  For catalysts, I must ..."
                break;
            default:
                me.say(-1_015_053); // "Its properties are amazing!  Provide me with Apexis crystals, and I'll form ..."
                break;
            }
            me.emoteState(emoteUseStanding);
            steps.after(Step.next, 19.seconds);
        }
    }

    void on(ref CreatureContext me, Step step) { me.signalDungeon(bashirVendorDone); }
}

// ---------------------------------------------------------------------------------------------------------------
// The Bash'ir's bosses
// ---------------------------------------------------------------------------------------------------------------

/// The Bash'ir Flesh Fiend: Thrash, Infectious Poison, Gaping Maw.
@creature("npc_bashir_flesh_fiend")
struct BashirFleshFiend
{
    static immutable Ability[] abilities = [
        // Infectious Poison
        { label: "poison", spell: 29_939, aim: Aim.self, first: span(15_000), every: span(15_000) },
        { label: "maw", spell: 29_935, aim: Aim.self, first: span(20_000), every: span(20_000) },    // Gaping Maw
    ];
    Abilities!abilities casts;

    private void thrash(ref CreatureContext me)
    {
        me.spellList(uint.max);
        if (!me.hasAura(me.self, 3417))
            me.castSelf(3417, triggered: true); // Thrash
    }
    void on(ref CreatureContext me, const ref Spawned e) { thrash(me); }
    void on(ref CreatureContext me, const ref Reset e) { thrash(me); }
}

/// A Disruptor Tower: teleports in with its cannon's look, and each 6 to 12 seconds sends a bolt at the Aether-Tech
/// (its bunny, summoned there, bursts back at the tower); its death's look.
@creature("npc_disruptor_tower")
struct DisruptorTower
{
    // own timers: its bolts (6 to 12 seconds, the first at 10), the bunny's burst a moment after its summoning.
    enum Step : ubyte { bolt, burst }
    Schedule!Step steps;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.combatMovement(on: false);
        me.melee(on: false);
        me.reactState(Reaction.passive);
        me.castSelf(spellEtherealTeleport, triggered: true);
        me.castSelf(40_858, triggered: true); // Ethereal Ring, Cannon Visual
        steps.after(Step.bolt, 10.seconds);
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.bolt:
            if (me.castSelf(40_750) == ActionResult.ok) // Ethereal Ring Cannon, The Bolt Bunny
                steps.after(Step.burst, 500.msecs);
            steps.after(Step.bolt, (6000 + me.random(6001)).msecs);
            break;
        case Step.burst:
            if (const bunny = me.creatureNearby(BashirNpc.boltBunny, 150))
                me.castAs(bunny, 40_801, me.self); // Ethereal Ring: The Bolt Burst
            break;
        }
    }

    void on(ref CreatureContext me, const ref Died e)
    {
        me.castSelf(40_952, triggered: true); // Ethereal Ring, Cannon Death Visual, start
    }
}

/// The Grand Collector: his words as he comes; three inquisitors 32 seconds apart sent at the Aether-Tech, then he
/// himself with his words; Resonant Feedback, Arcane Volley, his mirror images at half health.
@creature("npc_grand_collector")
struct GrandCollector
{
    static immutable Ability[] abilities = [
        // Resonant Feedback
        { label: "feedback", spell: 40_942, aim: Aim.self, first: span(15_000), every: span(15_000) },
        { label: "volley", spell: 40_937, aim: Aim.self, first: span(20_000), every: span(20_000) },   // Arcane Volley
    ];
    Abilities!abilities casts;
    // own timers: his three inquisitors, 32 seconds apart, then his own attack; each inquisitor sent a moment after.
    enum Step : ubyte { call, send }
    Schedule!Step steps;
    ubyte called;
    bool mirrored;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.spellList(uint.max);
        me.reactState(Reaction.passive);
        me.say(-1_015_050); // "They called me down from K'aresh to deal with this band of misfits?  Unbelievable! ..."
        steps.after(Step.call, 32.seconds);
    }

    void on(ref CreatureContext me, Step step)
    {
        const tech = me.creatureNearby(BashirNpc.aetherTech, 150);
        if (step == Step.send)
        {
            EntityRef[8] found;
            foreach (inquisitor; found[0 .. me.creaturesNearby(BashirNpc.inquisitor, 60, found[])])
                if (tech)
                {
                    me.castAs(inquisitor, spellEtherealTeleport, inquisitor);
                    me.attack(inquisitor, tech);
                }
            return;
        }
        if (called++ < 3)
        {
            me.castSelf(41_275); // Ethereal Ring, Summon Boss 3 Lieutenant
            steps.after(Step.send, 1.seconds);
            steps.after(Step.call, 32.seconds);
            return;
        }
        me.reactState(Reaction.aggressive);
        me.unitFlags(UnitFlag.immuneToPlayer | UnitFlag.uninteractible, set: false);
        me.say(-1_015_051); // "Enough!  I will take care of these fools myself!"
        if (tech)
            me.attack(tech);
    }

    void on(ref CreatureContext me, const ref Damaged e)
    {
        if (mirrored || !e.crossed(50))
            return;
        mirrored = true;
        me.castSelf(40_943, triggered: true); // Mirror Image
        me.castSelf(40_944, triggered: true); // Mirror Image
    }
}

unittest
{
    import dmangos.scripting.registry : ScriptKind, ScriptRuntime;
    import dmangos.content.testing : TestInstance;
    import dmangos.content.testhost : Driven, creatureRef;

    // The raid: begins on the even hour with the outpost loaded, its first fight once the Aether-Tech is at the forge.
    static struct Map
    {
        BashirRaid raid;
        void on(ref WorldMapContext w, const ref Signal e) { raid.on(w, e); }
        void on(ref WorldMapContext w, const ref CreatureDied e) { raid.on(w, e); }
    }
    auto host = new TestInstance;
    Map m;
    auto w = WorldMapContext(host);
    void raise(E)(E e) { m.on(w, e); }
    host.minute = 121;
    m.raid.tick(w, 10_000);
    assert(m.raid.stage == BashirStage.idle, "not at a minute past");
    host.near ~= creatureRef(BashirNpc.apprentice);
    host.minute = 120;
    m.raid.tick(w, 10_000);
    assert(m.raid.stage == BashirStage.gathering && host.times("summon 23242") == 3 && host.done("summon 23241"));
    assert(host.done("keep loaded 23473 true"), "the apprentice keeps the outpost loaded");
    foreach (_; 0 .. 120)
        m.raid.tick(w, 1000);
    assert(host.done("say 23430 -1015039") && host.done("say 23242 -1015043"), "the speech and the ranger's question");
    raise(Signal(m.raid.tech, bashirReady));
    assert(m.raid.stage == BashirStage.wave1 && host.times("summon 23246") == 5, "five slaves at first");
    // Fifteen slain: the Flesh Fiend.
    foreach (_; 0 .. 15)
        foreach (mob; m.raid.mobs)
            if (mob)
            {
                raise(CreatureDied(mob, EntityRef(7), summoned: true));
                break;
            }
    assert(host.done("summon 23249"), "the Flesh Fiend after fifteen");
    raise(CreatureDied(m.raid.others[0], EntityRef(7), summoned: true));
    assert(m.raid.stage == BashirStage.interlude1 && host.done("summon 23243"), "won: the assistant flies down");
    raise(CreatureDied(m.raid.tech, EntityRef(7), summoned: true));
    assert(m.raid.stage == BashirStage.idle, "the Aether-Tech dead, it is over");

    // The vendor lands, sets up, and 19 seconds on the next fight.
    auto vendor = Driven!(dmangos.content.bashirlanding).make("npc_aether_tech_vendor");
    vendor.raise(Spawned());
    vendor.raise(WaypointReached(1, 14));
    vendor.raise(WaypointReached(2, 4));
    vendor.raise(WaypointReached(2, 5));
    vendor.tick(19_000);
    assert(vendor.host.did("say -1015053") && vendor.host.did("cast 41457"), "its lightning and its words");
}
