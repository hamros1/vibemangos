/**
 * Quests: the quest templates, who starts and who ends each, and a character's progress in them.
 *
 * `QuestData` is `quest_template` (the columns this server uses), `creature_questrelation` (the
 * starters) and `creature_involvedrelation` (the enders), with what loading works out (`link`): which
 * quests lead to which (`prevQuests`), the exclusive groups, and the special flags (an item to
 * deliver, a creature to kill). `QuestStatus` is one character's `character_queststatus` row.
 */
module dmangos.world.character.quests;

import std.algorithm.searching : count;

import dmangos.clientversion : byVersion, isTbc;
import dmangos.clientversion : isWotlk;
import dmangos.rules : rules;
import dmangos.mysql : MySqlConnection;
import dmangos.protocol.updatefields : PLAYER_QUEST_LOG_1_1;
import dmangos.world.social.dungeonfinder : DungeonFinderData;
public import dmangos.protocol.quest : questFlagAutoAccept, questFlagAutoRewarded, questFlagHiddenRewards,
    questFlagNoMoneyForXp, questFlagPartyAccept, questFlagSharable, questFlagStayAlive, questObjectives,
    questReputations, questRewardChoices, questRewards;

/// Quests a quest log holds (2.4.3: 25, CMaNGOS-tbc `MAX_QUEST_LOG_SIZE`).
enum uint maxQuestLogSize = byVersion!(20, 25, 25);

/**
 * A quest log slot's words in `PLAYER_QUEST_LOG_*`. 1.12 has 3: the quest, its counters (6 bits each) with its
 * state in the high byte, and its timer. 2.4.3 has 4 (CMaNGOS-tbc `QuestSlotOffsets`): the quest, its state, its
 * counters (a byte each), and its timer.
 */
enum uint questLogStride = byVersion!(3, 4, 5);
/// ditto: the word of each, from the slot's first (3.3.5a's counters take two words, 16 bits each: its quest log
/// fields, `PlayerQuestLogEntry` in the client's decompilation)
enum uint questSlotQuest = 0, questSlotState = 1, questSlotCounters = byVersion!(1, 2, 2),
    questSlotTimer = byVersion!(2, 3, 4);
/// ditto: a counter's width, and where the state's bits (complete 1, failed 2) are in its word
enum uint questCounterBits = byVersion!(6, 8, 16), questStateShift = byVersion!(24, 0, 0);

/// Where a slot's counter `i` is: its word, from the slot's first, and its shift in that word.
uint questCounterWord(size_t i) pure nothrow @nogc @safe
{
    return cast(uint)(questSlotCounters + i * questCounterBits / 32);
}

/// ditto
uint questCounterShift(size_t i) pure nothrow @nogc @safe
{
    return cast(uint)(i * questCounterBits % 32);
}

/// The update field of `slot`'s word `word` (`questSlotQuest`, ...).
uint questLogField(uint slot, uint word) pure nothrow @nogc @safe
{
    return PLAYER_QUEST_LOG_1_1 + questLogStride * slot + word;
}

/// Where a character stands with a quest.
enum QuestState : ubyte
{
    none = 0,
    complete = 1,
    unavailable = 2,
    incomplete = 3,
    available = 4,
    failed = 5,
}

/// Bits in `quest_spawn_phase.visible_states`. One state describes the current quest attempt.
enum QuestPhaseState : ubyte
{
    inactive = 1,
    active = 2,
    complete = 4,
    rewarded = 8,
    failed = 16,
    all = 31,
}

/**
 * A spell an area (a zone, or an area in one) gives (`automatic`: its aura while the rule holds) or allows: by the progress
 * of two quests (`QuestPhaseState` bits), the player's race (a mask of `1 << (race - 1)`, 0 any) and gender (2 either),
 * another aura (`auraSpell` held; below 0, not held) and a condition (`conditions`, 0 none).
 */
struct AreaSpell
{
    uint spell;
    uint area;
    uint questStart;
    ubyte questStartStates;
    uint questEnd;
    ubyte questEndStates;
    uint condition;
    int auraSpell;
    uint raceMask;
    ubyte gender;
    bool automatic;
}

/// The `QuestPhaseState` of a quest's progress (`null`: never taken); a rewarded repeatable is complete again.
QuestPhaseState questPhaseState(const(QuestStatus)* progress, bool repeatable = false)
{
    if (progress is null)
        return QuestPhaseState.inactive;
    if (progress.status == QuestState.incomplete)
        return QuestPhaseState.active;
    if (progress.status == QuestState.failed)
        return QuestPhaseState.failed;
    if (progress.status == QuestState.complete && (!progress.rewarded || repeatable))
        return QuestPhaseState.complete;
    return progress.rewarded ? QuestPhaseState.rewarded : QuestPhaseState.inactive;
}

struct QuestSpawnPhase
{
    uint quest;
    ubyte visibleStates;
    bool repeatable;

