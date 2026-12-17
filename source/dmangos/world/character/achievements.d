/**
 * 3.3.5a's achievements: what a player has earned, and its criteria's progress. The client's Achievement.dbc and
 * Achievement_Criteria.dbc say what each needs; the criteria types' meanings are the descriptions the client's data
 * gives them (type 5 "Reach level 10", 9 "Complete 50 quests", 27 a quest, 34 a spell, 36 an item, 46 "Exalted with
 * ...", 47 "5 reputations to exalted", 113 "Get 50000 honorable kills", 7 a skill raised, 8 another achievement, 0 a
 * creature killed, 40 "Become a journeyman cook", 75 "Obtain 15 companion pets", 112 "Learn 25 cooking recipes"). An achievement is earned when its criteria are met: all of them, or its `minimumCriteria` (the
 * criteria of `sharesCriteria`'s if it names one).
 *
 * Statistics (the client's category 1 and below, and counters, flag 0x1: `IsRealAchievement` false) are never
 * earned; their criteria of the types tracked count on past their quantity, as the Statistics tab shows them.
 * Not here yet: realm firsts (flags 0x100, 0x200); the types left out of `CriteriaType` (44, the old PvP ranks, has
 * no ranks to ask since 2.0.1).
 *
 * A criterion may ask for a start, and may fail (`CriterionGuard`): on one map only, without dying, without losing,
 * without being struck by a spell, not in a group. What fails loses its count (until its achievement is earned). A
 * timed one counts while its time runs (`TimerStart`): from an event that its battleground or its dungeon's script
 * names (`InstanceContext.startTimedAchievements`), from its quest taken, or from its own first count.
 *
 * A dungeon's or raid's kill counts in its heroic or 25-player category only there, in the others only not there
 * (the categories' names: "Lich King Heroic", "... 25-Player Raid").
 *
 * A criterion counts only while its conditions hold (TrinityCore's `achievement_criteria_data`, our
 * `achievement_criterion_condition`, read as its `AchievementCriteriaData::Meets` reads them): the unit counted on
 * (a creature's entry, a player's class, race, team, gender, health; its level, its auras), the player's auras, zone
 * or area, map, class and race, the value counted (a rating, the loser's score), the map's difficulty and players, the
 * holiday, how drunk the player is, the item worn, a title known. One for a script (kinds 11 and 18) asks, in a
 * dungeon's copy, its script: `InstanceCondition` with the criterion's id; it holds only if that answers 1; in a
 * battleground its rules (`BattlegroundRules.achievementHolds`); elsewhere `dmangos.world.character.feats`. One of a
 * kind not judged here leaves its criterion uncounted.
 */
module dmangos.world.character.achievements;

import std.algorithm.comparison : max, min;

import dmangos.world.data.clientdata : AchievementCriteriaEntry, AchievementEntry, ClientData;
import dmangos.clientversion : isWotlk;
import dmangos.protocol.packet : Packet;
import dmangos.world.character.player : PlayerState;
import dmangos.world.combat.unit : UnitKind, UnitRef;
import dmangos.world.core.map : Map;

/// A condition on a criterion (`achievement_criterion_condition`): its kind (TrinityCore's
/// `AchievementCriteriaDataType`) and two values.
struct CriterionCondition
{
    ubyte type;           ///
    uint value1, value2;  ///
}

/// 3.3.5a's `achievement_criterion_condition`, by criterion (none before 3.3.5a).
CriterionCondition[][uint] loadCriterionConditions(C)(C world)
{
    CriterionCondition[][uint] conditions;
    static if (isWotlk)
        foreach (row; world.query!"SELECT criterion_id, type, value_1, value_2 FROM achievement_criterion_condition"())
            conditions.require(row.get!uint(0), null) ~= CriterionCondition(cast(ubyte) row.get!uint(1),
                row.get!uint(2), row.get!uint(3));
    return conditions;
}

/// What a count is about, for its criterion's conditions: the unit it was at (a kill's, a spell's target) and the
/// value it carries (a rated win's rating).
struct CountedOn
{
    UnitRef target; ///
    uint value;     ///
    uint itemLevel, itemQuality; /// of the item worn
}

