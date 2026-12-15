/**
 * The Sun's Reach reclamation (2.4.3): the Shattered Sun Offensive's realm-wide advance across the Isle of Quel'Danas.
 *
 * Its daily quests are counted as they are turned in, once for the whole realm (`npc_suns_reach_reclamation`, the
 * island's and Shattrath's quest givers, hands each on):
 *
 * $(OL
 *   $(LI the staging area: "Erratic Behavior" and "The Sanctum Wards" take the Sun's Reach Sanctum;)
 *   $(LI the Sanctum: "The Battle for the Sun's Reach Armory" and "Distraction at the Dead Scar" take the Armory;)
 *   $(LI the Armory: "Intercept the Reinforcements" and "Taking the Harbor" take the Harbor;)
 *   $(LI the Harbor: the island is held.)
 * )
 *
 * A phase moves on when its two quests together reach twice the goal (`suns_reach_goal`, turn-ins per quest). Beside
 * the phases four works are built, each by its own quest's goal, from the phase it opens in: the Sunwell portal in
 * Shattrath ("Intercepting the Mana Cells", from the Sanctum), the Armory's anvil and forge ("Making Ready", from the
 * Armory), the Harbor's alchemy lab ("Discovering Your Roots") and the monument to the fallen ("A Charitable
 * Donation"; "A Magnanimous Benefactor", a thousand gold, counts as a hundred of its ten-gold gifts), both from the
 * Harbor. All four built bring Kiru's wares.
 *
 * Each step is a server-side game event of the world DB (301 to 315), which brings its quests, creatures and objects:
 * 301 the staging area; 302 the Sanctum alone and 303 from the Sanctum on; 306 the Armory alone and 307 from the
 * Armory on; 310 the Harbor; 304/305 the portal unbuilt/built, 308/309 the anvil, 313/314 the alchemy lab, 311/312 the
 * monument; 315 Kiru. The progress is shown in world states (the Sanctum's 3244, the Armory's 3233, the Harbor's 3238,
 * the portal's 3269, the anvil's 3228, the lab's 3223, the monument's 3275, in percent) to the players on the island,
 * in its two dungeons and in Shattrath: the quest givers' words read them ("We are $3233w percent done with our goal").
 *
 * The state lives in one place in a cluster, as the Ahn'Qiraj war effort's (docs/SERVICES.md): the service
 * (`SunsReachHost`) counts, moves the phases on, saves to the characters database (`world_state`, row 20, CMaNGOS's
 * `SAVE_ID_QUEL_DANAS`: "phase built counters...", in this module's order) and tells every node; each node
 * (`SunsReachFollower`, its calendar's) follows what it heard: the game events and its players' world states.
 *
 * Sources: the world DB (the events, their quests and spawns, the givers' gossip and its world states); 2.4.3's
 * WorldStateUI.dbc has no frame for the island, so the states are only read by the gossip. What advances what is
 * CMaNGOS-tbc's `WorldState` (`AddSunsReachProgress`) in outline; the goal is an estimate (Blizzard's numbers were
 * never published), a setting. Not done: the island's music (world state 3426) and the Sunwell Plateau's gates
 * (events 316 to 319, opened by hand on the patch's schedule, not by turn-ins).
 */
module dmangos.world.events.sunsreach;

import std.typecons : Yes;

import core.time : Duration, seconds;
import dmangos.cluster.services : Call, Service, ServiceHost, ServiceKind;
import dmangos.protocol.worldstate : updateWorldState;

/// The reclamation's phases.
enum SunsReachPhase : ubyte
{
    stagingArea,
    sanctum,
    armory,
    harbor,
}

/// The turn-ins counted, in the order of the saved counters.
enum SunsReachCounter : ubyte
{
    erraticBehavior,          /// 11524, the staging area
    sanctumWards,             /// 11496, the staging area
    battleForArmory,          /// 11538, the Sanctum
    distractionAtDeadScar,    /// 11532, the Sanctum
    interceptReinforcements,  /// 11542, the Armory
    takingHarbor,             /// 11539, the Armory
    interceptingManaCells,    /// 11513, the portal
    makingReady,              /// 11535, the anvil
    discoveringYourRoots,     /// 11520, the alchemy lab
    charitableDonation,       /// 11545 (and 11549, a hundred), the monument
}

