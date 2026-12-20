/**
 * Objects, events, items and area triggers found all over the world (ScriptDevAI's `go_scripts`,
 * `item_scripts`, `areatrigger_scripts` and the zones' own): the city bells, the Darkmoon Faire's music,
 * the elemental rifts, the dragon heads raised over the cities, Thrall's stake, Azshara's lightning and
 * Maws' buoy, the Venture Co. wagon, the traps only some set off, the Wildhammer message, the Orb of
 * Draconic Energy, the Winter Wondervolt, the Hive'Ashi tower and the Stormwind recruiter; the music of Brewfest,
 * the Midsummer Fire Festival and Pirates' Day while they last, the bubbly fissures' air, the Ectoplasmic Distiller's,
 * and the Containment Coffer catching a Rift Spawn.
 *
 * Facts for the music, the fissures, the distiller and the coffer from CMaNGOS-tbc's `go_scripts.cpp` (the tracks,
 * their lengths, the five and two seconds), the client's Holidays.dbc (341 the Fire Festival, 372 Brewfest, 398
 * Pirates' Day) and Spell.dbc (17775 Air Bubbles; 27420 Ectoplasmic Distiller; 9010 the filled coffer, 9032 the Rift
 * Spawn's stun). Done otherwise: the coffer has
 * the stunned Rift Spawn fill it (9010) at once, not by the button's trap and its Attract Rift Spawn (9012, a script
 * effect this engine has not).
 */
module dmangos.content.worldobjects;

import dmangos.scripting;
import dmangos.rules : rules;

// ---------------------------------------------------------------------------
// Game objects
// ---------------------------------------------------------------------------

/**
 * A city's bell: on the hour it tolls the hour (one to twelve strokes, three seconds apart), with the
 * sound of its people, heard by those near it.
 */
@gameObject("go_bells")
struct Bells
{
    enum : uint { hordeBell = 175_885, allianceBell = 176_573 }
    enum : uint { tollTribal = 6595, tollHorde = 6675, tollAlliance = 6594, tollNightElf = 6674, tollDwarfGnome = 7234 }
    enum : uint { areaTarrenMill = 272, areaIronforge1 = 809, areaBrill = 2118, areaUndercity = 1497,
        areaIronforge2 = 1537, areaDarnassus = 1657 }

    enum Step : ubyte { watch, toll }
    Schedule!Step steps;
    ubyte lastHour = ubyte.max; /// the hour it last tolled (or came into the world in)
    ubyte tollsLeft;

    void on(ref GameObjectContext it, const ref Spawned e)
    {
        lastHour = cast(ubyte)(it.minuteOfDay / 60);
        steps.every(Step.watch, 30.seconds);
    }

    void on(ref GameObjectContext it, Step step)
    {
        final switch (step)
        {
        case Step.watch:
            const hour = cast(ubyte)(it.minuteOfDay / 60);
            if (hour == lastHour)
                return;
            lastHour = hour;
            tollsLeft = cast(ubyte)(hour % 12 == 0 ? 12 : hour % 12);
            goto case Step.toll;
        case Step.toll:
            if (tollsLeft == 0)
                return;
            it.playSound(soundOf(it.self.entry, it.areaId));
            if (--tollsLeft)
                steps.after(Step.toll, 3.seconds);
            break;
        }
    }

    /// The toll of a bell of `entry` standing in `area`.
    static uint soundOf(uint entry, uint area) pure nothrow @nogc @safe
    {
        if (entry == hordeBell)
            return area == areaUndercity || area == areaBrill || area == areaTarrenMill ? tollTribal : tollHorde;
        if (area == areaIronforge1 || area == areaIronforge2)
            return tollDwarfGnome;
        return area == areaDarnassus ? tollNightElf : tollAlliance;
    }
}

/// New Year's hourly fireworks in Booty Bay, Stormwind and Thunder Bluff. The show and its midnight encore
/// use the same local clock as the event. The launch pace, colors and finale follow VMaNGOS's Cheer Speaker.
@gameObject("go_new_year_cheer_speaker")
struct NewYearCheerSpeaker
{
    enum uint newYear = 6, showSeconds = 600, finaleAt = 630;
    static immutable uint[] large = [180_707, 180_708, 180_722, 180_723, 180_725, 180_726,
        180_729, 180_731, 180_733, 180_737, 180_739, 180_741];
    static immutable uint[] small = [180_703, 180_704, 180_720, 180_721, 180_724, 180_727,
        180_728, 180_730, 180_736, 180_738, 180_740];