    bool allows(const(QuestStatus)* progress) const
    {
        return (visibleStates & questPhaseState(progress, repeatable)) != 0;
    }
}

/// The mark over a quest giver's head (2.4.3 put a daily's blue "!" at 5 and moved the rest up: CMaNGOS-tbc
/// `QuestDef.h`; the order, which `dialogStatus` relies on, is kept).
enum DialogStatus : ubyte
{
    none = 0,
    unavailable = 1,
    chat = 2,
    incomplete = 3,
    rewardRep = 4,
    availableRep = byVersion!(4, 5, 5), /// 2.4.3's daily's blue "!" (1.12: none, as `rewardRep`)
    available = byVersion!(5, 6, 6),
    rewardOld = byVersion!(6, 7, 7), /// the yellow "?" without the minimap's dot
    reward2 = byVersion!(7, 8, 8),   /// the yellow "?" with it
}

/// Bits of the `QuestFlags` column.
/// 2.4.3's `QUEST_FLAGS_DAILY`.
enum uint questFlagDaily = 0x1000;
/// 2.4.3: the dailies a player may do in a day (CMaNGOS-tbc `PLAYER_MAX_DAILY_QUESTS`).
enum uint maxDailyQuests = 25;

/**
 * 2.4.3: the day a daily quest done at `unixTime` counts for: days begin at 6 o'clock (CMaNGOS-tbc's daily reset
 * hour). A daily done keeps its day in its status's `timer` (`QuestStatus`), which a rewarded quest has no use for.
 */
long dailyDay(long unixTime) pure nothrow @nogc @safe
{
    return (unixTime - dailyResetHour * 3600) / 86_400;
}

private enum long dailyResetHour = 6;

/// When daily day `day` (`dailyDay`) begins, in Unix time.
long dailyDayStart(long day) pure nothrow @nogc @safe
{
    return day * 86_400 + dailyResetHour * 3600;
}

/// The seconds from `unixTime` until the next day of daily quests begins.
uint secondsToDailyReset(long unixTime) pure nothrow @nogc @safe
{
    return cast(uint)(86_400 - (unixTime - dailyResetHour * 3600) % 86_400);
}

/// 3.3.5a's `QUEST_FLAGS_WEEKLY`: once a week.
enum uint questFlagWeekly = 0x8000;

/**
 * 3.3.5a: the week a weekly quest done at `unixTime` counts for: weeks begin on Wednesday at the daily reset hour
 * (TrinityCore 3.3.5's default reset day: the cores' estimate). Day 0 of `dailyDay` is a Thursday.
 */
long weeklyWeek(long unixTime) pure nothrow @nogc @safe
{
    return (dailyDay(unixTime) + 1) / 7;
}

/**
 * 3.3.5a: the year a holiday's quest done at `unixTime` counts for: it is given again at the next year's holiday. The
 * years turn on 10 January, when no holiday is on (the Feast of Winter Veil is over, the Lunar Festival to come).
 */
long festivalYear(long unixTime) @safe
{
    import std.datetime.systime : SysTime;
    import std.datetime.timezone : UTC;

    enum long daysPastNewYear = 9 * 86_400;
    return SysTime.fromUnixTime(unixTime - daysPastNewYear, UTC()).year;
}

unittest
{
    enum long christmas = 1_797_120_000 + 8 * 86_400, newYear = christmas + 12 * 86_400; // (2026-12-21, 2027-01-02)
    assert(festivalYear(christmas) == 2026 && festivalYear(newYear) == 2026);
    assert(festivalYear(newYear + 30 * 86_400) == 2027, "the Lunar Festival is the new year's");
}

unittest
{
    enum long wednesday = 20_000L * 86_400 + 6 * 3600 + 5 * 86_400; // (day 20,000 is a Friday)
    assert(weeklyWeek(wednesday) == weeklyWeek(wednesday - 1) + 1);
    assert(weeklyWeek(wednesday + 6 * 86_400) == weeklyWeek(wednesday));
}

unittest
{
    enum long six = 20_000L * 86_400 + 6 * 3600;
    assert(secondsToDailyReset(six) == 86_400 && secondsToDailyReset(six - 1) == 1);
    assert(dailyDay(six) == dailyDay(six - 1) + 1);
}

/// Bits of the `SpecialFlags` column (some worked out at load).
enum uint specialRepeatable = 0x01, specialExplorationOrEvent = 0x02, specialDeliver = 0x08,
    specialKillOrCast = 0x20, specialTimed = 0x40;

/// Why a quest may not be taken (`SMSG_QUESTGIVER_QUEST_INVALID`).
/// The client has a message of its own for each (the 3.3.5a client's `OnQuestGiverQuestInvalid`, baaronz/decomp; the
/// same numbers in CMaNGOS-classic and -tbc's `INVALIDREASON_*`); any other is "you don't meet the requirements".
enum uint invalidDontHaveReq = 0, invalidLowLevel = 1, invalidWrongRace = 6, invalidAlreadyDone = 7,
    invalidOnlyOneTimed = 12, invalidAlreadyOn = 13;