/// The criteria types tracked (the client's data's descriptions; see the module documentation).
enum CriteriaType : uint
{
    killCreature = 0,
    reachLevel = 5,
    reachSkillLevel = 7,
    completeAchievement = 8,
    completeQuestCount = 9,
    completeQuest = 27,
    learnSpell = 34,
    ownItem = 36,
    gainReputation = 46,
    exaltedReputations = 47,
    learnSkillLevel = 40,      /// "Become a journeyman cook": the skill's cap, in tiers of 75
    learnSkillLineSpells = 75, /// "Obtain 15 companion pets": spells known of a skill line
    learnSkillLineRecipes = 112, /// "Learn 25 cooking recipes": ditto, a profession's
    honorableKills = 113,
    completeQuestsInZone = 11, /// "Loremaster of Dragonblight": quests done of a zone (`ZoneOrSort`)
    exploreArea = 43,
    equipItem = 57,            /// "Equip the Sword of a Thousand Truths": worn now (it is earned on equipping)
    // Counted as they happen (`counted`), not from the player's state:
    castSpell = 29,            /// a spell cast (go), its id the asset
    useItem = 41,              /// an item used, its entry
    lootItem = 42,             /// an item looted, its entry; counted by the stack
    doEmote = 54,              /// a text emote, its id (`/hug`)
    useGameObject = 68,        /// an object used, its entry
    beSpellTarget = 28,        /// a spell landed on the player, its id (TrinityCore's `BE_SPELL_TARGET`)
    gainAura = 69,             /// an aura the player gained, its spell's id
    fishInGameObject = 72,     /// a fishing pool fished, its entry
    castSpell2 = 110,          /// a spell of the player's landed on a target, its id (one count a target)
    winBattleground = 1,       /// a battleground (or arena) won, its map
    completeBattleground = 15, /// a battleground (or arena) fought to its end, its map
    winRatedArena = 37,        /// a rated arena match won (its value the rating)
    honorableKill = 35,        /// an honorable kill (on its victim)
    killingBlows = 56,         /// a killing blow (on its victim)
    winDuel = 76,              /// a duel won
    winArena = 32,             /// a rated arena match won, its map
    honorableKillAtArea = 31,  /// an honorable kill in an area, its id
    honorableKillClass = 52,   /// ditto of a class, its id
    honorableKillRace = 53,    /// ditto of a race, its id
    loseDuel = 77,             /// a duel lost
    damageDone = 13,           /// damage done (a whole battle's: "300,000 damage in Arathi Basin")
    healingDone = 55,          /// ditto healed
    dailyQuestDays = 10,       /// days in a row with a daily quest done
    dailyQuests = 14,          /// a daily quest done
    surviveFall = 24,          /// a fall survived, in hundredths of a yard: the longest counts
    battlegroundObjective = 30, /// a battleground's objective (a flag captured, a tower defended), its id
    visitBarber = 48,          /// a barber paid
    rollNeed = 50,             /// this number rolled on need (its value the item's level)
    rollGreed = 51,            /// ditto on greed
    questMoney = 62,           /// copper from quests
    lootMoney = 67,            /// copper looted
    specialKill = 70,          /// a player killed, by the player or near its group (on its victim, its auras still on)
    lootFrom = 109,            /// items looted by the way they were come by (3: fished)
    dungeonStrangers = 119,    /// players the Dungeon Finder put with the player, as their heroic dungeon is done
    // From the player's state again:
    personalRating = 39,       /// an arena rating of its own in teams of this size
    bankSlots = 45,            /// bank bag slots bought
    equipInSlot = 49,          /// something worn in this slot (its condition: how good)
    holdsTitle = 74,           /// what its condition asks, as a player logs in: a title known
    achievementPoints = 115,   /// "It's Over Nine Thousand!"
}

/// What a criterion's start or failure is about (`startEvent`, `failEvent`), each with its asset.
enum CriterionGuard : uint
{
    none = 0,
    death = 1,       /// fails as the player dies
    day = 2,         /// a day missed ("every day for five consecutive days"; its count sees to it)
    map = 3,         /// only on this map, and anew each time there ("in a single battle")
    arenaLoss = 4,   /// fails with a ranked match lost
    spellHit = 9,    /// fails as this spell lands on the player
    group = 10,      /// not in a group
    event = 13,      /// counts only after this event (a fight's begin)
}

/// What starts a timed criterion's time (`timerStartEvent`), each with its asset.
enum TimerStart : uint
{
    event = 1,       /// an event a script or a battleground names
    quest = 2,       /// the quest taken
    landed = 6,      /// a spell landed on the player
    // The others start with the first count itself: a spell cast (5), a kill (7), an item used (9), and a spell landed
    // if it is the spell that is counted.
}

/// What happened to a player that starts or fails criteria (`Achievements.marked`).
enum AchievementMark : ubyte
{
    event,      /// the event of this id (`TimerStart.event`, `CriterionGuard.event`)
    questTaken, /// this quest taken
    died,       ///
    arenaLost,  /// a ranked arena match lost
    landed,     /// a spell of this id landed on the player (`TimerStart.landed`; a flag taken up)
}

/// Fish, as `CriteriaType.lootFrom` names them; the points of `CriteriaType.achievementPoints`.
enum uint lootFished = 3, manyPoints = 9000;

/// A window (not a fight's time) is shorter than this, in seconds: its event named again does not start it anew.
enum uint shortestFight = 60;

/// Whether criteria of `type` count as things happen (a kill, an item used), not from the player's state at a scan.
bool countedAsTheyHappen(uint type) pure nothrow @nogc @safe
{
    with (CriteriaType)
        switch (type)
        {
        case killCreature, castSpell, useItem, lootItem, doEmote, useGameObject, beSpellTarget, gainAura,
                fishInGameObject, castSpell2, completeBattleground, winArena, honorableKillAtArea, honorableKillClass,
                honorableKillRace, loseDuel, winBattleground, winRatedArena, honorableKill, killingBlows, winDuel,
                damageDone, healingDone, dailyQuestDays, dailyQuests, surviveFall, battlegroundObjective, visitBarber,
                rollNeed, rollGreed, questMoney, lootMoney, specialKill, lootFrom, dungeonStrangers:
            return true;
        default:
            return false;
        }
}

/// The achievement's flags (Achievement.dbc): a counter (statistic), its criteria counted together ("50 in any of the
/// cities"), realm firsts.
enum uint achievementCounter = 0x1, achievementSum = 0x8, realmFirstReach = 0x100, realmFirstKill = 0x200;

/// The categories whose kills need a heroic (or 25-player) instance, and those that need a normal one
/// (Achievement_Category.dbc: "Lich King Heroic", "... 25-Player Raid"; "Lich King Dungeon", "... 10-Player Raid").
immutable uint[] heroicCategories = [14921, 14923, 14962, 15002, 15042];
/// ditto
immutable uint[] normalCategories = [14806, 14922, 14961, 15001, 15041];

/// The statistics' category (Achievement_Category.dbc 1): its achievements are never earned (`IsRealAchievement`).
enum uint statisticsCategory = 1;