    enum Step : ubyte { launch }
    Schedule!Step steps;
    uint hour = uint.max, next;
    bool showing, finale;

    void on(ref GameObjectContext it, const ref Spawned e)
    {
        steps.every(Step.launch, 1.seconds);
    }

    void on(ref GameObjectContext it, Step step)
    {
        if (!it.gameEventActive(newYear))
            return;
        const day = it.secondOfDay, elapsed = day % 3600;
        if (hour != day / 3600)
        {
            hour = day / 3600;
            next = 0;
            showing = false;
            finale = false;
            if (elapsed < 10)
                cheer(it);
        }
        if (elapsed < showSeconds && elapsed >= next)
        {
            showing = true;
            firework(it, big: it.random(cast(uint)(large.length + small.length)) < large.length);
            next = elapsed + 1 + it.random(2);
        }
        else if (elapsed >= showSeconds && showing)
        {
            showing = false;
            cheer(it);
        }
        if (!finale && hour == 0 && elapsed >= finaleAt && elapsed < finaleAt + 3)
        {
            finale = true;
            cheer(it);
            foreach (_; 0 .. 10)
                firework(it, big: true);
        }
    }

    private static void cheer(ref GameObjectContext it) { it.playSound(8571 + it.random(4)); }

    private static void firework(ref GameObjectContext it, bool big)
    {
        const colors = big ? large : small;
        auto at = it.location;
        at.x += cast(int) it.random(39) - 19;
        at.y += cast(int) it.random(39) - 19;
        at.z += 27 + it.random(13);
        it.summonObject(colors[it.random(cast(uint) colors.length)], at, 2);
    }
}

/// The Darkmoon Faire's music, played again every five seconds.
@gameObject("go_darkmoon_faire_music")
struct DarkmoonFaireMusic
{
    enum uint musicDarkmoonFaire = 8440;

    enum Step : ubyte { play }
    Schedule!Step steps;

    void on(ref GameObjectContext it, const ref Spawned e)
    {
        steps.every(Step.play, 5.seconds);
    }

    void on(ref GameObjectContext it, Step step)
    {
        it.playSound(musicDarkmoonFaire, true);
    }
}

/**
 * Brewfest's music by its camps: a dwarf's tune at the Alliance's (Ironforge's, Stormwind's, the Exodar's,
 * Darnassus's), a goblin's at the Horde's (Orgrimmar's, the Undercity's, Thunder Bluff's, Silvermoon's), each
 * player's side's at Shattrath's; one of three each, played again every five seconds till it ends, while Brewfest
 * lasts.
 */
@gameObject("go_brewfest_music")
struct BrewfestMusic
{
    enum uint brewfest = 372;
    static immutable uint[3] dwarfTunes = [11_810, 11_812, 11_813], goblinTunes = [11_811, 11_814, 11_815];
    static immutable uint[3] dwarfLength = [95, 155, 23], goblinLength = [68, 93, 28]; // seconds

    // own timers: the tune again every five seconds, another when it is over.
    enum Step : ubyte { play }
    Schedule!Step steps;
    ubyte tune;
    uint left; /// seconds of the tune left

    void on(ref GameObjectContext it, const ref Spawned e) { steps.every(Step.play, 5.seconds); }

    void on(ref GameObjectContext it, Step step)
    {
        if (!it.holidayActive(brewfest))
            return;
        const side = sideOf(it.areaId);
        if (left <= 5)
        {
            tune = cast(ubyte) it.random(3);
            left = side == 2 ? goblinLength[tune] : dwarfLength[tune];
        }
        else
            left -= 5;
        if (side == 1)
            it.playSound(dwarfTunes[tune], music: true);
        else if (side == 2)
            it.playSound(goblinTunes[tune], music: true);
        else
            it.playMusicBySide(dwarfTunes[tune], goblinTunes[tune]);
    }

    /// The side of a camp in `area`: 1 the Alliance's, 2 the Horde's, 0 neither's (Shattrath).
    static ubyte sideOf(uint area) pure nothrow @nogc @safe
    {
        switch (area)
        {
        case 1, 809, 12, 3557, 1657: return 1; // Dun Morogh, Ironforge, Elwynn Forest, the Exodar, Darnassus
        case 14, 1296, 1497, 1638, 3430: return 2; // Durotar, Orgrimmar, the Undercity, Thunder Bluff, Eversong
        default: return 0;
        }
    }
}