/// A `quest_template` row.
struct Quest
{
    uint id;
    uint method;              /// `Method`: 0 completes itself
    int zoneOrSort;
    uint minLevel;
    uint maxLevel;            /// 0: any
    int questLevel;
    uint type;
    uint requiredClasses;
    uint requiredRaces;
    uint requiredSkill;
    uint requiredSkillValue;
    uint requiredCondition;
    uint repObjectiveFaction;
    uint repObjectiveValue;
    uint limitTime;
    uint questFlags;
    uint specialFlags;
    int prevQuestId;
    int nextQuestId;
    int exclusiveGroup;
    uint nextQuestInChain;
    uint srcItemId;
    uint srcItemCount;
    uint srcSpell;
    string title;
    string details;
    string objectives;
    string offerRewardText;
    string requestItemsText;
    string endText;
    string[questObjectives] objectiveText;
    uint[questObjectives] reqItemId;
    uint[questObjectives] reqItemCount;
    uint[questObjectives] reqSourceId;
    uint[questObjectives] reqSourceCount;
    int[questObjectives] reqCreatureOrGoId;   /// negative: a game object
    uint[questObjectives] reqCreatureOrGoCount;
    uint[questObjectives] reqSpellCast;
    uint[questRewardChoices] rewChoiceItemId;
    uint[questRewardChoices] rewChoiceItemCount;
    uint[questRewards] rewItemId;
    uint[questRewards] rewItemCount;
    int rewOrReqMoney;
    uint rewMoneyMaxLevel;
    uint rewXpDifficulty; /// 3.3.5a: which of `QuestXP.dbc`'s amounts for its level
    uint rewSpell;
    uint rewSpellCast;
    uint pointMapId;
    float pointX = 0, pointY = 0;
    uint pointOpt;
    uint[4] detailsEmote;
    uint[4] detailsEmoteDelay;
    uint incompleteEmote;
    uint incompleteEmoteDelay;
    uint completeEmote;
    uint completeEmoteDelay;
    uint[questReputations] rewRepFaction;   /// reputation for completing it, with these factions
    int[questReputations] rewRepValue;      /// ditto, so much
    uint requiredMinRepFaction;             /// taken only at this standing or above with this faction
    int requiredMinRepValue;                /// ditto
    uint requiredMaxRepFaction;             /// ... and below this one with this faction
    int requiredMaxRepValue;                /// ditto
    uint[4] offerRewardEmote;
    uint[4] offerRewardEmoteDelay;
    uint startScript;         /// `dbscripts_on_quest_start` when it is taken
    uint completeScript;      /// `dbscripts_on_quest_end` when it is rewarded
    uint rewMailTemplateId;   /// a letter (`MailTemplate.dbc`, items from `mail_loot_template`) after it is rewarded ...
    uint rewMailDelaySecs;    /// ... this many seconds after
    uint charTitleId;         /// 2.4.3's `CharTitleId`: the title it gives (`CharTitles.dbc`)
    uint rewHonorableKills;   /// 2.4.3: honor, this many honorable kills' worth at the player's level
    uint suggestedPlayers;    /// 2.4.3: the group size it suggests
    uint rewTalents;          /// 3.3.5a: the talent points it gives (the Death Knight's)

    // What loading works out (`QuestData.link`).
    int[] prevQuests;         /// quests that must be done first (negative: be on), from `PrevQuestId` and others' `NextQuestId`
    uint playersToKill;       /// 3.3.5a: players of the other side to kill in its zone (`quest_player_kills`), counted in `mobCount[0]`
    uint leadsTo;             /// 3.3.5a: the quest it only leads the way to (`quest_breadcrumb`), 0 if none
    uint[] leadIns;           /// 3.3.5a: the quests that only lead the way to it

    /// Whether it completes itself (`Method` 0).
    @property bool autoComplete() const pure nothrow @nogc @safe
    {
        return method == 0;
    }

    /// Whether it may be done again.
    @property bool repeatable() const pure nothrow @nogc @safe
    {
        return (specialFlags & specialRepeatable) != 0;
    }

    /// 2.4.3: whether it is a daily quest (`QUEST_FLAGS_DAILY`): once a day, 25 dailies a day.
    @property bool daily() const pure nothrow @nogc @safe
    {
        return isTbc && (questFlags & questFlagDaily) != 0;
    }

    /// 3.3.5a: whether it is a weekly quest (`QUEST_FLAGS_WEEKLY`): once a week (`weeklyWeek`).
    @property bool weekly() const pure nothrow @nogc @safe
    {
        return isWotlk && (questFlags & questFlagWeekly) != 0;
    }

    /// It asks for items.
    @property bool deliver() const pure nothrow @nogc @safe
    {
        return (specialFlags & specialDeliver) != 0;
    }

