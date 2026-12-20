/**
 * Game events: the world's scheduled happenings (holidays, the Darkmoon Faire, fishing contests,
 * Call to Arms weekends, day and night).
 *
 * An event (`game_event`) is active in a repeating window: from its start, every `occurence` minutes,
 * for `length` minutes, until its end. How its start and end are found depends on its schedule type:
 *
 * $(UL
 *   $(LI 0: never by itself: the server's state starts it (`GameEvents.start`: the war effort's phases, the Sun's
 *        Reach reclamation's);)
 *   $(LI 1: the dates in `game_event_time`, as they are;)
 *   $(LI 2 and 3: a Darkmoon Faire week, Monday to Monday, the first whole week of every third month (2:
 *        January, April, July, October; 3: February, May, August, November);)
 *   $(LI 5 and 6, 8 and 9: the Faire being built: one day starting two (5, 6) or one (8, 9) days before
 *        the week of 2 or 3;)
 *   $(LI 11: those dates moved to this year (a holiday on the same days every year);)
 *   $(LI 12: Lunar New Year: three weeks from the day (in China, UTC+8) of the second new moon after
 *        21 December;)
 *   $(LI 13: Easter week this year (Noblegarden).)
 * )
 *
 * An event linked to another (`linkedTo`: the Wickerman's embers to Hallow's End) is active only
 * while that one is too.
 *
 * While an event is active, the creatures and game objects of `game_event_creature` and
 * `game_event_gameobject` listed with its id are in the world, and those listed with its negated id
 * are not; the creatures of `game_event_creature_data` listed with it take its entry, model, equipment
 * and auras. Every node of a cluster works the schedule out from the clock alone, so they agree; the
 * events the server's state starts, every node starts as it hears of that state (the war effort's, from
 * its service).
 */
module dmangos.world.events.gameevents;

import core.time : Duration, minutes, MonoTime, msecs, seconds;
import dmangos.rules : rules;
import dmangos.world.creatures.creature : Creature, CreatureParts, CreatureSpawn, CreatureTemplate, Npc, NpcStandIn, TempSpawn, TempSpawnType, VirtualItem;
import dmangos.world.objects.gameobject : GameObject, GameObjectSpawn, GameObjectTemplate, GameObjectType, GoLootState;
import dmangos.world.objects.scriptrunner : ObjectScripts;
import dmangos.world.events.worldpvp : WorldPvp, WorldPvpFollower, WorldPvpHost;
import dmangos.world.core.map : Inhabitant, Map, MapObject, MapSettings, VisibilityFacts;
import dmangos.world.data.worlddata : EventCreature, EventMail, PoolMember, Ship, SpawnGroupCondition, SpellListEntry, WorldData;
import dmangos.world.core.context : WorldContext;
import dmangos.cluster.services : ServiceHost;
import dmangos.world.character : PlayerDirectory;
import dmangos.world.events.scourgelayout : cultistEngineer, summonerShield;
import dmangos.world.events.sunsreach : SunsReachFollower;
import dmangos.world.events.elemental : ElementalInvasions, lordStage, closedStage;

import std.datetime : Date, DateTime, SysTime, UTC, LocalTime, dur;
import std.typecons : Flag, No, Nullable;

/// The events' times. An end past January 2038, where `UNIX_TIMESTAMP` of older databases ends (NULL), is as late as it
/// can say.
enum gameEventTimes = "SELECT game_event_id, UNIX_TIMESTAMP(start_time), "
    ~ "IF(end_time >= '2038-01-19', 2147483647, UNIX_TIMESTAMP(end_time)) FROM game_event_time";

/// `game_event.schedule_type`
enum ScheduleType : uint
{
    serverSide = 0,
    date = 1,
    faire1 = 2,
    faire2 = 3,
    faireBuilding1First = 5,
    faireBuilding1Second = 6,
    faireBuilding2First = 8,
    faireBuilding2Second = 9,
    yearly = 11,
    lunarNewYear = 12,
    easter = 13,
}

/// A row of `game_event`, with its window's start and end (Unix time; 0 end: never starts).
struct GameEvent
{
    ushort id;
    ScheduleType schedule;
    long start;          /// the first window's start
    long end;            /// no window after this
    uint occurence;      /// minutes from one window's start to the next
    uint length;         /// minutes a window lasts
    uint holiday;        /// the client's holiday id (`Holidays.dbc`), 0 for none
    string description;
    ushort linkedTo;     /// an event it belongs to: active only inside that one's windows

    /// Whether the event is active at `now` (Unix time). `clockAhead`: by how many seconds the realm's clock is further
    /// from UTC now than it was at the event's start; one that comes by whole days keeps its hour on that clock.
    bool activeAt(long now, long clockAhead = 0) const pure nothrow @nogc @safe
    {
        return windowAt(now, clockAhead).active;
    }