/// How many counters there are.
enum counterCount = SunsReachCounter.max + 1;

/// The works built beside the phases (a bit each in `SunsReach.built`, CMaNGOS's sub-phase mask).
enum SunsReachWork : ubyte
{
    portal,
    anvil,
    alchemyLab,
    monument,
}

/// A phase's two counters (none for the Harbor), the world state of its progress, its game events.
struct PhaseInfo
{
    SunsReachCounter[] counters;
    uint worldState;
    ushort[] events;
}

/// By `SunsReachPhase`.
immutable PhaseInfo[4] phases = [
    PhaseInfo([SunsReachCounter.erraticBehavior, SunsReachCounter.sanctumWards], 3244, [301]),
    PhaseInfo([SunsReachCounter.battleForArmory, SunsReachCounter.distractionAtDeadScar], 3233, [302, 303]),
    PhaseInfo([SunsReachCounter.interceptReinforcements, SunsReachCounter.takingHarbor], 3238, [303, 306, 307]),
    PhaseInfo(null, 0, [303, 307, 310]),
];

/// A work's counter, the phase it opens in, the world state of its progress, its events unbuilt and built.
struct WorkInfo
{
    SunsReachCounter counter;
    SunsReachPhase opens;
    uint worldState;
    ushort unbuilt, done;
}

/// By `SunsReachWork`.
immutable WorkInfo[4] works = [
    WorkInfo(SunsReachCounter.interceptingManaCells, SunsReachPhase.sanctum, 3269, 304, 305),
    WorkInfo(SunsReachCounter.makingReady, SunsReachPhase.armory, 3228, 308, 309),
    WorkInfo(SunsReachCounter.discoveringYourRoots, SunsReachPhase.harbor, 3223, 313, 314),
    WorkInfo(SunsReachCounter.charitableDonation, SunsReachPhase.harbor, 3275, 311, 312),
];

/// Kiru's event: every work built.
enum ushort kiruEvent = 315;

/// Every event the reclamation starts and stops.
enum ushort firstEvent = 301, lastEvent = 315;

/// The zones shown the progress: the Isle of Quel'Danas, Magisters' Terrace, the Sunwell Plateau, Shattrath.
immutable uint[4] shownZones = [4080, 4131, 4075, 3703];

/// The save row's id in `world_state` (CMaNGOS's `SAVE_ID_QUEL_DANAS`).
enum uint sunsReachSaveId = 20;

/// The reclamation's state: what the service keeps, saves and tells, and every node follows.
struct SunsReach
{
    SunsReachPhase phase;
    ubyte built;                       /// the works built, a bit each (`SunsReachWork`)
    uint[counterCount] counters;       /// turned in, by `SunsReachCounter`
    uint goal = 1;                     /// turn-ins per quest (the setting; not saved)

    /// Whether `work` is built.
    bool isBuilt(SunsReachWork work) const pure nothrow @nogc @safe
    {
        return (built & (1 << work)) != 0;
    }

    /// Phase `p`'s progress, in percent: 100 once passed, 0 before it.
    uint percent(SunsReachPhase p) const pure nothrow @nogc @safe
    {
        if (phase != p || phases[p].counters.length == 0)
            return phase > p ? 100 : 0;
        ulong sum;
        foreach (c; phases[p].counters)
            sum += counters[c];
        return share(sum, 2UL * goal);
    }

    /// `work`'s progress, in percent: 100 once built.
    uint percent(SunsReachWork work) const pure nothrow @nogc @safe
    {
        return isBuilt(work) ? 100 : share(counters[works[work].counter], goal);
    }

    private static uint share(ulong count, ulong of) pure nothrow @nogc @safe
    {
        const p = of ? count * 100 / of : 100;
        return cast(uint)(p > 100 ? 100 : p);
    }

    /// The game events the state has on: its phase's, each opened work's (built or not), Kiru's with all four.
    ushort[] events() const pure @safe
    {
        ushort[] on = phases[phase].events.dup;
        foreach (w, ref info; works)
            if (phase >= info.opens)
                on ~= isBuilt(cast(SunsReachWork) w) ? info.done : info.unbuilt;
        if (built == (1 << works.length) - 1)
            on ~= kiruEvent;
        return on;
    }