/// The client's data, indexed: the tracked criteria by type, and each achievement's criteria.
final class AchievementIndex
{
    const(AchievementCriteriaEntry)*[][uint] byType;  /// tracked criteria, by type
    const(AchievementCriteriaEntry)*[] byState; /// those the player's state decides, a type's together
    const(AchievementCriteriaEntry)*[][uint] byStart; /// those an event or a quest starts, by its id
    const(AchievementCriteriaEntry)*[][uint] byFailure; /// those that may fail, by their `CriterionGuard`
    const(AchievementCriteriaEntry)*[][uint] ofAchievement; /// every criterion, by its achievement
    const(AchievementEntry)*[] earnable; /// the achievements that may be earned here
    bool[uint] statistics; /// the statistics (achievements never earned, whose criteria count on)

    this(const ClientData client)
    {
        import std.algorithm.searching : canFind;
        import std.traits : EnumMembers;

        bool[uint] realmFirst;
        bool underStatistics(uint category)
        {
            foreach (_; 0 .. 8)
            {
                if (category == statisticsCategory)
                    return true;
                const row = client.achievementCategories.lookup(category);
                if (row is null || row.parent <= 0)
                    return false;
                category = cast(uint) row.parent;
            }
            return false;
        }

        foreach (ref a; client.achievements.rows)
            if (a.flags & (realmFirstReach | realmFirstKill))
                realmFirst[a.id] = true;
            else if ((a.flags & achievementCounter) || underStatistics(a.category))
                statistics[a.id] = true;
            else
                earnable ~= &a;
        foreach (ref c; client.achievementCriteria.rows)
        {
            ofAchievement[c.achievement] ~= &c;
            if (c.achievement in realmFirst || ![EnumMembers!CriteriaType].canFind(c.type))
                continue;
            byType[c.type] ~= &c;
            if (c.startEvent == CriterionGuard.event)
                byStart[c.startAsset] ~= &c;
            if (c.timerTime && !startsItself(&c))
                byStart[c.timerAsset] ~= &c;
            if (c.failEvent)
                byFailure[c.failEvent] ~= &c;
        }
        foreach (type, list; byType)
            if (!countedAsTheyHappen(type))
                foreach (c; list)
                    if (!c.timerTime) // (a timed quest counts as it is handed in)
                        byState ~= c;
    }

    /// The criteria an achievement counts: its own, or those of the one it shares.
    const(AchievementCriteriaEntry)*[] criteriaOf(const(AchievementEntry)* a) const
    {
        if (auto list = (a.sharesCriteria ? a.sharesCriteria : a.id) in ofAchievement)
            return cast(const(AchievementCriteriaEntry)*[]) *list;
        return null;
    }
}

/// Whether the first count of timed criterion `c` starts its time (else an event, a quest or a spell does).
bool startsItself(const(AchievementCriteriaEntry)* c) pure nothrow @nogc @safe
{
    return c.timerStartEvent != TimerStart.event && c.timerStartEvent != TimerStart.quest
        && !(c.timerStartEvent == TimerStart.landed && c.timerAsset != c.asset);
}

/// What a criterion's counter must reach (a quantity of 0: once).
ulong needed(const(AchievementCriteriaEntry)* c) pure nothrow @nogc @safe
{
    return c.quantity ? c.quantity : 1;
}

/// The packed time the client reads (`secsToTimeBitFields`), of a unix time, local.
uint packedTime(long unixTime)
{
    import std.datetime.systime : SysTime, unixTimeToStdTime;

    const t = SysTime(unixTimeToStdTime(unixTime));
    return (t.year - 2000) << 24 | (t.month - 1) << 20 | (t.day - 1) << 14 | t.dayOfWeek << 11 | t.hour << 6
        | t.minute;
}

/// What a player's achievements need of it.
interface AchievementHolder
{
    /// The player's state, while it is in the world (null before).
    @property PlayerState state();

    /// `packet` to the player's client.
    void deliver(const Packet packet);

    /// `packet` to the player and everyone who sees it (an achievement earned).
    void toSelfAndWatchers(const Packet packet);

    /// Achievement `id` earned: its reward given (3.3.5a: its title and its letter).
    void achievementRewarded(uint id);

    /// The map the player is on (null when not in the world).
    @property Map currentMap();

    /// Whether the player is in a group.
    @property bool inGroup();

    /// Whether the player knows the title of bit `bit`.
    bool knowsTitle(uint bit);
}

/// A player's achievements; see the module documentation.
final class Achievements
{
    import dmangos.protocol.achievement : CriterionProgress, EarnedAchievement;
    import dmangos.protocol.packet : Packet;
    import dmangos.world.character.player : PlayerState;
    import dmangos.world.core.worldenvironment : WorldEnvironment;

    private WorldEnvironment env;
    private static AchievementIndex[const(ClientData)] indexes;
    private AchievementHolder holder;
    private uint[uint] earned;     /// achievement → unix time
    private ulong[uint] counters;  /// criterion → counter
    private uint[uint] moved;      /// criterion → unix time
    private bool loaded;
    private size_t nextCriterion; // of `AchievementIndex.byState`, where the scan goes on
    private ulong scanDebt;       // the part of a criterion's check left over from the last update, in milliseconds
    private size_t questCount; // (a scan's)
    private ulong[uint] skillLineSpells; // (a scan's: spells known by skill line)
    private ulong[int] questsByZone; // (a scan's: quests done, by their zone; null till counted)
    private uint[uint] itemsOwned; // (a scan's: the items carried and banked, by entry; null till counted)

    private long clock;            // milliseconds of play since it was loaded
    private long[uint] runningTill; // timed criterion → when its time is up, by `clock`
    private bool[uint] begun;      // criteria whose start event came
    private uint lastMap = uint.max;
    private uint[2] output;        // damage and healing done, not yet counted ...
    private uint outputMs;         // ... for this long