    EventWindow windowAt(long now, long clockAhead = 0) const pure nothrow @nogc @safe
    {
        if (occurence == 0 || length == 0 || occurence < length || !(start < now && now < end))
            return EventWindow.init;
        long since = now - start;
        if (occurence % (24 * 60) == 0 && since + clockAhead >= 0)
            since += clockAhead;
        const within = since % (cast(long) occurence * 60);
        if (within >= cast(long) length * 60)
            return EventWindow.init;
        return EventWindow(start + since - within, now - within, active: true);
    }
}

/// One active recurrence, identified by its nominal start even across local clock changes.
struct EventWindow
{
    long id;
    long start;
    bool active;
}

/**
 * The game events as this node keeps them (`WorldContext.calendar`): which are on, checked once a minute and worked
 * out again each day; the spawns and objects that come and go with them; the letters an event sends; what was on
 * across a restart (`game_event_status`).
 */
final class EventCalendar
{
    import dmangos.world.core.worldenvironment : WorldEnvironment;
    private WorldEnvironment env; /// what it runs on (docs/ARCHITECTURE.md, "Dependencies")

    import dmangos.world.core.idsource : IdSource;
    private IdSource ids; /// new ids
    import dmangos.world.core.spawnbook : SpawnBook;
    private SpawnBook spawnBook; /// the spawns, their makers and respawns
    private WorldContext context;
    import dmangos.world.cluster.creatureloans : CreatureLoans;
    import dmangos.world.creatures.deaths : DeadCreatures;
    import dmangos.world.events.scourge : InvasionFollower;
    private CreatureLoans loans; /// the creatures lent across a border
    private DeadCreatures deadCreatures; /// the dead creatures
    private InvasionFollower invasionHere; /// the Scourge invasion


    this(WorldContext world, CreatureLoans loans, DeadCreatures deadCreatures, InvasionFollower invasionHere)
    {
        this.env = world;
        this.context = world;
        this.loans = loans;
        this.deadCreatures = deadCreatures;
        this.invasionHere = invasionHere;
        this.ids = world;
        this.spawnBook = world;
    }

    /// The game events, and which are active (`dmangos.world.events.gameevents`).
    GameEvents gameEvents;

    /// 2.4.3's Sun's Reach reclamation, whose state starts its game events (`dmangos.world.events.sunsreach`).
    SunsReachFollower sunsReach;

    /// The four Classic invasion sites, whose stages gate their calendar spawns.
    ElementalInvasions elemental;

    package(dmangos.world) void followElementals(ServiceHost services, ObjectScripts scripts)
    {
        static if (rules.elementalInvasionStages)
        {
            elemental = new ElementalInvasions(env, this, services, spawnBook, deadCreatures);
            scripts.eventStage = &objectEventStage;
        }
    }

    package(dmangos.world) ubyte objectEventStage(uint guid)
    {
        if (elemental is null)
            return 0;
        const stage = elemental.stage(env.worldData.gameObjectGameEvents.get(guid, cast(short) 0));
        return stage < closedStage ? stage : 0;
    }

    /// Follows the reclamation (its service provided on `services`; `players`, those it shows its progress).
    package(dmangos.world) void followSunsReach(ServiceHost services, PlayerDirectory players)
    {
        sunsReach = new SunsReachFollower(env, services, this, players);
    }

    package MonoTime gameEventsChecked;

    package long scheduledDay; // the day the events' dates were last worked out for
    package long scheduledDailyDay; // and the daily day (`dailyDay`), for the daily rotations (`dailyRotation`)

    /// Whether creature spawn `guid` is in the world as its game event (if any) stands.
    bool creatureInEvents(uint guid)
    {
        if (context.worldPvp.followsCreature(guid))
            return context.worldPvp.creatureUp(guid);
        if (invasionHere.invasionLayout !is null)
            if (const site = guid in invasionHere.invasionLayout.creatures)
                if (!site.present(invasionHere.invasion)) return false;
        if (const e = guid in env.worldData.creatureGameEvents)
            return gameEvents.spawnIn(*e)
                && (elemental is null || !elemental.follows(*e) || elemental.stage(*e) == lordStage);
        return true;
    }

    /// Whether game object spawn `guid` is in the world as its game event (if any) stands, or as the war
    /// effort does (its piles of supplies).
    bool gameObjectInEvents(uint guid)
    {
        import dmangos.world.events.wareffort : isSupplyPile;

        if (invasionHere.invasionLayout !is null)
            if (const site = guid in invasionHere.invasionLayout.objects)
                if (!site.present(invasionHere.invasion)) return false;
        if (isSupplyPile(guid))
            return context.warEffortHere.warEffort.pileUp(guid);
        if (context.worldPvp.follows(guid))
            return context.worldPvp.spawnUp(guid);
        if (const e = guid in env.worldData.gameObjectGameEvents)
        {
            if (elemental !is null && elemental.follows(*e))
            {
                const stage = elemental.stage(*e);
                return stage > 0 && stage < closedStage && gameEvents.spawnIn(*e);
            }
            return gameEvents.spawnIn(*e);
        }
        return true;
    }