/// The Midsummer Fire Festival's music: each player's side's, played again every five seconds while it lasts.
@gameObject("go_midsummer_music")
struct MidsummerMusic
{
    enum uint fireFestival = 341, allianceTune = 12_319, hordeTune = 12_325;

    enum Step : ubyte { play }
    Schedule!Step steps;

    void on(ref GameObjectContext it, const ref Spawned e) { steps.every(Step.play, 5.seconds); }

    void on(ref GameObjectContext it, Step step)
    {
        if (it.holidayActive(fireFestival))
            it.playMusicBySide(allianceTune, hordeTune);
    }
}

/// Pirates' Day's music, played again every five seconds while it lasts.
@gameObject("go_pirate_day_music")
struct PirateDayMusic
{
    enum uint piratesDay = 398, tune = 12_845;

    enum Step : ubyte { play }
    Schedule!Step steps;

    void on(ref GameObjectContext it, const ref Spawned e) { steps.every(Step.play, 5.seconds); }

    void on(ref GameObjectContext it, Step step)
    {
        if (it.holidayActive(piratesDay))
            it.playSound(tune, music: true);
    }
}

/// A bubbly fissure under the water: every two seconds, Air Bubbles for those within ten yards of it.
@gameObject("go_bubbly_fissure")
struct BubblyFissure
{
    enum uint airBubbles = 17_775;

    enum Step : ubyte { bubble }
    Schedule!Step steps;

    void on(ref GameObjectContext it, const ref Spawned e) { steps.every(Step.bubble, 2.seconds); }

    void on(ref GameObjectContext it, Step step) { it.auraAround(airBubbles); }
}

/// An Ectoplasmic Distiller set down by a player: every two seconds, its aura (the gathering of ectoplasm from
/// incorporeal undead) on those within its reach.
@gameObject("go_ectoplasmic_distiller_trap")
struct EctoplasmicDistiller
{
    enum uint distiller = 27_420;

    enum Step : ubyte { distil }
    Schedule!Step steps;

    void on(ref GameObjectContext it, const ref Spawned e) { steps.every(Step.distil, 2.seconds); }

    void on(ref GameObjectContext it, Step step) { it.auraAround(distiller); }
}

/**
 * A Containment Coffer set down by a player ("Create Containment Coffer"): two seconds after, a Rift Spawn stunned
 * within five yards of it is caught, and fills it (Create Filled Containment Coffer).
 */
@gameObject("go_containment_coffer")
struct ContainmentCoffer
{
    enum uint riftSpawn = 6492, selfStun = 9032, fillCoffer = 9010;

    enum Step : ubyte { catchSpawn }
    Schedule!Step steps;

    void on(ref GameObjectContext it, const ref Spawned e) { steps.after(Step.catchSpawn, 2.seconds); }

    void on(ref GameObjectContext it, Step step)
    {
        EntityRef[4] near;
        foreach (spawn; near[0 .. it.creaturesNearby(riftSpawn, 5, near[])])
            if (it.hasAura(spawn, selfStun))
                return cast(void) it.castSpell(spawn, fillCoffer, spawn, triggered: false);
    }
}

/// A Classic invasion rift reinforces its elemental wave. Later clients use fixed-rate rifts.
@gameObject("go_elemental_rift")
struct ElementalRift
{
    enum Step : ubyte { spawn }
    Schedule!Step steps;

    /// The invader of each rift.
    static uint invaderOf(uint rift) pure nothrow @nogc @safe
    {
        switch (rift)
        {
        case 179_664: return 14_462; // earth: Thundering Invader
        case 179_665: return 14_458; // water: Watery Invader
        case 179_666: return 14_460; // fire: Blazing Invader
        case 179_667: return 14_455; // air: Whirling Invader
        default: return 0;
        }
    }

    void on(ref GameObjectContext it, const ref Spawned e)
    {
        static if (rules.elementalInvasionStages)
            steps.every(Step.spawn, 500.msecs, 70.seconds);
        else
            steps.every(Step.spawn, (it.random(30_001)).msecs, 30.seconds);
    }