    /// The world states a player in `zone` sees: every phase's and work's percent in the shown zones; else none.
    uint[2][] worldStates(uint zone) const pure @safe
    {
        import std.algorithm.searching : canFind;

        uint[2][] states;
        if (!shownZones[].canFind(zone))
            return states;
        foreach (p; [SunsReachPhase.stagingArea, SunsReachPhase.sanctum, SunsReachPhase.armory])
            states ~= [phases[p].worldState, percent(p)];
        foreach (w, ref info; works)
            states ~= [info.worldState, percent(cast(SunsReachWork) w)];
        return states;
    }

    // --- what changes it ---

    /**
     * `count` turn-ins of `counter`: counted while its phase is under way, or its work open and not yet built; then
     * the phase moves on, or the work is built, as the goal is reached. Whether it was counted.
     */
    bool handIn(SunsReachCounter counter, uint count) pure nothrow @nogc @safe
    {
        if (counter > SunsReachCounter.max || !counting(counter))
            return false;
        const sum = ulong(counters[counter]) + count;
        counters[counter] = sum > uint.max ? uint.max : cast(uint) sum;
        settle();
        return true;
    }

    /// Whether `counter` counts now.
    bool counting(SunsReachCounter counter) const pure nothrow @nogc @safe
    {
        foreach (c; phases[phase].counters)
            if (c == counter)
                return true;
        foreach (w, ref info; works)
            if (info.counter == counter)
                return phase >= info.opens && !isBuilt(cast(SunsReachWork) w);
        return false;
    }

    /// The goals reached move it on: the phase, as far as its counts go; each open work.
    void settle() pure nothrow @nogc @safe
    {
        while (phase < SunsReachPhase.harbor && percent(phase) >= 100)
            phase = cast(SunsReachPhase)(phase + 1);
        foreach (w, ref info; works)
            if (phase >= info.opens && counters[info.counter] >= goal)
                built |= 1 << w;
    }

    /**
     * A game master's change (`.sunsreach`): the phase set (its counters and the later phases' begun anew), the works
     * built set (a work taken down begun anew), or a counter set; then it settles. Whether anything was asked.
     */
    bool set(SunsReachChange change) pure nothrow @nogc @safe
    {
        final switch (change.what)
        {
        case SunsReachChange.What.phase:
            if (change.value > SunsReachPhase.max)
                return false;
            phase = cast(SunsReachPhase) change.value;
            foreach (ref later; phases[phase .. $])
                foreach (c; later.counters)
                    counters[c] = 0;
            break;
        case SunsReachChange.What.works:
            foreach (w, ref info; works)
                if ((change.value & (1 << w)) == 0 && isBuilt(cast(SunsReachWork) w))
                    counters[info.counter] = 0;
            built = cast(ubyte)(change.value & ((1 << works.length) - 1));
            break;
        case SunsReachChange.What.counter:
            if (change.counter > SunsReachCounter.max)
                return false;
            counters[change.counter] = change.value;
            break;
        }
        settle();
        return true;
    }

    // --- the saved text ---

    /// The `world_state` row's text: the phase, the works built, the counters, separated by spaces.
    string saveText() const pure @safe
    {
        import std.conv : to;

        string text = to!string(cast(uint) phase) ~ " " ~ to!string(built);
        foreach (c; counters)
            text ~= " " ~ to!string(c);
        return text;
    }

    /// The state from a `world_state` row's text: missing numbers stay 0; a text that is not numbers gives the first
    /// phase, and false. (`goal` is kept.)
    bool load(string text) pure @safe
    {
        import std.array : split;
        import std.conv : ConvException, to;

        auto words = text.split;
        SunsReach s;
        s.goal = goal;
        try
        {
            ulong at(size_t i) { return i < words.length ? words[i].to!ulong : 0; }

            if (words.length)
            {
                s.phase = cast(SunsReachPhase)(at(0) > SunsReachPhase.max ? SunsReachPhase.max : at(0));
                s.built = cast(ubyte)(at(1) & ((1 << works.length) - 1));
                foreach (i; 0 .. counterCount)
                    s.counters[i] = cast(uint) at(2 + i);
            }
            this = s;
            return true;
        }
        catch (ConvException)
        {
            const kept = goal;
            this = SunsReach.init;
            goal = kept;
            return false;
        }
    }
}