    package(dmangos.world) bool eventActivatesObject(uint guid)
    {
        return context.worldPvp.follows(guid) || (invasionHere.invasionLayout !is null && guid in invasionHere.invasionLayout.objects
            && invasionHere.invasionLayout.objects[guid].present(invasionHere.invasion));
    }

    /// The events made active and inactive by the clock; their spawns come and go in the loaded cells.
    /// The clock is read at most every 10 seconds, unless `ignoreThrottle` (at start-up, or when an event was just started or stopped).
    package(dmangos.world) void updateGameEvents(MonoTime now, Flag!"ignoreThrottle" ignoreThrottle = No.ignoreThrottle)
    {
        import core.time : seconds;
        import dmangos.log : info;

        if (!ignoreThrottle && gameEventsChecked != MonoTime.init && now - gameEventsChecked < 10.seconds)
            return;
        gameEventsChecked = now;
        if (sunsReach !is null)
            sunsReach.keepUp();
        // Yearly and Easter dates move to the new year once it comes.
        // The daily rotations turn over at the daily reset.
        import std.algorithm.searching : canFind;
        import dmangos.world.character.quests : dailyDay, dailyDayStart, weeklyWeek;

        const day = env.unixTime / 86_400, daily = dailyDay(env.unixTime);
        if (day != scheduledDay || daily != scheduledDailyDay)
        {
            scheduledDay = day;
            scheduledDailyDay = daily;
            const today = dailyRotation(env.worldData.gameEvents, daily, weeklyWeek(env.unixTime));
            foreach (e; env.worldData.gameEvents)
            {
                scheduleFor(e, env.unixTime);
                if (e.schedule == ScheduleType.serverSide && rotationGroup(e.description).length && today.canFind(e.id))
                {
                    e.start = dailyDayStart(daily);
                    e.end = e.start + 86_400;
                    e.occurence = e.length = 24 * 60;
                }
                gameEvents.events[e.id] = e;
            }
        }
        ushort[] started, stopped;
        gameEvents.update(env.unixTime, started, stopped);
        foreach (id; started)
            info!"game event %s (%s) starts"(id, gameEvents.events[id].description);
        foreach (id; stopped)
            info!"game event %s (%s) ends"(id, gameEvents.events[id].description);

        if (started.length || stopped.length)
            gameEventSpawnsChanged();
    }

    package bool eventStatusRead;

    package bool[ushort] eventsOnBefore; /// `game_event_status`: what was on when last looked (across restarts)

    /**
     * A game event's letters (`game_event_mail`): as it starts, and (negative rows) as it ends, compared with
     * what `game_event_status` says was on, so a restart sends nothing for an event already on; one that
     * ended while the server was down sends its ending letters when it comes back up.
     */
    package(dmangos.world) void eventMails()
    {
        if (!eventStatusRead)
        {
            eventStatusRead = true;
            foreach (id; env.worldDatabase.gameEventStatus())
                eventsOnBefore[id] = true;
        }
        foreach (id, ref e; gameEvents.events)
        {
            const on = gameEvents.isActive(id);
            const was = (id in eventsOnBefore) !is null;
            if (on == was)
                continue;
            if (on)
                eventsOnBefore[id] = true;
            else
                eventsOnBefore.remove(id);
            env.worldDatabase.setGameEventStatus(id, on);
            foreach (ref m; env.worldData.gameEventMails.get(on ? cast(short) id : cast(short)(-cast(int) id), null))
                foreach (guid; env.worldDatabase.charactersFor(m.raceMask, m.quest))
                    context.templateLetter(m.mailTemplate, m.sender, guid);
        }
    }