    void on(ref GameObjectContext it, Step step)
    {
        const invader = invaderOf(it.self.entry);
        if (!invader)
            return;
        static if (!rules.elementalInvasionStages)
        {
            EntityRef[3] near;
            if (it.creaturesNearby(invader, 35, near[]) < near.length)
                summon(it, invader, 0);
        }
        else
        {
            import std.algorithm.comparison : min;

            const stage = it.gameEventStage;
            if (!stage)
                return;
            EntityRef[6] near;
            const cap = min(2 + cast(size_t) stage, near.length);
            const living = it.summonsNearby(invader, 65, near[0 .. cap]);
            foreach (_; living .. cap)
                summon(it, invader, 3_600_000);
        }
    }

    private void summon(ref GameObjectContext it, uint invader, uint lifetime)
    {
        // A random point within 25 yards (`GetRandomPoint`).
        import std.math : cos, sin, PI;

        auto at = it.location;
        const angle = it.random(360) * PI / 180, distance = it.random(26);
        at.x += distance * cos(angle);
        at.y += distance * sin(angle);
        it.summon(invader, at, lifetime);
    }
}

/// The severed head of Onyxia or Nefarian raised over a city: the city's leader near it cries the
/// Rallying Cry of the Dragonslayer.
@gameObject("go_dragon_head")
struct DragonHead
{
    enum uint spellRallyingCry = 22_888;

    void on(ref GameObjectContext it, const ref Spawned e)
    {
        uint leader;
        switch (it.self.entry)
        {
        case 179_556: leader = 14_392; break; // Onyxia, Horde: Overlord Runthak
        case 179_558: leader = 14_394; break; // Onyxia, Alliance: Major Mattingly
        case 179_881: leader = 14_720; break; // Nefarian, Horde: High Overlord Saurfang
        case 179_882: leader = 14_721; break; // Nefarian, Alliance: Field Marshal Afrasiabi
        default: return;
        }
        if (const caster = it.creatureNearby(leader, 30))
            it.castSpell(caster, spellRallyingCry, caster);
    }
}

/// The Unadorned Stake in Orgrimmar: the head put on it, Thrall gives the Warchief's Blessing.
@gameObject("go_unadorned_spike")
struct UnadornedSpike
{
    enum : uint { npcThrall = 4949, spellWarchiefsBlessing = 16_609 }

    void on(ref GameObjectContext it, const ref ObjectUsed e)
    {
        if (const thrall = it.creatureNearby(npcThrall, 30))
            it.castSpell(thrall, spellWarchiefsBlessing, thrall);
    }
}

/// Azshara's Theatric Lightning: it flashes every two to five seconds.
@gameObject("go_lightning")
struct Lightning
{
    enum Step : ubyte { flash }
    Schedule!Step steps;

    void on(ref GameObjectContext it, const ref Spawned e)
    {
        steps.after(Step.flash, (2000 + 1000 * it.random(4)).msecs);
    }

    void on(ref GameObjectContext it, Step step)
    {
        it.customAnim();
        steps.after(Step.flash, (2000 + 1000 * it.random(4)).msecs);
    }
}

/**
 * The Venture Co. wagon of Covert Ops: when its trap goes off, the Venture Co. near come running to it,
 * and three quarters of a minute later go back to their work.
 */
@gameObject("go_covert_ops")
struct CovertOps
{
    // deforester, logger, digger, overlord, operator
    private static immutable uint[5] ventureCo = [3991, 3989, 3999, 4004, 3988];

    enum Step : ubyte { call, sendBack }
    Schedule!Step steps;
    EntityRef[24] called;
    ubyte calledCount;

    void on(ref GameObjectContext it, const ref TrapSprung e)
    {
        if (steps.busy)
            return;
        calledCount = 0;
        foreach (entry; ventureCo)
            calledCount += it.creaturesNearby(entry, 100, called[calledCount .. $]);
        steps.after(Step.call, 2.seconds);
    }

    void on(ref GameObjectContext it, Step step)
    {
        import std.math : cos, sin, PI;

        final switch (step)
        {
        case Step.call:
            // Around the wagon, ten yards off it.
            const wagon = it.location;
            foreach (i, who; called[0 .. calledCount])
            {
                const angle = 2 * PI * i / calledCount;
                it.moveCreature(who, Location(wagon.x + 10 * cos(angle), wagon.y + 10 * sin(angle), wagon.z), 1);
            }
            steps.after(Step.sendBack, 45.seconds);
            break;
        case Step.sendBack:
            foreach (who; called[0 .. calledCount])
                it.sendHome(who);
            calledCount = 0;
            break;
        }
    }
}