    /// It asks for creatures killed (or objects used).
    @property bool killOrCast() const pure nothrow @nogc @safe
    {
        return (specialFlags & specialKillOrCast) != 0;
    }

    /// How many reward items there are to choose from.
    uint rewChoiceCount() const pure nothrow @nogc @safe
    {
        return cast(uint) rewChoiceItemId[].count!(id => id != 0);
    }

    /// How many items it asks for.
    uint reqItemsCount() const pure nothrow @nogc @safe
    {
        return cast(uint) reqItemId[].count!(id => id != 0);
    }

    /// The quest's level, or (if it has none) the player's.
    uint levelFor(uint playerLevel) const pure nothrow @nogc @safe
    {
        return questLevel > 0 ? questLevel : playerLevel;
    }
}


/**
 * What the highest level adds to the quest's own money, its experience (`rewMoneyMaxLevel`) turned to money. 2.4.3 adds it
 * all: Fires Over Skettis, 4g 40s and 7g 59s, paid "11g 99s" at 70. 3.3.5a pays the larger of the two: Slaves to Saronite,
 * 7g 40s, paid 13g 23s at 80, its 22,050 experience alone (Wowpedia's "Experience point" and quest pages).
 */
uint moneyAddedAtCap(const ref Quest quest) pure nothrow @nogc @safe
{
    static if (isWotlk)
        if (quest.rewOrReqMoney > 0)
            return quest.rewMoneyMaxLevel > quest.rewOrReqMoney ? quest.rewMoneyMaxLevel - quest.rewOrReqMoney : 0;
    return quest.rewMoneyMaxLevel;
}

unittest
{
    Quest q = {rewOrReqMoney: 74_000, rewMoneyMaxLevel: 132_300};
    assert(q.rewOrReqMoney + moneyAddedAtCap(q) == byVersion!(206_300, 206_300, 132_300));
    q.rewMoneyMaxLevel = 60_000;
    assert(q.rewOrReqMoney + moneyAddedAtCap(q) == byVersion!(134_000, 134_000, 74_000));
    q.rewOrReqMoney = -500;
    assert(moneyAddedAtCap(q) == 60_000, "what a quest costs is paid apart");
}

/**
 * 3.3.5a: `base` experience at `playerLevel`: a tenth of it lost for each half level past five above the quest, down
 * to a tenth, and rounded (TrinityCore 3.3.5 `Quest::GetXPReward`, `RoundXPValue`).
 */
uint scaledQuestXp(uint base, uint questLevel, uint playerLevel) pure nothrow @nogc @safe
{
    int tenths = 2 * (int(questLevel) - int(playerLevel)) + 20;
    tenths = tenths < 1 ? 1 : tenths > 10 ? 10 : tenths;
    const xp = tenths * base / 10;
    return xp <= 100 ? 5 * ((xp + 2) / 5) : xp <= 500 ? 10 * ((xp + 5) / 10) : xp <= 1000 ? 25 * ((xp + 12) / 25)
        : 50 * ((xp + 25) / 50);
}

unittest
{
    // QuestXP.dbc's level 80 difficulty 5.
    assert(scaledQuestXp(22_050, 80, 80) == 22_050 && scaledQuestXp(22_050, 80, 70) == 22_050);
    assert(scaledQuestXp(22_050, 70, 75) == 22_050 && scaledQuestXp(22_050, 70, 76) == 17_650, "80% six levels above");
    assert(scaledQuestXp(22_050, 60, 80) == 2_200 && scaledQuestXp(0, 80, 80) == 0);
}

/**
 * The experience for turning the quest in at `playerLevel` (quest rate 1).
 *
 * A quest's full experience is its money at the highest level over 0.6: that money is 60% of the experience in
 * copper (`RewMoneyMaxLevel`, as 1.12's quest data has it; Wowpedia's pre-4.0 quest pages: Shipment to Stormwind,
 * 800 XP "or 4s 80c at max level"). Classic Era's QuestXP table holds the same values for most quests, but rounds a
 * fifth of them differently (Bounty on Garrick Padfoot: 340 in 1.12, 335 in the table): the 1.12 values win
 * (docs/FORMULAS.md, "Quest experience").
 *
 * Five levels above the quest the experience falls to 80%, 60%, 40%, 20%, and 10% from ten levels above, rounded to
 * fives (Wowpedia "Experience point", "Quest XP"). A quest of no level (-1 or 0) is of the player's. 3.3.5a's quests
 * with an experience difficulty read `questXpTable` (the world's `WorldData.questXpTable`).
 */