    /// After events changed: in every loaded map, spawns now away go, and spawns now in come (where their cells are loaded).
    package(dmangos.world) void gameEventSpawnsChanged()
    {
        import dmangos.grid : cellKeyAt;

        void refresh(Map m)
        {
            // Those to go; and those an event changes (or changed), alive and out of a fight, to be made again.
            ulong[] gone;
            const(CreatureSpawn)*[] remade;
            m.forEachObject((MapObject o) {
                if (auto c = cast(Creature) o)
                {
                    if (elemental !is null && !c.alive && c.corpseTimer > 0 && elemental.isLord(c.spawnId))
                        return;
                    if (!creatureInEvents(c.spawnId) || (invasionHere.invasionLayout !is null && c.summon.type != TempSpawnType.none
                        && !invasionHere.invasionLayout.actorPresent(c.template_.entry, c.spawn, invasionHere.invasion)))
                        gone ~= c.guid;
                    else if (c.spawnId in env.worldData.eventCreatures && !c.petOwner && c.summon.type == TempSpawnType.none
                            && c.alive && (c.ai is null || !c.ai.inCombat) && context.eventShapeOf(c.spawnId) != c.eventShape)
                        if (const spawn = spawnBook.creatureSpawnOf(c.spawnId))
                        {
                            gone ~= c.guid;
                            remade ~= spawn;
                        }
                }
                else if (auto go = cast(GameObject) o)
                    if ((eventObject(go.spawn.guid) && !gameObjectInEvents(go.spawn.guid)) ||
                        (invasionHere.invasionLayout !is null && go.template_.entry == summonerShield &&
                         !invasionHere.invasionLayout.actorPresent(cultistEngineer, go.spawn, invasionHere.invasion)))
                        gone ~= go.guid;
            });
            foreach (guid; gone)
                m.removeObject(guid);
            foreach (spawn; remade)
                if (auto c = spawnBook.creatureFactory.make(spawn))
                {
                    c.instanceId = m.instanceId;
                    m.addObject(c);
                }
            // Those to come, in loaded cells.
            bool[ulong] present;
            m.forEachObject((MapObject o) { present[o.guid] = true; });
            if (auto cells = m.id in env.worldData.creatureCells)
                foreach (key, indexes; *cells)
                    if (m.cellLoaded(key))
                        foreach (index; indexes)
                        {
                            const spawn = &env.worldData.creatureSpawns[index];
                            if ((spawn.guid !in env.worldData.creatureGameEvents && !context.worldPvp.followsCreature(spawn.guid))
                                    || !creatureInEvents(spawn.guid)
                                    || !context.dungeons.groupSpawnAllowed(m, 0, spawn.guid) || !spawnBook.spawner.upInPool(PoolMember.Kind.creature, spawn.guid))
                                continue;
                            if (deadCreatures.awaitingRespawn(spawn.guid) || loans.creatureOnLoan(spawn.guid))
                                continue;
                            auto c = spawnBook.creatureFactory.make(spawn);
                            if (c is null || c.guid in present)
                                continue;
                            c.instanceId = m.instanceId;
                            m.addObject(c);
                        }
            if (auto cells = m.id in env.worldData.gameObjectCells)
                foreach (key, indexes; *cells)
                    if (m.cellLoaded(key))
                        foreach (index; indexes)
                        {
                            const spawn = &env.worldData.gameObjectSpawns[index];
                            if (!eventObject(spawn.guid) || !gameObjectInEvents(spawn.guid)
                                || (spawn.respawnSeconds < 0 && !eventActivatesObject(spawn.guid))
                                || !spawnBook.spawner.upInPool(PoolMember.Kind.gameObject, spawn.guid))
                                continue;
                            auto go = spawnBook.objectFactory.make(*spawn);
                            if (go.guid in present)
                                continue;
                            go.instanceId = m.instanceId;
                            m.addObject(go);
                        }
        }
        foreach (m; context.maps.values)
            refresh(m);
        foreach (m; context.dungeons.instanceMaps.values)
            refresh(m);
    }

    /// Whether game object spawn `guid` comes and goes as the events (or the war effort) say.
    package bool eventObject(uint guid)
    {
        import dmangos.world.events.wareffort : isSupplyPile;

        return (guid in env.worldData.gameObjectGameEvents) !is null || isSupplyPile(guid) || context.worldPvp.follows(guid);
    }
}

unittest
{
    // Every day from noon for two hours, from 2020 to 2030.
    auto e = GameEvent(1, ScheduleType.date, 1_577_880_000, 1_924_948_800, 1440, 120);
    assert(e.activeAt(1_577_880_000 + 60) && !e.activeAt(1_577_880_000 + 3 * 3600));
    assert(e.activeAt(1_577_880_000 + 86_400 + 30 * 60), "the next day too");
    assert(!e.activeAt(1_924_948_800 + 60), "not after its end");

    // In summer the clock is an hour ahead: it begins at noon by the clock, an hour sooner by UTC.
    enum long june = 1_577_880_000 + 160 * 86_400;
    assert(e.activeAt(june - 1800, 3600) && !e.activeAt(june + 90 * 60, 3600) && !e.activeAt(june - 1800));
    e.occurence = 90; // (one that comes every hour and a half keeps its beat)
    e.length = 10;
    assert(e.activeAt(june + 60, 3600) == e.activeAt(june + 60));
}

/// Easter Sunday of `year` (the anonymous Gregorian algorithm).
Date easterSunday(int year) pure @safe
{
    const a = year % 19, b = year / 100, c = year % 100, d = b / 4, e = b % 4, f = (b + 8) / 25, g = (b - f + 1) / 3,
        h = (19 * a + b - d - g + 15) % 30, i = c / 4, k = c % 4, l = (32 + 2 * e + 2 * i - h - k) % 7,
        m = (a + 11 * h + 22 * l) / 451;
    const month = (h + l - 7 * m + 114) / 31, day = (h + l - 7 * m + 114) % 31 + 1;
    return Date(year, month, day);
}