// Counting: a phase's two quests together take it on at twice the goal; a quest of another phase is not counted.
unittest
{
    import std.algorithm.searching : canFind;

    SunsReach s;
    s.goal = 10;
    assert(s.events == [ushort(301)] && s.percent(SunsReachPhase.stagingArea) == 0);
    assert(!s.handIn(SunsReachCounter.battleForArmory, 1), "the Sanctum's quests: not yet");
    assert(!s.handIn(SunsReachCounter.interceptingManaCells, 1), "the portal opens with the Sanctum");
    assert(s.handIn(SunsReachCounter.erraticBehavior, 15) && s.percent(SunsReachPhase.stagingArea) == 75);
    assert(s.handIn(SunsReachCounter.sanctumWards, 4) && s.phase == SunsReachPhase.stagingArea);
    assert(s.handIn(SunsReachCounter.sanctumWards, 1) && s.phase == SunsReachPhase.sanctum, "20 of 20");
    assert(s.events == [ushort(302), 303, 304] && s.percent(SunsReachPhase.stagingArea) == 100);
    assert(!s.handIn(SunsReachCounter.erraticBehavior, 1), "the staging area's are over");

    // The portal built in the Sanctum stays built; the anvil waits for the Armory.
    assert(s.handIn(SunsReachCounter.interceptingManaCells, 10) && s.isBuilt(SunsReachWork.portal));
    assert(s.events == [ushort(302), 303, 305]);
    assert(!s.handIn(SunsReachCounter.interceptingManaCells, 1) && !s.handIn(SunsReachCounter.makingReady, 1));
    s.handIn(SunsReachCounter.battleForArmory, 20);
    assert(s.phase == SunsReachPhase.armory && s.events == [ushort(303), 306, 307, 305, 308]);
    s.handIn(SunsReachCounter.takingHarbor, 25);
    assert(s.phase == SunsReachPhase.harbor && s.events == [ushort(303), 307, 310, 305, 308, 313, 311]);

    // The works of the Harbor, then Kiru.
    foreach (c; [SunsReachCounter.makingReady, SunsReachCounter.discoveringYourRoots])
        s.handIn(c, 10);
    s.handIn(SunsReachCounter.charitableDonation, 9);
    assert(s.percent(SunsReachWork.monument) == 90 && !s.events.canFind(kiruEvent));
    s.handIn(SunsReachCounter.charitableDonation, 100);
    assert(s.built == 15 && s.events == [ushort(303), 307, 310, 305, 309, 314, 312, 315]);
}

// The world states: in the shown zones, every phase's and work's percent.
unittest
{
    SunsReach s;
    s.goal = 200;
    s.handIn(SunsReachCounter.erraticBehavior, 100);
    assert(s.worldStates(4080) == [[3244u, 25u], [3233u, 0u], [3238u, 0u], [3269u, 0u], [3228u, 0u], [3223u, 0u],
        [3275u, 0u]]);
    assert(s.worldStates(3703).length == 7 && s.worldStates(12).length == 0, "Shattrath; not Elwynn");
}

// A game master's changes, and the saved text both ways.
unittest
{
    SunsReach s;
    s.goal = 10;
    s.handIn(SunsReachCounter.erraticBehavior, 5);
    assert(s.set(SunsReachChange(SunsReachChange.What.phase, 2)) && s.phase == SunsReachPhase.armory);
    assert(s.counters[SunsReachCounter.erraticBehavior] == 5, "an earlier phase's count kept");
    assert(s.set(SunsReachChange(SunsReachChange.What.counter, 9, SunsReachCounter.takingHarbor)));
    assert(s.phase == SunsReachPhase.armory, "9 of 20");
    assert(s.set(SunsReachChange(SunsReachChange.What.works, 1)) && s.isBuilt(SunsReachWork.portal));
    assert(s.set(SunsReachChange(SunsReachChange.What.phase, 0)) && s.counters[SunsReachCounter.takingHarbor] == 0);
    assert(s.isBuilt(SunsReachWork.portal), "the works as they were");
    assert(!s.set(SunsReachChange(SunsReachChange.What.phase, 4)));

    s.set(SunsReachChange(SunsReachChange.What.phase, 1));
    s.handIn(SunsReachCounter.battleForArmory, 7);
    assert(s.saveText == "1 1 0 0 7 0 0 0 0 0 0 0", "its counts begun anew with the phase");
    SunsReach back;
    back.goal = 10;
    assert(back.load(s.saveText) && back == s);
    assert(back.load("") && back.phase == SunsReachPhase.stagingArea && back.goal == 10, "no row: the first phase");
    assert(back.load("3 255 1") && back.phase == SunsReachPhase.harbor && back.built == 15 && back.counters[0] == 1);
    assert(!back.load("2 x") && back.phase == SunsReachPhase.stagingArea, "rubbish: the first phase");
}