uint questXp(const ref Quest quest, uint playerLevel, const(uint[10])[] questXpTable = null) nothrow @nogc
{
    import std.math : round;

    static if (isWotlk)
        if (quest.rewXpDifficulty)
        {
            const level = quest.levelFor(playerLevel);
            return level < questXpTable.length && quest.rewXpDifficulty < 10
                ? scaledQuestXp(questXpTable[level][quest.rewXpDifficulty], level, playerLevel) : 0;
        }
    if (quest.rewMoneyMaxLevel == 0)
        return 0;
    const qLevel = quest.levelFor(playerLevel);
    // 2.4.3: a quest above 60 is worth less of its money at the cap: 1.2, 2.4, 3.6, 4.8, and 6.0 from 65
    // (CMaNGOS-tbc `Quest::XPValue`)
    static immutable double[5] outlandDivisors = [1.2, 2.4, 3.6, 4.8, 6.0];
    const divisor = rules.questMoneyDividedAbove && qLevel > rules.questMoneyDividedAbove
        ? outlandDivisors[qLevel >= 65 ? 4 : qLevel - 61] : 0.6;
    const full = round(quest.rewMoneyMaxLevel / divisor);
    if (playerLevel <= qLevel + 5)
        return cast(uint) full;
    static immutable double[5] reduced = [0.8, 0.6, 0.4, 0.2, 0.1];
    const over = playerLevel - qLevel - 6;
    return cast(uint)(round(full * reduced[over < 4 ? over : 4] / 5) * 5);
}

/// A character's progress in a quest (a `character_queststatus` row).
struct QuestStatus
{
    uint quest;
    QuestState status;
    bool rewarded;
    bool explored;
    long timer;
    uint[questObjectives] mobCount;
    uint[questObjectives] itemCount;
    bool changed;             /// to be saved
}

/// A `questgiver_greeting` row: what heads a quest giver's list of quests, and its emote.
struct QuestGreeting
{
    string text;
    uint emote;
    uint emoteDelay;
}

/// The quests and their givers.
final class QuestData
{
    Quest[uint] quests;
    /// 3.3.5a's random dungeons' reward quests (`dungeon_finder_reward`)
    DungeonFinderData dungeonFinder;
    uint[][uint] creatureStarts;   /// creature entry -> quests it gives (`creature_questrelation`)
    uint[][uint] gameObjectStarts; /// game object entry -> quests it gives (`gameobject_questrelation`)
    uint[][uint] gameObjectEnds;   /// ... and takes back (`gameobject_involvedrelation`)
    uint[uint] triggerQuests;      /// area trigger -> the quest whose place it is (`areatrigger_involvedrelation`)
    QuestGreeting[ulong] greetings; /// `questgiver_greeting`: (type << 32 | entry) -> the quest list's text

    /// A quest giver's greeting, for a creature (`gameObject` false) or game object of `entry`; null if none.
    const(QuestGreeting)* greetingOf(uint entry, bool gameObject) const
    {
        return ((ulong(gameObject ? 1 : 0) << 32) | entry) in greetings;
    }
    uint[][uint] creatureEnds;     /// creature entry -> quests it takes back (`creature_involvedrelation`)
    uint[][int] exclusiveGroups;   /// `ExclusiveGroup` -> its quests

    /// Loads a complete quest catalog before it replaces the version workers currently use.
    static QuestData load(MySqlConnection world, const(uint[10])[] questXpTable = null)
    {
        auto data = new QuestData;
        data.dungeonFinder = DungeonFinderData.load(world);
        foreach (row; world.queryAs!(QuestRow, questQuery)())
            data.quests[row.id] = row.toQuest();
        foreach (row; world.query!"SELECT creature_def_id, quest_id FROM quest_starter_creature"())
            data.creatureStarts[row.get!uint(0)] ~= row.get!uint(1);
        foreach (row; world.query!"SELECT creature_def_id, quest_id FROM quest_finisher_creature"())
            data.creatureEnds[row.get!uint(0)] ~= row.get!uint(1);
        foreach (row; world.query!"SELECT gameobject_def_id, quest_id FROM quest_starter_gameobject"())
            data.gameObjectStarts[row.get!uint(0)] ~= row.get!uint(1);
        foreach (row; world.query!"SELECT gameobject_def_id, quest_id FROM quest_finisher_gameobject"())
            data.gameObjectEnds[row.get!uint(0)] ~= row.get!uint(1);
        foreach (row; world.query!"SELECT giver_id, giver_type, IFNULL(text, ''), emote_id, emote_delay FROM quest_giver_greeting"())
            data.greetings[(ulong(row.get!uint(1)) << 32) | row.get!uint(0)] = QuestGreeting(row.get!string(2).idup,
                row.get!uint(3), row.get!uint(4));
        foreach (row; world.query!"SELECT area_trigger_id, quest_id FROM quest_area_trigger"())
            data.triggerQuests[row.get!uint(0)] = row.get!uint(1);
        static if (isWotlk)
            foreach (row; world.query!"SELECT quest_id, leads_to_quest_id FROM quest_breadcrumb"())
                if (auto lead = row.get!uint(0) in data.quests)
                    lead.leadsTo = row.get!uint(1);
        static if (isWotlk)
            foreach (row; world.query!"SELECT quest_id, kills FROM quest_player_kills"())
                if (auto hunt = row.get!uint(0) in data.quests)
                    hunt.playersToKill = row.get!uint(1);
        data.link();
        static if (isWotlk)
            data.payForExperience(questXpTable);
        return data;
    }