    /// Damage and healing done are counted together, this often.
    enum uint outputEveryMs = 5000;

    /// The criteria the player's state decides are all scanned once in this time, some of them each update.
    enum uint scanMs = 5000;

    ///
    this(WorldEnvironment env, AchievementHolder holder)
    {
        this.env = env;
        this.holder = holder;
    }

    private AchievementIndex index()
    {
        return indexFor(env.clientData);
    }

    /// The index of `data`: one for each set of client data (per thread), so two worlds' data never share one.
    private static AchievementIndex indexFor(const(ClientData) data)
    {
        if (auto found = data in indexes)
            return *found;
        return indexes[data] = new AchievementIndex(data);
    }

    /// At login (or after a handoff): what was saved, then what the player meets already, without a toast.
    void load()
    {
        auto player = holder.state;
        if (player is null || loaded)
            return;
        auto records = env.worldDatabase.loadAchievements(player.lowGuid);
        earned = records.earned;
        counters = records.counters;
        moved = records.moved;
        loaded = true;
        scan(index.byState, announce: false);
    }

    /// Whether this character earned `id`.
    bool hasEarned(uint id)
    {
        load();
        return (id in earned) !is null;
    }

    /// How far criterion `id` has come.
    ulong progressOf(uint id) const
    {
        return counters.get(id, 0);
    }

    /// `SMSG_ALL_ACHIEVEMENT_DATA`'s lists (or another's, for the inspect frame).
    void lists(out EarnedAchievement[] achievements, out CriterionProgress[] progress) const
    {
        foreach (id, date; earned)
            achievements ~= EarnedAchievement(id, packedTime(date));
        foreach (id, counter; counters)
            progress ~= CriterionProgress(id, counter, packedTime(moved.get(id, 0)));
    }

    /// Each update: the share of the state's criteria that `elapsedMs` is of `scanMs`.
    void update(uint elapsedMs)
    {
        if (!loaded)
            return;
        countOutput(elapsedMs);
        watchFailures(elapsedMs);
        const all = index.byState;
        scanDebt += ulong(elapsedMs) * all.length;
        const due = min(scanDebt / scanMs, all.length);
        scanDebt %= scanMs;
        if (!due)
            return;
        const end = min(nextCriterion + due, all.length);
        scan(all[nextCriterion .. end], announce: true);
        const rest = due - (end - nextCriterion);
        nextCriterion = end == all.length ? 0 : end;
        if (rest)
        {
            scan(all[0 .. rest], announce: true);
            nextCriterion = rest;
        }
    }

    /// A creature of `entry` killed with the player's credit, in a heroic (or 25-player) instance or not.
    void killed(uint entry, bool heroic, CountedOn on = CountedOn.init)
    {
        import std.algorithm.searching : canFind;

        if (!loaded)
            return;
        if (auto map = holder.currentMap)
            heroic = (map.difficulty & 1) != 0; // (a heroic raid of 10 players is of the 10-player category)
        bool[uint] touched;
        foreach (c; index.byType.get(CriteriaType.killCreature, null))
        {
            if (c.asset != entry || !mayCount(c.achievement) || !meets(c, on) || !open(c))
                continue;
            const a = env.clientData.achievements.lookup(c.achievement);
            if (a is null || (heroic && normalCategories.canFind(a.category))
                    || (!heroic && heroicCategories.canFind(a.category)))
                continue;
            if (progress(c, counters.get(c.id, 0) + 1, true))
                touched[c.achievement] = true;
        }
        settle(touched, true);
    }

    /**
     * Something counted as it happens (`countedAsTheyHappen`: an item used, an object, an emote, a spell cast): the
     * criteria of `type` for `asset` go up by `amount`. Criteria with more conditions (TrinityCore's
     * `achievement_criteria_data`: a zone, a target, a script) count here without them.
     */
    void counted(CriteriaType type, uint asset, uint amount = 1, CountedOn on = CountedOn.init)
    {
        if (!loaded)
            return;
        if (type == CriteriaType.beSpellTarget)
            failed(CriterionGuard.spellHit, asset);
        bool[uint] touched;
        foreach (c; index.byType.get(type, null))
            if (c.asset == asset && mayCount(c.achievement) && meets(c, on) && open(c)
                    && progress(c, type == CriteriaType.surviveFall ? amount : counters.get(c.id, 0) + amount,
                        announce: true))
                touched[c.achievement] = true;
        if (touched.length)
            settle(touched, announce: true);
    }

    /// The player did `damage` and healed `healing`: counted with the next `outputEveryMs`.
    void produced(uint damage, uint healing)
    {
        output[0] += damage;
        output[1] += healing;
    }

    // ditto, when it is time.
    private void countOutput(uint elapsedMs)
    {
        outputMs += elapsedMs;
        if (outputMs < outputEveryMs)
            return;
        outputMs = 0;
        const done = output;
        output[] = 0;
        if (done[0])
            counted(CriteriaType.damageDone, 0, done[0]);
        if (done[1])
            counted(CriteriaType.healingDone, 0, done[1]);
    }

    /// A daily quest done: one more, and one more day in a row if the last was yesterday's (a day missed: from one).
    void dailyDone()
    {
        import dmangos.world.character.quests : dailyDay;

        if (!loaded)
            return;
        counted(CriteriaType.dailyQuests, 0);
        const today = dailyDay(env.unixTime);
        bool[uint] touched;
        foreach (c; index.byType.get(CriteriaType.dailyQuestDays, null))
        {
            if (!mayCount(c.achievement))
                continue;
            const last = dailyDay(moved.get(c.id, 0));
            if (counters.get(c.id, 0) && last == today)
                continue;
            const row = last == today - 1 ? counters.get(c.id, 0) + 1 : 1;
            if (row == 1)
                counters.remove(c.id);
            if (progress(c, row, announce: true))
                touched[c.achievement] = true;
        }
        settle(touched, announce: true);
    }