// ---------------------------------------------------------------------------------------------------
// The service
// ---------------------------------------------------------------------------------------------------

/// Turn-ins of a counter: the request of `SunsReachHost.handIn`.
struct SunsReachHandIn
{
    SunsReachCounter counter;
    uint count;
}

/// A game master's change: the request of `SunsReachHost.change`.
struct SunsReachChange
{
    /// What is set.
    enum What : ubyte
    {
        phase,
        works,
        counter,
    }

    What what;
    uint value;                /// the phase, the works' bits, or the counter's count
    ubyte counter;             /// the counter set
}

/// Asking for the state as it stands.
struct SunsReachQuery
{
    ushort node;
}

/**
 * The reclamation as a cluster service (docs/SERVICES.md): the one place it is counted. Its node saves it and tells
 * each change (the whole `SunsReach`) to every node, and once a minute besides, for nodes that came or missed one.
 */
@Service(ServiceKind.sunsReach)
struct SunsReachHost
{
    SunsReach state;
    void delegate(string text) save;               /// writes the `world_state` row
    void delegate(const ref SunsReach) announce;   /// tells every node
    private Duration sinceAnnounced;

    /// Told again this often while nothing changes.
    enum announceEvery = 60.seconds;

    /// Starting on its node: every node hears how it stands.
    void start()
    {
        tell();
    }

    /// Turn-ins at a quest giver.
    @Call void handIn(const ref SunsReachHandIn h)
    {
        if (state.handIn(h.counter, h.count))
            changed();
    }

    /// A game master's change.
    @Call void change(const ref SunsReachChange c)
    {
        if (state.set(c))
            changed();
    }

    /// The state as it stands (a node starting).
    @Call SunsReach current(const ref SunsReachQuery)
    {
        return state;
    }

    /// The state again, now and then.
    void tick(Duration elapsed)
    {
        sinceAnnounced += elapsed;
        if (sinceAnnounced >= announceEvery)
            tell();
    }

    /// Moving: the state goes along.
    ubyte[] saveState()
    {
        import dmangos.plaindata : encode;

        ubyte[] bytes;
        encode(bytes, state);
        return bytes;
    }

    private void changed()
    {
        if (save !is null)
            save(state.saveText);
        tell();
    }

    private void tell()
    {
        sinceAnnounced = Duration.zero;
        if (announce !is null)
            announce(state);
    }
}

// The service: counts, saves the row and tells every node at each change; a move keeps it.
unittest
{
    import dmangos.cluster.services : ServiceHost;
    import dmangos.plaindata : decode;

    string[] saved;
    SunsReach[] told;
    SunsReachHost make(const(ubyte)[] state)
    {
        SunsReachHost h;
        h.state.goal = 5;
        if (state.length)
            decode(state, h.state);
        h.save = (string text) { saved ~= text; };
        h.announce = (const ref SunsReach s) { told ~= s; };
        return h;
    }

    auto host = new ServiceHost;
    host.provide!SunsReachHost(&make);
    host.start(ServiceKind.sunsReach);
    assert(told.length == 1 && saved.length == 0, "started: told, nothing to save");
    host.call!(SunsReachHost.handIn)(SunsReachHandIn(SunsReachCounter.sanctumWards, 10));
    assert(told[$ - 1].phase == SunsReachPhase.sanctum && saved[$ - 1] == "1 0 0 10 0 0 0 0 0 0 0 0");
    host.call!(SunsReachHost.handIn)(SunsReachHandIn(SunsReachCounter.sanctumWards, 1));
    assert(told.length == 2, "not counted: nothing told");
    host.call!(SunsReachHost.change)(SunsReachChange(SunsReachChange.What.works, 1));
    assert(told[$ - 1].built == 1 && saved[$ - 1] == "1 1 0 10 0 0 0 0 0 0 0 0");
    host.tick(61.seconds);
    assert(told.length == 4, "a minute without news: told again");

    const state = host.stop(ServiceKind.sunsReach);
    auto other = new ServiceHost;
    other.provide!SunsReachHost(&make);
    other.start(ServiceKind.sunsReach, state);
    SunsReach seen;
    other.call!(SunsReachHost.current)(SunsReachQuery(2), (SunsReach s) { seen = s; });
    assert(seen.phase == SunsReachPhase.sanctum && seen.built == 1 && seen.goal == 5);
}