/// A trap that goes off only for those carrying `item` (`pTrapSearching`): the others pass.
private void onlyFor(ref GameObjectContext it, const ref TrapSprung e, uint item)
{
    if (!e.unit.isPlayer || !it.hasItem(e.unit, item))
        it.consume();
}

/// The Booty Bay transpolyporter: it carries only those with a Goblin Transponder.
@gameObject("go_transpolyporter_bb")
struct TranspolyporterBootyBay
{
    void on(ref GameObjectContext it, const ref TrapSprung e) { onlyFor(it, e, 9173); }
}

/// The Rune of the Defiler: it takes only those with a Ward of the Defiler.
@gameObject("go_rune_of_the_defiler")
struct RuneOfTheDefiler
{
    void on(ref GameObjectContext it, const ref TrapSprung e) { onlyFor(it, e, 10_757); }
}

// ---------------------------------------------------------------------------
// Scripted events
// ---------------------------------------------------------------------------

/// The Arcanite Buoy of Azshara: Maws comes up out of the sea (once), and the lightning flashes.
@scriptedEvent("event_arcanite_buoy")
struct ArcaniteBuoy
{
    enum : uint { npcMaws = 15_571, goTheatricLightning = 183_356 }
    private enum Location mawsSpawn = Location(3561.73f, -6647.2f, -7.5f, 1.6f);

    void on(ref EventContext e, const ref EventStarted ev)
    {
        Location at;
        if (!ev.source.isPlayer || !e.locationOf(ev.source, at))
            return;
        e.consume();
        if (e.creatureNear(npcMaws, at, 200))
            return; // not twice
        if (e.summon(npcMaws, mawsSpawn))
            e.respawnObjectsNear(goTheatricLightning, at, 20, 9);
    }
}

/// The Wildhammer message read: its reader is flagged for PvP.
@scriptedEvent("event_wildhammer_message")
struct WildhammerMessage
{
    void on(ref EventContext e, const ref EventStarted ev)
    {
        e.consume();
        if (ev.source.isPlayer)
            e.flagForPvP(ev.source);
    }
}

// ---------------------------------------------------------------------------
// Items
// ---------------------------------------------------------------------------

/// The Orb of Draconic Energy: it takes Emberstrife's soul only when he is near death and not yet taken.
@item("item_orb_of_draconic_energy")
struct OrbOfDraconicEnergy
{
    enum : uint { spellDominionSoul = 16_053, npcEmberstrife = 10_321 }

    void on(ref ItemContext it, const ref ItemUsed e)
    {
        Location at;
        if (!it.locationOf(e.player, at))
            return;
        const emberstrife = it.creatureNear(npcEmberstrife, at, 20);
        if (!emberstrife)
            return; // the spell finds no target by itself
        if (it.hasAura(emberstrife, spellDominionSoul) || it.healthPercentOf(emberstrife) > 10)
            it.consume();
    }
}

// ---------------------------------------------------------------------------
// Area triggers
// ---------------------------------------------------------------------------

/// The PX-238 Winter Wondervolt: one not yet changed by it walking in is changed.
@areaTrigger("at_wondervolt")
struct Wondervolt
{
    enum uint spellWondervoltTrap = 26_275;
    static immutable uint[4] transformations = [26_272, 26_157, 26_273, 26_274];

    void on(ref AreaTriggerContext at, const ref TriggerEntered e)
    {
        foreach (spell; transformations)
            if (at.hasAura(e.player, spell))
                return;
        at.castSpell(e.player, spellWondervoltTrap, e.player);
        at.consume();
    }
}

/// The Wondervolt's trap (cast at who walks in): it changes into one of its four shapes.
@spell("spell_wondervolt_trap")
struct WondervoltTrap
{
    void on(ref SpellContext it, const ref EffectHit e)
    {
        if (e.effect == 0 && e.target)
            it.castSpell(e.target, Wondervolt.transformations[it.random(4)], e.target);
    }
}