    /// Something that starts or fails criteria happened (`AchievementMark`).
    void marked(AchievementMark mark, uint asset)
    {
        if (!loaded)
            return;
        final switch (mark)
        {
        case AchievementMark.event:
            return started(asset, TimerStart.event);
        case AchievementMark.questTaken:
            return started(asset, TimerStart.quest);
        case AchievementMark.died:
            return failed(CriterionGuard.death, 0);
        case AchievementMark.arenaLost:
            return failed(CriterionGuard.arenaLoss, 0);
        case AchievementMark.landed:
            return started(asset, TimerStart.landed);
        }
    }

    // Event (or quest) `asset` came: the criteria it starts begin, the timed ones' time from now.
    private void started(uint asset, TimerStart by)
    {
        foreach (c; index.byStart.get(asset, null))
        {
            if (!mayCount(c.achievement))
                continue;
            if (by == TimerStart.event && c.startEvent == CriterionGuard.event && c.startAsset == asset)
                begun[c.id] = true;
            if (c.timerTime && c.timerStartEvent == by && c.timerAsset == asset && counters.get(c.id, 0) < needed(c)
                    && (c.id !in runningTill || c.timerTime >= shortestFight)
                    && !(c.failEvent == CriterionGuard.group && holder.inGroup))
                startTimer(c);
        }
    }

    // `c`'s time runs from now, its count from none; the client shows it.
    private void startTimer(const(AchievementCriteriaEntry)* c)
    {
        import dmangos.protocol.achievement : criteriaUpdate;

        runningTill[c.id] = clock + c.timerTime * 1000L;
        const now = cast(uint) env.unixTime;
        if (counters.get(c.id, 0))
            env.worldDatabase.saveCriterion(holder.state.lowGuid, c.id, 0, now);
        counters[c.id] = 0;
        moved[c.id] = now;
        holder.deliver(criteriaUpdate(holder.state.guid, CriterionProgress(c.id, 0, packedTime(now))));
    }

    // Whether `c` counts now, by its start, its place and its time; a first count may start its time.
    private bool open(const(AchievementCriteriaEntry)* c)
    {
        if (c.startEvent == CriterionGuard.event && c.id !in begun)
            return false;
        if (c.startEvent == CriterionGuard.map && holder.state.mapId != c.startAsset)
            return false;
        if (c.failEvent == CriterionGuard.group && holder.inGroup)
            return false;
        if (c.timerTime && c.id !in runningTill)
        {
            if (!startsItself(c) || counters.get(c.id, 0) >= needed(c))
                return false;
            startTimer(c);
        }
        return true;
    }

    // The criteria that fail by `guard` of `asset` lose their count.
    private void failed(CriterionGuard guard, uint asset)
    {
        foreach (c; index.byFailure.get(guard, null))
            if (c.failAsset == asset)
                forget(c);
    }

    // `c` failed: no count and no time, unless its achievement is earned.
    private void forget(const(AchievementCriteriaEntry)* c)
    {
        import dmangos.protocol.achievement : criteriaDeleted;

        begun.remove(c.id);
        const ran = runningTill.remove(c.id);
        if (c.achievement in earned || (!ran && !counters.get(c.id, 0)))
            return;
        if (counters.get(c.id, 0))
            env.worldDatabase.saveCriterion(holder.state.lowGuid, c.id, 0, cast(uint) env.unixTime);
        counters.remove(c.id);
        moved.remove(c.id);
        holder.deliver(criteriaDeleted(c.id));
    }

    // Each update: times run out, another map come to, a group joined.
    private void watchFailures(uint elapsedMs)
    {
        clock += elapsedMs;
        if (runningTill.length)
        {
            const(AchievementCriteriaEntry)*[] late;
            foreach (id, till; runningTill)
                if (const c = env.clientData.achievementCriteria.lookup(id))
                    if (till <= clock || (c.failEvent == CriterionGuard.group && holder.inGroup))
                        late ~= c;
            foreach (c; late)
                forget(c);
        }
        const map = holder.state is null ? lastMap : holder.state.mapId;
        if (map == lastMap)
            return;
        lastMap = map;
        begun = null;
        foreach (c; index.byFailure.get(CriterionGuard.map, null))
            if (c.failAsset != map)
                forget(c);
    }

    /// Whether the player has earned `achievement`.
    bool has(uint achievement) const
    {
        return (achievement in earned) !is null;
    }

    // The player's side, and not yet earned.
    private bool mayCount(uint achievement)
    {
        import dmangos.world.data.clientdata : Team;

        if (achievement in earned)
            return false;
        const a = env.clientData.achievements.lookup(achievement);
        if (a is null || a.faction < 0)
            return a !is null;
        const team = env.clientData.teamForRace(holder.state.race);
        return (a.faction == 0) == (team == Team.horde);
    }

    // Whether criterion `c`'s conditions hold for a count `on` (none: true).
    private bool meets(const(AchievementCriteriaEntry)* c, CountedOn on)
    {
        if (const conditions = c.id in env.worldData.criterionConditions)
            foreach (k; *conditions)
                if (!(k.type == 11 || k.type == 18 ? scripted(c.id, on) : meets(k, on)))
                    return false;
        // (without its condition a title's criterion asks nothing)
        return c.type != CriteriaType.holdsTitle || c.id in env.worldData.criterionConditions;
    }