    /// The quest, or null.
    const(Quest)* quest(uint id) const
    {
        return id in quests;
    }

    /// Whether an objective of some quest is the game object `entry`.
    bool namesGameObject(uint entry) const
    {
        foreach (ref q; quests)
            foreach (target; q.reqCreatureOrGoId)
                if (target == -cast(int) entry)
                    return true;
        return false;
    }

    /// Loading's second pass: the special flags, the previous quests, the exclusive groups.
    void link()
    {
        foreach (ref q; quests)
        {
            foreach (i; 0 .. questObjectives)
            {
                if (q.reqItemId[i] && q.reqItemCount[i])
                    q.specialFlags |= specialDeliver;
                if (q.reqCreatureOrGoId[i] && q.reqCreatureOrGoCount[i])
                    q.specialFlags |= specialKillOrCast;
            }
            if (q.limitTime)
                q.specialFlags |= specialTimed;
        }
        foreach (id, ref q; quests)
        {
            if (q.prevQuestId && (q.prevQuestId < 0 ? -q.prevQuestId : q.prevQuestId) in quests)
                q.prevQuests ~= q.prevQuestId;
            if (q.nextQuestId)
                if (auto next = (q.nextQuestId < 0 ? -q.nextQuestId : q.nextQuestId) in quests)
                    next.prevQuests ~= q.nextQuestId < 0 ? -cast(int) id : cast(int) id;
            if (q.exclusiveGroup)
                exclusiveGroups[q.exclusiveGroup] ~= id;
            if (q.leadsTo)
                if (auto target = q.leadsTo in quests)
                    target.leadIns ~= id;
        }
    }

    /**
     * 3.3.5a: a quest's money for its experience at the highest level is six copper for each point (`questXpTable`, the
     * client's QuestXP.dbc), of a quest of no level level 80's; none for a quest so marked. The world's own column has the
     * right amount for the newest quests only.
     */
    void payForExperience(const(uint[10])[] questXpTable)
    {
        enum uint copperPerPoint = 6, highestLevel = 80;
        if (questXpTable is null)
            return;
        foreach (ref q; quests)
        {
            if (q.questFlags & questFlagNoMoneyForXp)
                q.rewMoneyMaxLevel = 0;
            else if (q.rewXpDifficulty && q.rewXpDifficulty < 10)
            {
                const level = q.questLevel > 0 ? q.questLevel : highestLevel;
                if (level < questXpTable.length)
                    q.rewMoneyMaxLevel = copperPerPoint * questXpTable[level][q.rewXpDifficulty];
            }
        }
    }
}

/// The `quest_template` columns `QuestRow` holds, in its order.
enum questQuery = "SELECT id, method, zone_or_sort, min_level, max_level, quest_level, type, required_classes, "
    ~ "required_races, required_skill, required_skill_value, required_condition, reputation_objective_faction, reputation_objective_value, "
    ~ "time_limit_seconds, quest_flags, special_flags, prev_quest_id, next_quest_id, exclusive_group, next_quest_in_chain, source_item_id, "
    ~ "source_item_count, source_spell, IFNULL(title, ''), IFNULL(details, ''), IFNULL(objectives, ''), "
    ~ "IFNULL(offer_reward_text, ''), IFNULL(request_items_text, ''), IFNULL(end_text, ''), IFNULL(objective_text_1, ''), "
    ~ "IFNULL(objective_text_2, ''), IFNULL(objective_text_3, ''), IFNULL(objective_text_4, ''), required_item_id_1, required_item_id_2, "
    ~ "required_item_id_3, required_item_id_4, required_item_count_1, required_item_count_2, required_item_count_3, required_item_count_4, required_source_id_1, "
    ~ "required_source_id_2, required_source_id_3, required_source_id_4, required_source_count_1, required_source_count_2, required_source_count_3, required_source_count_4, "
    ~ "required_npc_or_gameobject_1, required_npc_or_gameobject_2, required_npc_or_gameobject_3, required_npc_or_gameobject_4, required_npc_or_gameobject_count_1, "
    ~ "required_npc_or_gameobject_count_2, required_npc_or_gameobject_count_3, required_npc_or_gameobject_count_4, required_spell_cast_1, required_spell_cast_2, "
    ~ "required_spell_cast_3, required_spell_cast_4, reward_choice_item_id_1, reward_choice_item_id_2, reward_choice_item_id_3, reward_choice_item_id_4, "
    ~ "reward_choice_item_id_5, reward_choice_item_id_6, reward_choice_item_count_1, reward_choice_item_count_2, reward_choice_item_count_3, "
    ~ "reward_choice_item_count_4, reward_choice_item_count_5, reward_choice_item_count_6, reward_item_id_1, reward_item_id_2, reward_item_id_3, reward_item_id_4, "
    ~ "reward_item_count_1, reward_item_count_2, reward_item_count_3, reward_item_count_4, reward_or_required_copper, reward_money_max_level, reward_spell, "
    ~ "reward_spell_cast, point_map_id, point_x, point_y, point_option, details_emote_1, details_emote_2, details_emote_3, details_emote_4, "
    ~ "details_emote_delay_1, details_emote_delay_2, details_emote_delay_3, details_emote_delay_4, incomplete_emote, "
    ~ "incomplete_emote_delay, complete_emote, complete_emote_delay, offer_reward_emote_1, offer_reward_emote_2, "
    ~ "offer_reward_emote_3, offer_reward_emote_4, offer_reward_emote_delay_1, offer_reward_emote_delay_2, offer_reward_emote_delay_3, "
    ~ "offer_reward_emote_delay_4, reward_reputation_faction_1, reward_reputation_faction_2, reward_reputation_faction_3, reward_reputation_faction_4, reward_reputation_faction_5, "
    ~ "reward_reputation_value_1, reward_reputation_value_2, reward_reputation_value_3, reward_reputation_value_4, reward_reputation_value_5, required_min_reputation_faction, "
    ~ "required_min_reputation_value, required_max_reputation_faction, required_max_reputation_value, start_script, complete_script, reward_mail_template_id, reward_mail_delay_seconds"
    ~ byVersion!(", 0", ", char_title_id", ", char_title_id")
    ~ byVersion!(", 0", ", 0", ", reward_xp_difficulty")
    ~ byVersion!(", 0, 0", ", reward_honorable_kills, suggested_players", ", reward_honorable_kills, suggested_players")
    ~ byVersion!(", 0", ", 0", ", reward_talents") ~ " FROM quest";