unittest
{
    assert(easterSunday(2026) == Date(2026, 4, 5) && easterSunday(2024) == Date(2024, 3, 31));
}

/// The time (Unix, UTC) of the `k`-th new moon from that of 6 January 2000: the mean lunation and its largest
/// periodic terms, to within minutes.
double newMoon(long k) pure nothrow @nogc @safe
{
    import std.math : PI, sin;

    const t = k / 1236.85;
    enum rad = PI / 180;
    const m = (2.5534 + 29.10535670 * k) * rad, mm = (201.5643 + 385.81693528 * k) * rad,
        f = (160.7108 + 390.67050284 * k) * rad, e = 1 - 0.002516 * t;
    double jd = 2_451_550.09766 + 29.530588861 * k + 0.00015437 * t * t;
    jd += -0.40720 * sin(mm) + 0.17241 * e * sin(m) + 0.01608 * sin(2 * mm) + 0.01039 * sin(2 * f)
        + 0.00739 * e * sin(mm - m) - 0.00514 * e * sin(mm + m) + 0.00208 * e * e * sin(2 * m)
        - 0.00111 * sin(mm - 2 * f) - 0.00057 * sin(mm + 2 * f) + 0.00056 * e * sin(2 * mm + m)
        - 0.00042 * sin(3 * mm);
    return (jd - 2_440_587.5) * 86_400;
}

/// The day of Lunar New Year in `year`: in China (UTC+8), the second new moon after 21 December before it.
Date lunarNewYear(int year) @safe
{
    const solstice = SysTime(DateTime(year - 1, 12, 21), UTC()).toUnixTime;
    long k = cast(long)((year - 1 - 2000) * 12.3685) - 2;
    while (newMoon(k) <= solstice)
        ++k;
    const china = cast(long) newMoon(k + 1) + 8 * 3600;
    return cast(Date) SysTime.fromUnixTime(china, UTC());
}

unittest
{
    assert(lunarNewYear(2024) == Date(2024, 2, 10) && lunarNewYear(2025) == Date(2025, 1, 29));
    assert(lunarNewYear(2026) == Date(2026, 2, 17) && lunarNewYear(2027) == Date(2027, 2, 6));
    assert(lunarNewYear(2023) == Date(2023, 1, 22));
}

/// The Monday of the first whole week of the Faire month for `schedule` from `today`'s month.
private Date faireMonday(ScheduleType schedule, Date today) pure @safe
{
    import core.time : days;
    import std.datetime : DayOfWeek, Month;

    const r = (today.month - 1) % 3;
    const ahead = schedule == ScheduleType.faire1 || schedule == ScheduleType.faireBuilding1First
        || schedule == ScheduleType.faireBuilding2First ? (3 - r) % 3 : (4 - r) % 3;
    auto first = Date(today.year, today.month, 1);
    first.add!"months"(ahead);
    while (first.dayOfWeek != DayOfWeek.mon)
        first += 1.days;
    return first;
}

unittest
{
    // November 2026: the second Faire's month; its first Monday is the 2nd. In December, the first Faire's
    // month is January 2027 (Monday the 4th).
    assert(faireMonday(ScheduleType.faire2, Date(2026, 11, 18)) == Date(2026, 11, 2));
    assert(faireMonday(ScheduleType.faire1, Date(2026, 12, 1)) == Date(2027, 1, 4));
    assert(faireMonday(ScheduleType.faire1, Date(2026, 11, 18)) == Date(2027, 1, 4));
}

/// A Darkmoon Faire row of the world database: where, and which of its stages (`faireRow`).
struct FaireRow
{
    bool mulgore;  /// Mulgore; else Elwynn Forest
    ubyte stage;   /// 0: open; 1, 2: its building stages
}

/// The Faire row `description` names (`game_event.description`: "Darkmoon Faire (Mulgore) - ... - Building Stage 1");
/// null if it is not one.
Nullable!FaireRow faireRow(string description) pure @safe
{
    import std.algorithm.searching : canFind, startsWith;

    Nullable!FaireRow row;
    if (!description.startsWith("Darkmoon Faire ("))
        return row;
    const mulgore = description.canFind("(Mulgore)");
    if (!mulgore && !description.canFind("(Elwynn Forest)"))
        return row;
    const stage = description.canFind("Building Stage 1") ? 1 : description.canFind("Building Stage 2") ? 2
        : description.canFind("Open") ? 0 : -1;
    if (stage >= 0)
        row = FaireRow(mulgore, cast(ubyte) stage);
    return row;
}