    // A condition for a script (kinds 11 and 18) of criterion `criterion`: a dungeon copy's script answers it, a
    // battleground's rules, or `feats`.
    private bool scripted(uint criterion, CountedOn on)
    {
        import dmangos.world.character.feats : featHolds, isFeat;

        auto map = holder.currentMap;
        if (map is null || map.world is null)
            return false;
        if (isFeat(criterion))
            return featHolds(criterion, holder.state, map, on);
        const entry = env.clientData.maps.lookup(map.id);
        if (entry is null || !entry.isDungeon)
            return map.world.battlegroundFeat(map, criterion, holder.state.guid);
        auto script = map.world.instanceScript(map.instanceId);
        return script !is null && script.conditionFor(criterion, holder.state.guid);
    }

    // ditto, one condition (TrinityCore's `AchievementCriteriaData::Meets`); a kind not judged here: false.
    private bool meets(const CriterionCondition k, CountedOn on)
    {
        import dmangos.world.data.clientdata : Team;

        auto player = holder.state;
        auto target = on.target;
        auto other = target && target.kind == UnitKind.player ? target.session.state : null;
        switch (k.type)
        {
        case 0: // none
            return true;
        case 1: // the target a creature of this entry (in a heroic or 25-player copy its normal one is named)
            import dmangos.world.creatures.factory : commonEntry;

            return target && target.kind == UnitKind.creature && (target.creature.template_.entry == k.value1
                || commonEntry(env.worldData, target.creature) == k.value1);
        case 2, 21: // the target's (the player's) class and race (0: any)
            auto who = k.type == 2 ? other : player;
            return who !is null && (!k.value1 || who.classId == k.value1) && (!k.value2 || who.race == k.value2);
        case 3: // the target a player at no more than this share of its health
            return other !is null && target.healthPercent <= k.value1;
        case 4: // the target a dead player, of the player's side or (0) not
            return other !is null && !target.alive && (env.clientData.teamForRace(other.race)
                == env.clientData.teamForRace(player.race)) == (k.value1 != 0);
        case 5, 7: // the player's (the target's) aura of this spell, with this effect
            auto set = k.type == 5 ? &player.auras : (target ? target.auraSet : null);
            if (set !is null)
                foreach (aura; set.list)
                    if (aura.spell.id == k.value1 && (aura.effects & (1 << k.value2)))
                        return true;
            return false;
        case 6: // the player in this zone or area
            return player.zone == k.value1 || player.area == k.value1;
        case 8: // the value counted against this one, by the comparison of `value2`
            return k.value2 == 0 ? on.value == k.value1 : k.value2 == 1 ? on.value > k.value1
                : k.value2 == 2 ? on.value < k.value1 : k.value2 == 3 ? on.value >= k.value1
                : k.value2 == 4 && on.value <= k.value1;
        case 9: // the target of this level or above
            return target && target.fighter.level >= k.value1;
        case 10: // the target a player of this gender
            return other !is null && other.gender == k.value1;
        case 12: // the map of this difficulty or above (a raid's size its own: 1 and 3 are 25-player)
            auto map = holder.currentMap;
            if (map is null)
                return false;
            const entry = env.clientData.maps.lookup(map.id);
            if (entry !is null && entry.isRaid && (k.value1 & 1) != (map.difficulty & 1)) // (its size)
                return false;
            return map.difficulty >= k.value1;
        case 13: // no more than this many players on the map
            auto map = holder.currentMap;
            return map !is null && map.playersNow().length <= k.value1;
        case 14: // the target a player of this team (67 the Horde, 469 the Alliance)
            return other !is null && (env.clientData.teamForRace(other.race) == Team.horde ? 67 : 469) == k.value1;
        case 15: // the player at least this drunk
            return player.drunkenState >= k.value1;
        case 16: // this holiday is on
            const active = env.worldData.npcs.conditions.holidayActive;
            return active !is null && active(k.value1);
        case 17: // the value counted (the losers' score) between these two
            return on.value >= k.value1 && on.value <= k.value2;
        case 19: // an item of this level and quality or above
            return on.itemLevel >= k.value1 && on.itemQuality >= k.value2;
        case 20: // the player on this map
            return player.mapId == k.value1;
        case 23: // this title known
            const title = env.clientData.charTitles.lookup(k.value1);
            return title !is null && holder.knowsTitle(title.bitIndex);
        default: // a birthday...: not judged
            return false;
        }
    }

    // A criterion's counter set (never lowered); whether it moved.
    private bool progress(const(AchievementCriteriaEntry)* c, ulong value, bool announce)
    {
        import dmangos.protocol.achievement : criteriaUpdate;

        const old = counters.get(c.id, 0);
        if (value <= old)
            return false;
        // (a counter past what is needed shows no more; a statistic's counts on)
        if (old >= needed(c) && c.achievement !in index.statistics)
            return false;
        const now = env.unixTime;
        counters[c.id] = value;
        moved[c.id] = cast(uint) now;
        auto player = holder.state;
        env.worldDatabase.saveCriterion(player.lowGuid, c.id, value, cast(uint) now);
        const timed = c.id in runningTill;
        const elapsed = timed is null ? 0 : cast(uint)(c.timerTime - max(0, *timed - clock) / 1000);
        if (announce)
            holder.deliver(criteriaUpdate(player.guid, CriterionProgress(c.id, value, packedTime(now), elapsed,
                timed && value >= needed(c))));
        if (timed && value >= needed(c))
            runningTill.remove(c.id);
        return true;
    }