/// One row of `questQuery`.
struct QuestRow
{
    uint id, method;
    int zoneOrSort;
    uint minLevel, maxLevel;
    int questLevel;
    uint type, requiredClasses, requiredRaces, requiredSkill, requiredSkillValue, requiredCondition,
        repObjectiveFaction, repObjectiveValue, limitTime, questFlags, specialFlags;
    int prevQuestId, nextQuestId, exclusiveGroup;
    uint nextQuestInChain, srcItemId, srcItemCount, srcSpell;
    string title, details, objectives, offerRewardText, requestItemsText, endText;
    string ot1, ot2, ot3, ot4;
    uint ri1, ri2, ri3, ri4, rc1, rc2, rc3, rc4, rs1, rs2, rs3, rs4, rsc1, rsc2, rsc3, rsc4;
    int cg1, cg2, cg3, cg4;
    uint cgc1, cgc2, cgc3, cgc4, sc1, sc2, sc3, sc4;
    uint ch1, ch2, ch3, ch4, ch5, ch6, chc1, chc2, chc3, chc4, chc5, chc6;
    uint rw1, rw2, rw3, rw4, rwc1, rwc2, rwc3, rwc4;
    int rewOrReqMoney;
    uint rewMoneyMaxLevel, rewSpell, rewSpellCast, pointMapId;
    float pointX, pointY;
    uint pointOpt;
    uint de1, de2, de3, de4, ded1, ded2, ded3, ded4, incompleteEmote, incompleteEmoteDelay, completeEmote,
        completeEmoteDelay, oe1, oe2, oe3, oe4, oed1, oed2, oed3, oed4;
    uint rrf1, rrf2, rrf3, rrf4, rrf5;
    int rrv1, rrv2, rrv3, rrv4, rrv5;
    uint requiredMinRepFaction;
    int requiredMinRepValue;
    uint requiredMaxRepFaction;
    int requiredMaxRepValue;
    uint startScript, completeScript;
    uint rewMailTemplateId, rewMailDelaySecs;
    uint charTitleId;
    uint rewXpDifficulty;
    uint rewHonorableKills, suggestedPlayers;
    uint rewTalents;