/**
 * The Faire's window for `row` around `today`: its first day and how many days it lasts. In 1.12 the Faire went
 * between Mulgore (the odd months) and Elwynn Forest (the even ones) each month, opening the first Monday for seven
 * days, through Sunday, set up from the Friday before (Blizzard 2005: "It changes locations between Mulgore and Elwynn
 * Forrest each month"; 2006 calendars: Mulgore March 6 and November 6, Elwynn December 4;
 * docs/research/rules-followup.md, 5). The world database's rows repeat every 60 days instead, in Classic's phase.
 */
Date faireStart(FaireRow row, Date today, out int days) pure @safe
{
    import core.time : days_ = days;
    import std.datetime : DayOfWeek;

    static Date firstMonday(Date month)
    {
        auto d = Date(month.year, month.month, 1);
        while (d.dayOfWeek != DayOfWeek.mon)
            d += 1.days_;
        return d;
    }

    auto month = Date(today.year, today.month, 1);
    if ((month.month % 2 == 1) != row.mulgore)
        month.add!"months"(1);
    auto monday = firstMonday(month);
    if (today >= monday + 7.days_) // this one is over: the place's next, two months on
    {
        month.add!"months"(2);
        monday = firstMonday(month);
    }
    final switch (row.stage)
    {
    case 0:
        days = 7;
        return monday;
    case 1:
        days = 3;
        return monday - 3.days_; // the Friday
    case 2:
        days = 2;
        return monday - 2.days_; // the Saturday
    }
}

unittest
{
    int days;
    assert(faireStart(FaireRow(true, 0), Date(2006, 11, 1), days) == Date(2006, 11, 6) && days == 7, "Mulgore, Nov 6");
    assert(faireStart(FaireRow(false, 0), Date(2006, 11, 20), days) == Date(2006, 12, 4), "Elwynn, Dec 4");
    assert(faireStart(FaireRow(true, 0), Date(2006, 3, 1), days) == Date(2006, 3, 6), "Mulgore, Mar 6");
    assert(faireStart(FaireRow(true, 1), Date(2006, 3, 1), days) == Date(2006, 3, 3) && days == 3, "set up from Friday");
    assert(faireStart(FaireRow(true, 0), Date(2006, 3, 20), days) == Date(2006, 5, 1), "after March's: May's");
    assert(faireStart(FaireRow(false, 0), Date(2006, 3, 20), days) == Date(2006, 4, 3), "Elwynn in April");
    assert(faireRow("Darkmoon Faire (Mulgore) - June 2020 - Building Stage 2").get == FaireRow(true, 2));
    assert(faireRow("Darkmoon Faire (Elwynn Forest) - July 2020 - Darkmoon Faire Open").get == FaireRow(false, 0));
    assert(faireRow("Hallow's End").isNull);
}

/**
 * The daily rotation an event belongs to, from its description ("Random Daily Heroic - Wanted: ..." is in "Random Daily
 * Heroic"); none (null) for another. Each rotation has one of its events on each daily day, a "Random Weekly" one
 * each week (`dailyRotation`).
 */
string rotationGroup(string description) pure @safe
{
    import std.algorithm.searching : findSplitBefore, startsWith;

    if (!description.startsWith("Random Daily ") && !description.startsWith("Random Weekly "))
        return null;
    auto parts = description.findSplitBefore(" - ");
    return parts ? parts[0] : null;
}

/**
 * The events of the rotations on during daily day `day` of week `week`: one of each rotation's server-side events (the
 * dungeon, heroic and battleground dailies: one random quest a day from Nether-Stalker Mah'duun and Wind Trader
 * Zhareem from patch 2.3.0, warcraft.wiki.gg; and the battlemasters' "Call to Arms"). Drawn from the day and the
 * rotation alone, so every node, and the server after a restart, has the same.
 */
ushort[] dailyRotation(const(GameEvent)[] events, long day, long week) pure @safe
{
    import std.algorithm.searching : startsWith;
    import std.algorithm.sorting : sort;

    ushort[][string] rotations;
    foreach (ref e; events)
        if (e.schedule == ScheduleType.serverSide)
            if (const group = rotationGroup(e.description))
                rotations[group] ~= e.id;
    ushort[] on;
    foreach (group, ids; rotations)
    {
        ulong h = 0xcbf2_9ce4_8422_2325; // FNV-1a over the rotation's name, then the day
        foreach (c; group)
            h = (h ^ c) * 0x100_0000_01b3;
        h ^= cast(ulong)(group.startsWith("Random Weekly ") ? week : day);
        h ^= h >> 33; // a SplitMix finish, so neighbouring days differ
        h *= 0xff51_afd7_ed55_8ccd;
        h ^= h >> 33;
        sort(ids);
        on ~= ids[h % ids.length];
    }
    sort(on);
    return on;
}