    // The achievements whose criteria moved, earned if they are met; then those that count them.
    private void settle(bool[uint] touched, bool announce)
    {
        import dmangos.protocol.achievement : achievementEarned;

        while (touched.length)
        {
            bool[uint] next;
            foreach (ref a; index.earnable)
            {
                const counts = a.sharesCriteria ? a.sharesCriteria : a.id;
                if ((counts !in touched && a.id !in touched) || a.id in earned || !mayCount(a.id) || !met(a))
                    continue;
                const now = env.unixTime;
                earned[a.id] = cast(uint) now;
                auto player = holder.state;
                env.worldDatabase.saveAchievement(player.lowGuid, a.id, cast(uint) now);
                if (announce)
                    holder.toSelfAndWatchers(achievementEarned(player.guid, a.id, packedTime(now)));
                holder.achievementRewarded(a.id);
                // Those that count this one (type 8).
                foreach (c; index.byType.get(CriteriaType.completeAchievement, null))
                    if (c.asset == a.id && mayCount(c.achievement) && progress(c, 1, announce))
                        next[c.achievement] = true;
            }
            touched = next;
        }
    }

    private bool met(const(AchievementEntry)* a)
    {
        const criteria = index.criteriaOf(a);
        if (criteria.length == 0)
            return false;
        if (a.flags & achievementSum) // (each of its criteria names the whole number)
        {
            ulong sum;
            foreach (c; criteria)
                sum += counters.get(c.id, 0);
            return sum >= needed(criteria[0]);
        }
        size_t done;
        foreach (c; criteria)
            if (counters.get(c.id, 0) >= needed(c))
                ++done;
        return done >= (a.minimumCriteria ? a.minimumCriteria : criteria.length);
    }

    // `criteria` of those the player's state decides.
    private void scan(const(AchievementCriteriaEntry*)[] criteria, bool announce)
    {
        auto player = holder.state;
        if (player is null)
            return;
        bool[uint] touched;
        questCount = questCount.max;
        skillLineSpells = null;
        questsByZone = null;
        itemsOwned = null;
        foreach (c; criteria)
        {
            // (most are for what the player has not begun: the cheapest question first)
            const value = stateOf(player, c);
            if (value && value > counters.get(c.id, 0) && mayCount(c.achievement) && meets(c, wornFor(player, c))
                    && progress(c, value, announce))
                touched[c.achievement] = true;
        }
        if (!announce) // at login, those met already but not yet earned
            foreach (ref a; index.earnable)
                touched[a.id] = true;
        settle(touched, announce);
    }

    // What a criterion of the player's state is judged on: the item worn in its slot, for one about a slot.
    private CountedOn wornFor(PlayerState player, const(AchievementCriteriaEntry)* c)
    {
        CountedOn on;
        if (c.type == CriteriaType.equipInSlot)
            if (const item = worn(player, c.asset))
            {
                on.itemLevel = item.proto.details.itemLevel;
                on.itemQuality = item.proto.details.quality;
            }
        return on;
    }

    // The item worn in slot `slot`, if any.
    private static auto worn(PlayerState player, uint slot)
    {
        import dmangos.world.core.defines : equipmentSlotEnd;

        const item = player.inventory is null || slot >= equipmentSlotEnd ? null
            : player.inventory.equipped(cast(ubyte) slot);
        return item is null || item.proto is null ? null : item;
    }

    // How many of item `entry` the player carries or has banked.
    private uint owned(PlayerState player, uint entry)
    {
        import dmangos.world.character.inventory : Item;

        if (player.inventory is null)
            return 0;
        if (itemsOwned is null)
        {
            itemsOwned[0] = 0; // (counted)
            player.inventory.countWhere((const Item item) { itemsOwned[item.entry] += item.count; return false; },
                inBank: true);
        }
        return itemsOwned.get(entry, 0);
    }