// ---------------------------------------------------------------------------------------------------
// A server following it
// ---------------------------------------------------------------------------------------------------

/// `count` turn-ins of counter `counter` (`SunsReachCounter`; another number is no counter) told to the service.
void sunsReachHandIn(ServiceHost services, uint counter, uint count)
{
    if (counter < counterCount)
        services.call!(SunsReachHost.handIn)(SunsReachHandIn(cast(SunsReachCounter) counter, count));
}

/**
 * The reclamation as this node follows it (`EventCalendar.sunsReach`): its service provided, made where the cluster
 * places it; what it last said, and this node's game events and players' world states kept to it.
 */
final class SunsReachFollower
{
    import dmangos.world.character : PlayerDirectory;
    import dmangos.world.core.worldenvironment : WorldEnvironment;
    import dmangos.world.events.gameevents : EventCalendar;

    private WorldEnvironment env; /// what it runs on (docs/ARCHITECTURE.md, "Dependencies")
    private ServiceHost services;
    private EventCalendar calendar;
    private PlayerDirectory players;
    private bool heardOnce;

    /// Provides the service on `services` and listens to its news.
    this(WorldEnvironment env, ServiceHost services, EventCalendar calendar, PlayerDirectory players)
    {
        this.env = env;
        this.services = services;
        this.calendar = calendar;
        this.players = players;
        services.provide!SunsReachHost(&newHost);
        services.listen!(SunsReachHost, SunsReach)(&heard);
    }

    /// The reclamation as this node last heard it from its service.
    SunsReach sunsReach;

    /// The service, on the node the cluster places it on: from the state it moved with, or from the saved row.
    private SunsReachHost newHost(const(ubyte)[] moved)
    {
        import dmangos.log : error;
        import dmangos.plaindata : decode;

        SunsReachHost host;
        host.state.goal = env.settings.sunsReachGoal ? env.settings.sunsReachGoal : 1;
        if (moved.length)
            decode(moved, host.state);
        else
        {
            const text = env.worldDatabase.worldState(sunsReachSaveId);
            if (!host.state.load(text))
                error!"world_state %s: '%s' is not the Sun's Reach reclamation's state; it starts anew"(
                    sunsReachSaveId, text);
        }
        host.save = (string text) { env.worldDatabase.saveWorldState(sunsReachSaveId, text); };
        host.announce = (const ref SunsReach s) { services.announce!SunsReachHost(s); };
        return host;
    }

    /// Until it has heard from its service (a cluster node starting, the service placed elsewhere), asks how it stands
    /// (as often as the game events are looked at).
    package(dmangos.world) void keepUp()
    {
        if (!heardOnce && services.placement !is null)
            services.call!(SunsReachHost.current)(SunsReachQuery(env.node), (SunsReach s) { heard(s); });
    }

    /// The service told how it stands: this node starts and stops the events (where its world has them) and updates
    /// the world states of its players where the progress is shown.
    void heard(const ref SunsReach now)
    {
        import std.algorithm.searching : canFind;

        const before = sunsReach;
        sunsReach = now;
        heardOnce = true;
        if (!here)
            return; // (a world without the island's events)
        const on = now.events;
        bool changed;
        foreach (ushort id; firstEvent .. lastEvent + 1)
            if (on.canFind(id) != calendar.gameEvents.started(id))
            {
                calendar.gameEvents.start(id, on.canFind(id));
                changed = true;
            }
        if (changed)
            calendar.updateGameEvents(env.now(), Yes.ignoreThrottle);
        foreach (player; players.onlinePlayers)
        {
            if (player.state is null)
                continue;
            const zone = player.state.zone;
            const was = before.worldStates(zone);
            foreach (i, s; now.worldStates(zone))
                if (i >= was.length || was[i][1] != s[1])
                    player.deliver(updateWorldState(s[0], s[1]));
        }
    }

    /// Whether this world has the reclamation's events (2.4.3's).
    private bool here()
    {
        return calendar.gameEvents !is null && (firstEvent in calendar.gameEvents.events) !is null;
    }