unittest
{
    import std.algorithm.searching : canFind, count;

    assert(rotationGroup("Random Daily Heroic - Wanted: Murmur's Whisper") == "Random Daily Heroic");
    assert(rotationGroup("Darkmoon Faire (Mulgore)") is null && rotationGroup("Random Daily Heroic") is null);
    GameEvent[] events;
    foreach (ushort id; 1000 .. 1008)
        events ~= GameEvent(id, ScheduleType.serverSide, 0, 0, 0, 1440, 0, "Random Daily Dungeon - Wanted: x");
    foreach (ushort id; 1025 .. 1029)
        events ~= GameEvent(id, ScheduleType.serverSide, 0, 0, 0, 1440, 0, "Random Daily PVP - Call to Arms: x");
    events ~= GameEvent(1024, ScheduleType.serverSide, 0, 0, 0, 1, 0, "Hourly Bells");
    bool[ushort] seen;
    foreach (day; 20_000 .. 20_060)
    {
        const on = dailyRotation(events, day, day / 7);
        assert(on.length == 2 && on.count!(id => id < 1008) == 1 && on.count!(id => id >= 1025) == 1, "one of each");
        assert(on == dailyRotation(events, day, day / 7), "the same for every node");
        foreach (id; on)
            seen[id] = true;
    }
    assert(seen.length == 12, "in two months, every one of them comes up");
}

/**
 * The window of event `e` for the year `today` is in: a yearly event's dates moved to this year, Easter
 * week's this year's; others as they are.
 */
void scheduleFor(ref GameEvent e, long today)
{
    const now = SysTime.fromUnixTime(today, LocalTime());
    final switch (e.schedule)
    {
    case ScheduleType.yearly:
    {
        auto s = SysTime.fromUnixTime(e.start, LocalTime()), t = SysTime.fromUnixTime(e.end, LocalTime());
        s.year = now.year;
        t.year = now.year;
        // A season that ends next year still belongs to the preceding occurrence on its January days.
        if (t <= s)
        {
            if (now < t)
                s.year = now.year - 1;
            else
                t.year = now.year + 1;
        }
        e.start = s.toUnixTime;
        e.end = t.toUnixTime;
        break;
    }
    case ScheduleType.easter:
    {
        // Noblegarden: Easter Sunday alone ("A one-day holiday"; 2006: April 16 only, as Blizzard's calendar was
        // corrected): docs/research/rules-followup.md, 5.
        const sunday = easterSunday(now.year);
        e.start = SysTime(DateTime(sunday), LocalTime()).toUnixTime;
        e.end = (SysTime(DateTime(sunday), LocalTime()) + dur!"days"(1)).toUnixTime;
        break;
    }
    case ScheduleType.lunarNewYear:
    {
        // The Lunar Festival: from two days before the Lunar New Year, 19 days (2006: January 27 to February 14, the
        // New Year on the 29th; Blizzard's dates): docs/research/rules-followup.md, 5.
        const day = lunarNewYear(now.year);
        const from = SysTime(DateTime(day), LocalTime()) - dur!"days"(2);
        e.start = from.toUnixTime;
        e.end = (from + dur!"days"(19)).toUnixTime;
        break;
    }
    case ScheduleType.faire1, ScheduleType.faire2, ScheduleType.faireBuilding1First,
            ScheduleType.faireBuilding1Second, ScheduleType.faireBuilding2First, ScheduleType.faireBuilding2Second:
    {
        const building = e.schedule != ScheduleType.faire1 && e.schedule != ScheduleType.faire2;
        auto monday = faireMonday(e.schedule, cast(Date) now);
        int before = e.schedule == ScheduleType.faireBuilding1First || e.schedule == ScheduleType.faireBuilding1Second
            ? 2 : building ? 1 : 0;
        const from = SysTime(DateTime(monday), LocalTime()) - dur!"days"(before);
        e.start = from.toUnixTime;
        e.end = (from + dur!"days"(building ? 1 : 7)).toUnixTime;
        break;
    }
    case ScheduleType.serverSide:
        e.start = e.end = 0; // never by schedule
        break;
    case ScheduleType.date:
        // The Darkmoon Faire's rows: 1.12's monthly round, not the rows' own dates (`faireStart`).
        if (const row = faireRow(e.description))
        {
            int days;
            const first = faireStart(row.get, cast(Date) now, days);
            e.start = SysTime(DateTime(first), LocalTime()).toUnixTime;
            e.end = (SysTime(DateTime(first), LocalTime()) + dur!"days"(days)).toUnixTime;
            e.length = e.occurence = days * 24 * 60;
        }
        break;
    }
}