    // What the player's state gives a criterion's counter.
    private ulong stateOf(PlayerState player, const(AchievementCriteriaEntry)* c)
    {
        final switch (cast(CriteriaType) c.type)
        {
        case CriteriaType.killCreature, CriteriaType.castSpell, CriteriaType.useItem, CriteriaType.lootItem,
                CriteriaType.doEmote, CriteriaType.useGameObject, CriteriaType.beSpellTarget, CriteriaType.gainAura,
                CriteriaType.fishInGameObject, CriteriaType.castSpell2, CriteriaType.completeBattleground,
                CriteriaType.winArena, CriteriaType.honorableKillAtArea, CriteriaType.honorableKillClass,
                CriteriaType.honorableKillRace, CriteriaType.loseDuel, CriteriaType.winBattleground,
                CriteriaType.winRatedArena, CriteriaType.honorableKill, CriteriaType.killingBlows, CriteriaType.winDuel,
                CriteriaType.damageDone, CriteriaType.healingDone, CriteriaType.dailyQuestDays, CriteriaType.dailyQuests,
                CriteriaType.surviveFall, CriteriaType.battlegroundObjective, CriteriaType.visitBarber,
                CriteriaType.rollNeed, CriteriaType.rollGreed, CriteriaType.questMoney, CriteriaType.lootMoney,
                CriteriaType.specialKill, CriteriaType.lootFrom, CriteriaType.dungeonStrangers:
            return 0; // (counted as they happen)
        case CriteriaType.personalRating:
            return ownRating(player, c.asset);
        case CriteriaType.bankSlots:
            return player.inventory is null ? 0 : player.inventory.bankBagSlots;
        case CriteriaType.equipInSlot:
            return worn(player, c.asset) !is null ? 1 : 0;
        case CriteriaType.holdsTitle:
            return 1; // (its condition says)
        case CriteriaType.achievementPoints:
            return pointsEarned() >= manyPoints ? 1 : 0;
        case CriteriaType.reachLevel:
            return player.level;
        case CriteriaType.reachSkillLevel:
            return player.skillRank(c.asset);
        case CriteriaType.completeAchievement:
            return has(c.asset) ? 1 : 0;
        case CriteriaType.completeQuestCount:
            if (questCount == questCount.max)
                questCount = player.questsRewarded().length;
            return questCount;
        case CriteriaType.completeQuest:
            return questRewarded(player, c.asset) ? 1 : 0;
        case CriteriaType.learnSpell:
            return player.knowsSpell(c.asset) ? 1 : 0;
        case CriteriaType.ownItem: // (each received is counted too, and the counter never falls as they are spent)
            return owned(player, c.asset);
        case CriteriaType.gainReputation:
            return player.reputation is null ? 0 : cast(ulong) max(0, player.reputation.standingWith(c.asset));
        case CriteriaType.exaltedReputations:
            return exalted(player);
        case CriteriaType.learnSkillLevel:
            return player.skillValue(c.asset)[1] / 75;
        case CriteriaType.learnSkillLineSpells, CriteriaType.learnSkillLineRecipes:
            if (const known = c.asset in skillLineSpells)
                return *known;
            ulong n;
            foreach (spell; player.spells)
                foreach (ability; env.clientData.abilitiesForSpell(spell))
                    if (ability.skillId == c.asset)
                    {
                        ++n;
                        break;
                    }
            skillLineSpells[c.asset] = n;
            return n;
        case CriteriaType.completeQuestsInZone:
            if (questsByZone is null)
            {
                questsByZone[0] = 0; // (counted)
                foreach (id; player.questsRewarded())
                    if (const q = env.worldData.quests.quest(id))
                        ++questsByZone[q.zoneOrSort];
            }
            return questsByZone.get(cast(int) c.asset, 0);
        case CriteriaType.equipItem:
        {
            import dmangos.world.core.defines : equipmentSlotEnd;

            if (player.inventory !is null)
                foreach (ubyte slot; 0 .. equipmentSlotEnd)
                    if (const item = player.inventory.equipped(slot))
                        if (item.proto !is null && item.proto.entry == c.asset)
                            return 1;
            return 0;
        }
        case CriteriaType.exploreArea:
            return explored(player, c.asset) ? 1 : 0;
        case CriteriaType.honorableKills:
            static if (isWotlk)
            {
                import dmangos.world.objects.updatefields : PLAYER_FIELD_LIFETIME_HONORABLE_KILLS;

                return cast(uint) player.values.get!PLAYER_FIELD_LIFETIME_HONORABLE_KILLS;
            }
            else
                return 0;
        }
    }

    /**
     * Whether the player explored an area of world map piece `overlay` (WorldMapOverlay.dbc), by the areas' explore
     * flags (`PLAYER_EXPLORED_ZONES_1`'s bits: TrinityCore 3.3.5's `ACHIEVEMENT_CRITERIA_TYPE_EXPLORE_AREA`).
     */
    private bool explored(PlayerState player, uint overlay)
    {
        const piece = env.clientData.worldMapOverlays.lookup(overlay);
        if (piece is null)
            return false;
        foreach (id; piece.areas)
            if (id)
                if (const area = env.clientData.areas.lookup(id))
                    if (player.values.explored(area.exploreFlag))
                        return true;
        return false;
    }

    // The player's own rating in its arena team of `size` (2, 3 or 5) players.
    private static uint ownRating(PlayerState player, uint size)
    {
        static if (isWotlk)
        {
            import dmangos.world.objects.updatefields : PLAYER_FIELD_ARENA_TEAM_INFO_1_1;
            import dmangos.world.social.arenateam : ArenaTeamInfo, arenaTeamInfoFields;

            const at = (size == 2 ? 0 : size == 3 ? 1 : 2) * arenaTeamInfoFields;
            if (player.values.get!PLAYER_FIELD_ARENA_TEAM_INFO_1_1(at + ArenaTeamInfo.id))
                return player.values.get!PLAYER_FIELD_ARENA_TEAM_INFO_1_1(at + ArenaTeamInfo.personalRating);
        }
        return 0;
    }

    // The points of what is earned.
    private uint pointsEarned()
    {
        uint points;
        foreach (id, _; earned)
            if (const a = env.clientData.achievements.lookup(id))
                points += a.points;
        return points;
    }

    private static bool questRewarded(PlayerState player, uint quest)
    {
        if (quest in player.data.rewardedQuests)
            return true;
        if (auto q = quest in player.questStatus)
            return q.rewarded;
        return false;
    }

    // The factions at exalted (42,000 standing and above).
    private ulong exalted(PlayerState player)
    {
        enum int exaltedStanding = 42_000;
        if (player.reputation is null)
            return 0;
        ulong n;
        foreach (ref f; env.clientData.factions.rows)
            if (f.reputationListId >= 0 && player.reputation.standingWith(&f) >= exaltedStanding)
                ++n;
        return n;
    }
}

unittest
{
    import std.datetime.systime : SysTime;
    import std.datetime.date : DateTime;

    const t = SysTime(DateTime(2026, 12, 6, 5, 30, 0)).toUnixTime;
    const bits = packedTime(t);
    assert(bits >> 24 == 26 && ((bits >> 20) & 0xF) == 11 && ((bits >> 14) & 0x3F) == 5);
    assert(((bits >> 6) & 0x1F) == 5 && (bits & 0x3F) == 30);
}

/// Two worlds' client data, in either order, each its own index (the audit of 2026-12-06).
unittest
{
    import dmangos.world.data.clientdata : ClientData;

    auto first = new ClientData, second = new ClientData;
    auto a = Achievements.indexFor(first), b = Achievements.indexFor(second);
    assert(a !is b && Achievements.indexFor(first) is a && Achievements.indexFor(second) is b);
}