    /// The reclamation's world states for a player in `zone` (`SMSG_INIT_WORLD_STATES`); none in a world without it.
    uint[2][] worldStates(uint zone)
    {
        return here ? sunsReach.worldStates(zone) : null;
    }

    /// `count` turn-ins of counter `counter`, for the service to count.
    void handIn(uint counter, uint count)
    {
        sunsReachHandIn(services, counter, count);
    }

    /// A game master's change.
    void change(SunsReachChange c)
    {
        services.call!(SunsReachHost.change)(c);
    }
}

version (unittest)
{
    import dmangos.world.data.database : MemoryWorldDatabase;

    // A world with the reclamation's events, from `world_state` text `saved`.
    import dmangos.world.core.context : WorldContext;

    private WorldContext sunsReachWorld(MemoryWorldDatabase db, string saved, uint goal = 4)
    {
        import dmangos.world.core.config : WorldConfig;
        import dmangos.world.events.gameevents : GameEvent, ScheduleType;
        import dmangos.world.tests.testdata : testClientData, testWorldData;

        auto client = testClientData();
        auto data = testWorldData(client);
        foreach (ushort id; firstEvent .. lastEvent + 1)
            data.gameEvents ~= GameEvent(id, ScheduleType.serverSide, 0, 0, 0, 0, 0, "Suns Reach Reclamation");
        if (saved !is null)
            db.worldStateRows[sunsReachSaveId] = saved;
        WorldConfig config;
        config.logoutDelay = 0;
        config.sunsReachGoal = goal;
        return new WorldContext(config, db, data, client);
    }
}

// A server: the saved row's phase starts its events; a turn-in is counted, saved and shown on the island; the goal
// reached, the next phase's events follow; a restart reads the row again.
unittest
{
    import dmangos.world.character.player : CharacterData;
    import dmangos.world.session.opcodes : Opcode;
    import dmangos.world.tests.testclient;

    auto db = newDatabase();
    auto context = sunsReachWorld(db, "0 0 3");
    auto events = context.calendar.gameEvents;
    assert(context.calendar.sunsReach.sunsReach.counters[0] == 3 && events.isActive(301) && !events.isActive(302));
    auto player = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f), AccountLevel.player,
        raceHuman, 0, 1, (ref CharacterData c) { c.zone = 4080; });
    player.read();

    context.calendar.sunsReach.handIn(SunsReachCounter.sanctumWards, 2); // 5 of 8
    assert(db.worldStateRows[sunsReachSaveId] == "0 0 3 2 0 0 0 0 0 0 0 0");
    bool shown;
    foreach (p; player.read())
        shown = shown || (p.opcode == Opcode.SMSG_UPDATE_WORLD_STATE && p.body_ == [0xAC, 0x0C, 0, 0, 62, 0, 0, 0]);
    assert(shown, "the island sees the Sanctum's 62 percent (3244)");
    context.calendar.sunsReach.handIn(SunsReachCounter.erraticBehavior, 3);
    assert(context.calendar.sunsReach.sunsReach.phase == SunsReachPhase.sanctum);
    assert(!events.isActive(301) && events.isActive(302) && events.isActive(303) && events.isActive(304));
    size_t updates;
    foreach (p; player.read())
        updates += p.opcode == Opcode.SMSG_UPDATE_WORLD_STATE;
    assert(updates == 1, "the Sanctum's 100 percent alone: the Armory's and the portal's 0 unchanged");

    (context.onlinePlayer("Anduin")).battlefield.sendInitWorldStates(4080);
    const init = player.read();
    assert(init.length == 1 && init[0].opcode == Opcode.SMSG_INIT_WORLD_STATES && init[0].body_[8] == 7);

    auto restarted = sunsReachWorld(db, null);
    assert(restarted.calendar.sunsReach.sunsReach.phase == SunsReachPhase.sanctum);
    assert(restarted.calendar.gameEvents.isActive(303), "a restart: the row read again");
}

// A world without the island's events (1.12.1's): nothing started, nothing shown.
unittest
{
    import dmangos.world.tests.testclient : newContext, newDatabase;

    auto context = newContext(newDatabase());
    assert(!context.calendar.gameEvents.started(301) && context.calendar.sunsReach.worldStates(4080) is null);
}