/// The top of the Hive'Ashi tower in Silithus (Hive in the Tower): three drones come, for five minutes.
@areaTrigger("at_hive_tower")
struct HiveTower
{
    enum uint npcHiveAshiDrone = 13_136;
    private static immutable Location[3] droneSpawns = [Location(-7185.94f, 443.29f, 26.59f, 4.8458f),
        Location(-7180.59f, 441.33f, 26.68f, 4.1798f), Location(-7176.63f, 437.42f, 26.84f, 3.9348f)];

    void on(ref AreaTriggerContext at, const ref TriggerEntered e)
    {
        // The drones of the last call still there: not again before their five minutes are over.
        foreach (spawn; droneSpawns)
            if (at.creatureNear(npcHiveAshiDrone, spawn, 8))
                return;
        foreach (spawn; droneSpawns)
            at.summon(npcHiveAshiDrone, spawn, 5 * 60_000);
        at.consume();
    }
}

/// Stormwind's recruiter, Justine Demalier, calls to an Alliance player who has not done The First and the Last.
@areaTrigger("at_stormwind_recruiter")
struct StormwindRecruiter
{
    enum : uint { npcJustineDemalier = 12_481, questFirstAndLast = 6182, aiEventCustomA = 5 }

    void on(ref AreaTriggerContext at, const ref TriggerEntered e)
    {
        if (at.questStatus(e.player, questFirstAndLast) == QuestProgress.rewarded)
            return;
        if (const justine = at.creatureNear(npcJustineDemalier, e.at, 20))
            at.aiEvent(justine, aiEventCustomA, e.player);
    }
}

unittest
{
    import dmangos.content.testing;

    alias self = dmangos.content.worldobjects;

    // A bell tolls three at three o'clock, three seconds apart.
    assert(Bells.soundOf(Bells.hordeBell, Bells.areaUndercity) == Bells.tollTribal);
    assert(Bells.soundOf(Bells.allianceBell, Bells.areaDarnassus) == Bells.tollNightElf);
    auto bell = DrivenObject!self("go_bells", Bells.allianceBell);
    bell.host.minute = 2 * 60 + 59;
    bell.raise(Spawned());
    bell.run(30_000);
    assert(!bell.host.did("sound 6594"));
    bell.host.minute = 3 * 60;
    bell.run(36_000);
    size_t tolls;
    foreach (d; bell.host.log)
        tolls += d == "sound 6594";
    assert(tolls == 3);

    // The wagon calls the Venture Co. and sends them back.
    auto wagon = DrivenObject!self("go_covert_ops", 19_590);
    wagon.host.nearby[3989] = creatureRef(3989);
    wagon.raise(TrapSprung(hero));
    wagon.run(2000);
    assert(wagon.host.did("move 3989"));
    wagon.run(45_000);
    assert(wagon.host.did("home 3989") && !wagon.busy);

    // The transpolyporter carries only those with a transponder.
    auto porter = DrivenObject!self("go_transpolyporter_bb", 142_172);
    assert(porter.raise(TrapSprung(hero)));
    porter.host.items[9173] = true;
    assert(!porter.raise(TrapSprung(hero)));

    // Brewfest's music only while it lasts; at Shattrath each side's.
    auto brew = DrivenObject!self("go_brewfest_music", 186_221);
    brew.host.area = 3703;
    brew.raise(Spawned());
    brew.run(5000);
    assert(!brew.host.did("music 11810 11811"));
    brew.host.holidays[BrewfestMusic.brewfest] = true;
    brew.run(5000);
    assert(brew.host.did("music 11810 11811"));
    assert(BrewfestMusic.sideOf(809) == 1 && BrewfestMusic.sideOf(14) == 2);

    // A fissure's bubbles every two seconds.
    auto fissure = DrivenObject!self("go_bubbly_fissure", 177_524);
    fissure.raise(Spawned());
    fissure.run(2000);
    assert(fissure.host.did("aura around 17775"));
    auto distiller = DrivenObject!self("go_ectoplasmic_distiller_trap", 181_054);
    distiller.raise(Spawned());
    distiller.run(2000);
    assert(distiller.host.did("aura around 27420"));

    // A rift sends an invader while fewer than three are near.
    auto rift = DrivenObject!self("go_elemental_rift", 179_666);
    rift.raise(Spawned());
    rift.run(30_000);
    assert(rift.host.did("summon 14460"));
}