    Quest toQuest() const
    {
        Quest q;
        static foreach (f; ["id", "method", "zoneOrSort", "minLevel", "maxLevel", "questLevel", "type",
                "requiredClasses", "requiredRaces", "requiredSkill", "requiredSkillValue", "requiredCondition",
                "repObjectiveFaction", "repObjectiveValue", "limitTime", "questFlags", "specialFlags", "prevQuestId",
                "nextQuestId", "exclusiveGroup", "nextQuestInChain", "srcItemId", "srcItemCount", "srcSpell", "title",
                "details", "objectives", "offerRewardText", "requestItemsText", "endText", "rewOrReqMoney",
                "rewMoneyMaxLevel", "rewSpell", "rewSpellCast", "pointMapId", "pointX", "pointY", "pointOpt",
                "incompleteEmote", "incompleteEmoteDelay", "completeEmote", "completeEmoteDelay",
                "requiredMinRepFaction", "requiredMinRepValue", "requiredMaxRepFaction", "requiredMaxRepValue",
                "startScript", "completeScript", "rewMailTemplateId", "rewMailDelaySecs", "charTitleId", "rewXpDifficulty",
                "rewHonorableKills", "suggestedPlayers", "rewTalents"])
            __traits(getMember, q, f) = __traits(getMember, this, f);
        q.objectiveText = [ot1, ot2, ot3, ot4];
        q.reqItemId = [ri1, ri2, ri3, ri4];
        q.reqItemCount = [rc1, rc2, rc3, rc4];
        q.reqSourceId = [rs1, rs2, rs3, rs4];
        q.reqSourceCount = [rsc1, rsc2, rsc3, rsc4];
        q.reqCreatureOrGoId = [cg1, cg2, cg3, cg4];
        q.reqCreatureOrGoCount = [cgc1, cgc2, cgc3, cgc4];
        q.reqSpellCast = [sc1, sc2, sc3, sc4];
        q.rewChoiceItemId = [ch1, ch2, ch3, ch4, ch5, ch6];
        q.rewChoiceItemCount = [chc1, chc2, chc3, chc4, chc5, chc6];
        q.rewItemId = [rw1, rw2, rw3, rw4];
        q.rewItemCount = [rwc1, rwc2, rwc3, rwc4];
        q.rewRepFaction = [rrf1, rrf2, rrf3, rrf4, rrf5];
        q.rewRepValue = [rrv1, rrv2, rrv3, rrv4, rrv5];
        q.detailsEmote = [de1, de2, de3, de4];
        q.detailsEmoteDelay = [ded1, ded2, ded3, ded4];
        q.offerRewardEmote = [oe1, oe2, oe3, oe4];
        q.offerRewardEmoteDelay = [oed1, oed2, oed3, oed4];
        if (q.maxLevel == 0)
            q.maxLevel = 255;
        // Classic-DB leaves these gates unset. The selector spells 17451/17452 give 6000 reputation
        // in the chosen school before its trainer can offer the quest (vMaNGOS issue #3451).
        // The Art of the Armorsmith and The Way of the Weaponsmith (the Alliance's, the Horde's), their guilds' factions.
        enum : uint { armorsmithA = 5283, armorsmithH = 5301, weaponsmithA = 5284, weaponsmithH = 5302 }
        enum : uint { armorsmiths = 46, weaponsmiths = 289, chosenSchool = 6000 }
        if (q.requiredMinRepFaction == 0)
        {
            switch (q.id)
            {
            case armorsmithA, armorsmithH:
                q.requiredMinRepFaction = armorsmiths;
                q.requiredMinRepValue = chosenSchool;
                break;
            case weaponsmithA, weaponsmithH:
                q.requiredMinRepFaction = weaponsmiths;
                q.requiredMinRepValue = chosenSchool;
                break;
            default:
                break;
            }
        }
        return q;
    }
}

unittest
{
    foreach (id; [5283, 5284, 5301, 5302])
    {
        const armor = id == 5283 || id == 5301;
        QuestRow row;
        row.id = id;
        row.rewSpellCast = armor ? 9790 : 9789;
        const quest = row.toQuest();
        assert(quest.requiredMinRepFaction == (armor ? 46 : 289) && quest.requiredMinRepValue == 6000);
        assert(quest.rewSpellCast == row.rewSpellCast);
        row.requiredMinRepFaction = 123;
        row.requiredMinRepValue = 4000;
        const withOverride = row.toQuest();
        assert(withOverride.requiredMinRepFaction == 123 && withOverride.requiredMinRepValue == 4000);
    }

    Quest q;
    q.questLevel = 5;
    q.rewMoneyMaxLevel = 150;
    assert(questXp(q, 5) == 250 && questXp(q, 10) == 250, "full up to five levels above");
    assert(questXp(q, 11) == 200 && questXp(q, 14) == 50 && questXp(q, 15) == 25 && questXp(q, 30) == 25);
    q.rewMoneyMaxLevel = 204; // Bounty on Garrick Padfoot: 340 XP
    assert(questXp(q, 5) == 340 && questXp(q, 11) == 270 && questXp(q, 12) == 205, "80%, 60%, to fives");
    q.questLevel = -1;
    assert(questXp(q, 30) == 340, "of the player's level");

    auto data = new QuestData;
    Quest first, second;
    first.id = 1;
    first.nextQuestId = 2;
    first.reqItemId[0] = 117;
    first.reqItemCount[0] = 2;
    second.id = 2;
    second.reqCreatureOrGoId[0] = 6;
    second.reqCreatureOrGoCount[0] = 10;
    data.quests[1] = first;
    data.quests[2] = second;
    data.link();
    assert(data.quests[1].deliver && !data.quests[1].killOrCast && data.quests[2].killOrCast);
    assert(data.quests[2].prevQuests == [1], "the first leads to the second");
}