unittest
{
    long local(int year, int month, int day, int hour, int minute = 0)
    {
        return SysTime(DateTime(year, month, day, hour, minute, 0), LocalTime()).toUnixTime;
    }

    const template_ = GameEvent(6, ScheduleType.yearly, local(2020, 12, 31, 18), local(2021, 1, 1, 6),
        365 * 24 * 60, 12 * 60);
    foreach (year; [2024, 2026, 2027])
    {
        foreach (clock; [local(year, 12, 31, 18, 1), local(year + 1, 1, 1, 0, 10)])
        {
            GameEvent event = template_;
            scheduleFor(event, clock);
            assert(event.activeAt(clock) && event.start == local(year, 12, 31, 18));
        }
        foreach (clock; [local(year, 12, 31, 17, 59), local(year + 1, 1, 1, 6, 1)])
        {
            GameEvent event = template_;
            scheduleFor(event, clock);
            assert(!event.activeAt(clock));
        }
    }
}

/// The game events and which are active now.
final class GameEvents
{
    /// By id.
    GameEvent[ushort] events;
    private bool[ushort] active_;
    private bool[ushort] started_; // started by the server's own state (the war effort): on whatever the clock says

    /**
     * Starts (or stops) event `id` by the server's state rather than the clock: a server-side event
     * (schedule type 0, the war effort's phases) is on only so. The next `update` starts or stops it.
     */
    void start(ushort id, bool on)
    {
        if (on)
            started_[id] = true;
        else
            started_.remove(id);
    }

    /// Whether event `id` is on because it was started (`start`), not by the clock.
    bool started(uint id) const
    {
        return id <= ushort.max && (cast(ushort) id in started_) !is null;
    }

    /// Whether event `id` is active (as of the last `update`).
    bool isActive(uint id) const
    {
        return id <= ushort.max && (cast(ushort) id in active_) !is null;
    }

    /// Whether an active event is of holiday `holiday`.
    bool holidayActive(uint holiday) const
    {
        foreach (id, _; active_)
            if (events[id].holiday == holiday)
                return true;
        return false;
    }

    /// The active events' ids.
    @property const(ushort)[] active() const
    {
        return active_.keys;
    }

    /// How far ahead of UTC the realm's clock is at `time` (Unix time), in seconds.
    private static long utcOffset(long time)
    {
        return SysTime.fromUnixTime(time, LocalTime()).utcOffset.total!"seconds";
    }

    /// The dated event's current recurrence as the realm's calendar sees it.
    EventWindow windowAt(short id, long now) const
    {
        if (const event = cast(ushort) id in events)
            return event.windowAt(now, utcOffset(now) - utcOffset(event.start));
        return EventWindow.init;
    }

    /// Works out which are active at `now`: returns those that started and those that stopped.
    void update(long now, out ushort[] started, out ushort[] stopped)
    {
        const here = utcOffset(now);
        foreach (id, ref e; events)
        {
            bool on = e.activeAt(now, here - utcOffset(e.start));
            if (on && e.linkedTo)
                if (const parent = e.linkedTo in events)
                    on = parent.activeAt(now, here - utcOffset(parent.start));
            on = on || (id in started_) !is null;
            const was = (id in active_) !is null;
            if (on && !was)
            {
                active_[id] = true;
                started ~= id;
            }
            else if (!on && was)
            {
                active_.remove(id);
                stopped ~= id;
            }
        }
    }

    /// Whether a spawn listed for event `event` (negative: listed to be away while it is on) is in the world.
    bool spawnIn(short event) const
    {
        if (event > 0)
            return isActive(event);
        if (event < 0)
            return !isActive(-cast(int) event);
        return true;
    }
}

unittest
{
    auto events = new GameEvents;
    events.events[7] = GameEvent(7, ScheduleType.date, 1000, 1_000_000, 10, 5, 335);
    ushort[] started, stopped;
    events.update(1000 + 60, started, stopped);
    assert(started == [7] && events.isActive(7) && events.holidayActive(335));
    assert(events.spawnIn(7) && !events.spawnIn(-7) && events.spawnIn(0));
    events.update(1000 + 6 * 60, started, stopped);
    assert(stopped == [7] && !events.isActive(7) && events.spawnIn(-7));

    // An event inside another: only while the other is on.
    events.events[8] = GameEvent(8, ScheduleType.date, 1000, 1_000_000, 1, 1, 0, "", 7);
    events.update(1000 + 6 * 60 + 30, started, stopped);
    assert(!events.isActive(8), "its parent is off");
    events.update(1000 + 10 * 60 + 30, started, stopped);
    assert(events.isActive(7) && events.isActive(8), "its parent is on");
}

// A server-side event: on only while started, whatever the clock.
unittest
{
    auto events = new GameEvents;
    auto e = GameEvent(120, ScheduleType.serverSide, 0, 0, 525_600, 1);
    events.events[120] = e;
    ushort[] started, stopped;
    events.update(5000, started, stopped);
    assert(!events.isActive(120));
    events.start(120, true);
    events.update(5000, started, stopped);
    assert(started == [120] && events.isActive(120) && events.started(120));
    events.start(120, false);
    events.update(5000, started, stopped);
    assert(stopped == [120] && !events.isActive(120));
}
