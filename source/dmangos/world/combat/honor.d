/**
 * Honor: points for kills, ranks from rank points, and the fields the client shows them in.
 *
 * $(UL
 *   $(LI A kill of an enemy player who is not grey to the killer gives honor (`honorableKillPoints`):
 *        more for a higher-ranked victim and at a higher level, a tenth less for each kill of the same one
 *        that day (none from the eleventh), shared in a group. A civilian creature of the other side
 *        (flagged for PvP) costs rank points (`dishonorableKillPoints`); a racial leader gives 398 to each.
 *        The rules and their sources: docs/FORMULAS.md, "Honor".)
 *   $(LI Each gain is a `character_honor_cp` row of the day. Today's, yesterday's, this week's and last
 *        week's kills and honor are counted from the rows (`updateHonor`); the weekly maintenance
 *        (`dmangos.world.combat.honorweek`) turns a week's honor into rank points, gives last week's standing,
 *        and folds old rows into the stored totals.)
 *   $(LI The rank (Private/Scout 1 to Grand Marshal/High Warlord 14) comes from the rank points.)
 * )
 *
 * A day is `(year - 1900) << 16 | day of the year` in the server's local time (the `date`
 * column). Arithmetic on days goes through the calendar, since arithmetic on the number itself
 * (`date - 7`) goes wrong across a new year.
 */
module dmangos.world.combat.honor;

import std.typecons : Flag, No, Yes;


import std.datetime.date : Date, DayOfWeek;
import dmangos.world.objects.movement : Position;
import dmangos.clientversion : byVersion, isTbc, isWotlk;
import dmangos.rules : rules;
import dmangos.protocol.battleground : inspectHonorStats, pvpCredit;
import dmangos.protocol.login : titleEarned;
import dmangos.protocol.packet : ClientWord;
import dmangos.world.spells.ids : AuraType;

// ---------------------------------------------------------------------------------------------------
// Days
// ---------------------------------------------------------------------------------------------------

/// A day as the `date` column holds it.
uint honorDay(Date d) pure nothrow @safe
{
    return cast(uint)((d.year - 1900) << 16 | (d.dayOfYear - 1));
}

/// ditto, back.
Date dateOfHonorDay(uint day) pure @safe
{
    auto d = Date(cast(int)((day >> 16) + 1900), 1, 1);
    return d + (cast(int)(day & 0xFFFF)).days;
}

/// `day` moved by `n` days, across a new year too.
uint honorDayPlus(uint day, int n) pure @safe
{
    return honorDay(dateOfHonorDay(day) + n.days);
}

/// The last `maintenanceDay` (0 Sunday) on or before `today`.
uint lastMaintenanceDay(Date today, uint maintenanceDay) pure @safe
{
    const back = (cast(int) today.dayOfWeek - cast(int) maintenanceDay + 7) % 7;
    return honorDay(today - back.days);
}

/// Today, in the server's local time.
Date honorToday() @safe
{
    import std.datetime.systime : Clock;

    return cast(Date) Clock.currTime;
}

private auto days(int n) pure nothrow @nogc @safe
{
    import core.time : dur;

    return dur!"days"(n);
}

unittest
{
    const newYear = Date(2026, 1, 2);
    assert(dateOfHonorDay(honorDay(newYear)) == newYear);
    assert(honorDayPlus(honorDay(newYear), -7) == honorDay(Date(2025, 12, 26)), "across the new year");
    // 2026-11-18 is a Wednesday (3): the maintenance day of a Wednesday is that day, of a Thursday the week before.
    assert(lastMaintenanceDay(Date(2026, 11, 18), 3) == honorDay(Date(2026, 11, 18)));
    assert(lastMaintenanceDay(Date(2026, 11, 18), 4) == honorDay(Date(2026, 11, 12)));
}

// ---------------------------------------------------------------------------------------------------
// Ranks
// ---------------------------------------------------------------------------------------------------

/// An internal rank (0 none, 1 to 4 negative, 5 to 18 the titles) and what it spans.
struct HonorRank
{
    ubyte rank;
    byte visualRank;     /// -4 to 14: what the client and the titles count
    float maxRP = 2000;
    float minRP = 0;
    bool positive = true;
}

/// What the killer needs to award honor, including when the victim died on another node.
struct HonorVictim
{
    ulong guid;
    uint level;
    ubyte race, rank;
    byte visualRank;
    bool honorless;
    Position position;
    ubyte classId; /// (0: not known, a kill told by another node)
}

/// 2.4.3: the bit of the title (`CharTitles.dbc`) that internal rank `highestRank` gives: Private to Grand Marshal
/// are bits 1 to 14, Scout to High Warlord 15 to 28. 0: no title (no rank, or a negative one).
uint rankTitleBit(ubyte highestRank, bool horde) pure nothrow @nogc @safe
{
    const visual = rankInfo(highestRank).visualRank;
    return visual > 0 ? visual + (horde ? 14 : 0) : 0;
}

///
@safe unittest
{
    assert(rankTitleBit(0, false) == 0 && rankTitleBit(3, true) == 0);
    assert(rankTitleBit(5, false) == 1 && rankTitleBit(18, false) == 14);
    assert(rankTitleBit(5, true) == 15 && rankTitleBit(18, true) == 28);
}

/// What an internal rank spans. (Rank 1's bar runs from 0 to 2000, not backwards from a minimum
/// of 2000 to a maximum of 0.)
HonorRank rankInfo(ubyte rank, bool positive = true) pure nothrow @nogc @safe
{
    HonorRank r;
    if (rank == 0)
        return r;
    r.rank = rank;
    r.positive = positive;
    const steps = positive ? rank - 5 : rank - 4;
    r.maxRP = (steps < 0 ? -steps : steps) * 5000;
    r.minRP = r.maxRP > 5000 ? r.maxRP - 5000 : 2000;
    if (positive && rank == 5)
    {
        r.minRP = 0;
        r.maxRP = 2000;
    }
    r.visualRank = cast(byte)(rank > 4 ? rank - 4 : -cast(int) rank);
    return r;
}

/// The rank of `rankPoints`.
HonorRank rankOf(float rankPoints) pure nothrow @nogc @safe
{
    if (rankPoints == 0)
        return HonorRank.init;
    if (rankPoints > 0)
    {
        ubyte rank;
        if (rankPoints < 2000)
            rank = 5;
        else if (rankPoints > 60_000)
            rank = 18;
        else
            rank = cast(ubyte)(cast(int)(rankPoints / 5000) + 5 + 1);
        return rankInfo(rank, positive: true);
    }
    const lost = -rankPoints;
    ubyte rank;
    if (lost < 2000)
        rank = 4;
    else if (lost > 15_000)
        rank = 1;
    else
        rank = cast(ubyte)(4 - (cast(int)(lost / 5000) + 1));
    return rankInfo(rank, positive: false);
}

/// The rank bar: how far into its rank (0 to 255; negative ranks fill the other way).
byte rankBar(float rankPoints, const HonorRank rank) pure nothrow @nogc @safe
{
    const rp = rankPoints < 0 ? -rankPoints : rankPoints;
    if (rank.maxRP <= rank.minRP)
        return 0;
    const fraction = (rp - rank.minRP) / (rank.maxRP - rank.minRP);
    const bar = cast(int)(fraction * (rank.positive ? 255 : -255));
    return cast(byte) bar;
}

unittest
{
    assert(rankOf(0).rank == 0 && rankOf(1500).rank == 5 && rankOf(1500).visualRank == 1);
    assert(rankOf(2000).rank == 6 && rankOf(4999).rank == 6 && rankOf(5000).rank == 7);
    assert(rankOf(60_001).rank == 18 && rankOf(60_001).visualRank == 14);
    assert(rankOf(-1000).rank == 4 && rankOf(-1000).visualRank == -4 && rankOf(-16_000).rank == 1);
    const r = rankOf(3500);
    assert(r.minRP == 2000 && r.maxRP == 5000 && rankBar(3500, r) == 127);
}

// ---------------------------------------------------------------------------------------------------
// Points for kills
// ---------------------------------------------------------------------------------------------------

/// Whether a gain is honor, or rank points lost for a dishonorable kill.
enum HonorType : ubyte
{
    honorable = 1,
    dishonorable = 2,
}

/**
 * `kills` honorable kills' worth of honor at level `level`: a battleground's bonus (by its units), a quest's
 * (2.4.3's `RewHonorableKills`). 2.x: no primary formula is known: the cores' curve (CMaNGOS-tbc and OregonCore
 * `hk_honor_at_level`), some 14 a kill at 60 and 21 at 70; Wowpedia "Honor Points (pre-4.0.1)" gives 2.x's values only
 * at 60 (a flag captured 40, 330 resources 20), about a third above it. 3.3.5a: the level times 1.55 (TrinityCore
 * 3.3.5 `hk_honor_at_level_f`). 1.12: a rank-one kill's (`rankOneHonorAt`).
 */
uint killsWorthOfHonor(uint kills, uint level) pure nothrow @nogc @safe
{
    import std.math : ceil, exp, round;

    static if (isWotlk)
        return cast(uint) ceil(kills * level * 1.55f);
    else static if (isTbc)
        return cast(uint) ceil(kills * (-0.53177f + 0.59357f * exp((level + 23.54042f) / 26.07859f)));
    else
        return kills * cast(uint) round(rankOneHonorAt(level));
}

/**
 * The honor of an honorable kill at level 60 by the victim's rank (1 Private/Scout to 14 Grand Marshal/High Warlord):
 * Wowpedia "Honor system (pre-2.0 formulas)", "CP for Kill (1.8+)". A victim of no rank counts as rank 1 (no
 * source gives one).
 */
private immutable float[14] killHonorByRank = [198, 210, 221, 233, 246, 260, 274, 289, 305, 321, 339, 357, 377, 398];

/**
 * The honor a rank-1 kill gives at the top of each battleground bracket (Wowpedia "Honor system (pre-2.0
 * formulas)": "The BHU is determined by the CP that would be awarded to the highest level in the range, if they made
 * an honorable kill on a Rank 1 target"): 24 at 19, 41 at 29, 68 at 39, 113 at 49, 189 at 59, 198 at 60.
 */
private immutable uint[2][6] rankOneHonor = [[19, 24], [29, 41], [39, 68], [49, 113], [59, 189], [60, 198]];

/**
 * The honor of a kill of a rank-1 player of one's own level, at `level`: the documented values at the brackets' tops,
 * between them by the same ratio a level (each ten levels are about 0.6 of the next, so between the points the
 * honor grows geometrically); below 19 by the ratio of 19 to 29.
 */
float rankOneHonorAt(uint level) pure nothrow @nogc @safe
{
    import std.math : pow;

    if (level >= 60)
        return 198;
    size_t i = 1;
    while (i + 1 < rankOneHonor.length && rankOneHonor[i][0] < level)
        ++i;
    const lo = rankOneHonor[i - 1], hi = rankOneHonor[i];
    const perLevel = pow(cast(float) hi[1] / lo[1], 1.0f / (hi[0] - lo[0]));
    return hi[1] * pow(perLevel, -cast(float)(hi[0] - cast(int) level));
}

/**
 * The honor of a kill of a player of `victimLevel` and visual rank `victimVisualRank` by one of `killerLevel`, who
 * has killed it `killsToday` times today before, shared among `groupSize`.
 *
 * The rank's honor at 60 (`killHonorByRank`), scaled to the killer's level as the battleground bonus shows it
 * (`rankOneHonorAt`), less a tenth for each kill of the same victim that day (Wowpedia: "Within a 24 hour period you
 * will only get credit for 10 HKs against a given player", 100% down to 10%), shared equally ("The CP per HK are
 * divided among all the groups that caused damage"; the group's members alike). Between levels, no source gives
 * the rule: the victim's level over the killer's is CMaNGOS's (docs/FORMULAS.md, "Honor").
 */
float honorableKillPoints(uint killerLevel, uint victimLevel, int victimVisualRank, uint killsToday,
    uint groupSize) pure nothrow @nogc @safe
{
    import std.math : round;

    if (killsToday >= 10 || killerLevel == 0)
        return 0;
    const rank = victimVisualRank < 1 ? 1 : victimVisualRank > 14 ? 14 : victimVisualRank;
    const full = round(killHonorByRank[rank - 1] * rankOneHonorAt(killerLevel) / 198
        * victimLevel / killerLevel);
    return full * (10 - killsToday) / 10 / (groupSize ? groupSize : 1);
}

/**
 * The rank points a dishonorable kill costs at `level`: Wowpedia "Honor system (pre-2.0 formulas)", "Dishonorable
 * Kills" (10 to 29, then by level to 100 at 60; "accurate to +/-1 RP").
 */
float dishonorableKillPoints(uint level) pure nothrow @nogc @safe
{
    static immutable float[31] from30 = [11.5, 13.0, 14.5, 16.0, 17.5, 19.0, 21.0, 23.0, 25.0, 27.0, 29.0, 31.0, 34.2,
        37.4, 40.7, 43.9, 47.1, 50.3, 53.6, 56.8, 60.0, 64.0, 68.0, 72.0, 76.0, 80.0, 84.0, 88.0, 92.0, 96.0, 100.0];
    if (level < 30)
        return 10;
    return level - 30 < from30.length ? from30[level - 30] : 100;
}

/// A racial leader's kill (`RacialLeader` creatures), to each who earns it.
enum float racialLeaderHonor = 398;

unittest
{
    // Level 60 on level 60: the rank's honor; rank 0 as rank 1.
    assert(honorableKillPoints(60, 60, 1, 0, 1) == 198 && honorableKillPoints(60, 60, 14, 0, 1) == 398);
    assert(honorableKillPoints(60, 60, 0, 0, 1) == 198);
    assert(honorableKillPoints(60, 60, 1, 0, 2) == 99, "shared");
    assert(honorableKillPoints(60, 60, 1, 9, 1) == 19.8f && honorableKillPoints(60, 60, 1, 10, 1) == 0,
        "the tenth kill of one victim in a day is worth a tenth, the eleventh nothing");
    // The brackets' tops (the battleground bonus unit), and between.
    foreach (p; rankOneHonor)
        assert(honorableKillPoints(p[0], p[0], 1, 0, 1) == p[1]);
    assert(rankOneHonorAt(54) > 113 && rankOneHonorAt(54) < 189 && rankOneHonorAt(10) < 24 && rankOneHonorAt(10) > 0);
    assert(dishonorableKillPoints(20) == 10 && dishonorableKillPoints(42) == 34.2f && dishonorableKillPoints(50) == 60
        && dishonorableKillPoints(55) == 80 && dishonorableKillPoints(60) == 100);
}

// ---------------------------------------------------------------------------------------------------
// The player's side
// ---------------------------------------------------------------------------------------------------

/// A gain of honor in memory (a `character_honor_cp` row), with whether it is in the database yet.
struct HonorPoint
{
    import dmangos.world.data.database : HonorPointRecord;

    HonorPointRecord record;
    bool saved;

    /// Whether the gain is a kill of a creature or a player (not honor from elsewhere).
    @property bool isKill() const pure nothrow @nogc @safe
    {
        return record.victimType == 3 || record.victimType == 4;
    }
}

/// What `HonorHandlers.updateHonor` counts from the rows.
struct HonorTally
{
    uint todayKills, todayDishonorable, yesterdayKills, thisWeekKills, lastWeekKills;
    float todayHonor = 0, yesterdayHonor = 0, thisWeekHonor = 0, lastWeekHonor = 0;
    uint lifetimeKills, lifetimeDishonorable;
}

/**
 * The honor counted from the rows: kills and honor of today, yesterday, this week (from the last
 * maintenance day) and last week, and the lifetime kills (the stored ones and the rows').
 */
HonorTally tallyHonor(const(HonorPoint)[] points, uint today, uint weekBegin, uint storedKills, uint storedDishonorable)
    pure @safe
{
    HonorTally t;
    t.lifetimeKills = storedKills;
    t.lifetimeDishonorable = storedDishonorable;
    const yesterday = honorDayPlus(today, -1);
    const weekEnd = honorDayPlus(weekBegin, 7), lastWeekBegin = honorDayPlus(weekBegin, -7);
    const d = (uint day) => dateOfHonorDay(day);
    foreach (ref p; points)
    {
        const r = p.record;
        if (r.type == HonorType.honorable)
        {
            if (p.isKill)
            {
                ++t.lifetimeKills;
                if (r.date == today)
                    ++t.todayKills;
            }
            if (r.date == today)
                t.todayHonor += r.honor;
            if (r.date == yesterday)
            {
                t.yesterdayKills += p.isKill;
                t.yesterdayHonor += r.honor;
            }
            if (d(r.date) >= d(weekBegin) && d(r.date) < d(weekEnd))
            {
                t.thisWeekKills += p.isKill;
                t.thisWeekHonor += r.honor;
            }
            if (d(r.date) >= d(lastWeekBegin) && d(r.date) < d(weekBegin))
            {
                t.lastWeekKills += p.isKill;
                t.lastWeekHonor += r.honor;
            }
        }
        else if (r.type == HonorType.dishonorable && p.isKill)
        {
            ++t.lifetimeDishonorable;
            if (r.date == today)
                ++t.todayDishonorable;
        }
    }
    return t;
}

/**
 * 3.3.5a's honor for a kill: the killer's level times 1.55 for the share, and no spread (below).
 * 2.4.3's honor for a player of `victimLevel` killed by one of `killerLevel`: the victim's level above the killer's
 * grey over the killer's own, times 200 / 6, times the killer's level / 70, shared by `groupSize`, then 80% to 120%
 * of it. CMaNGOS-tbc and OregonCore `Player::RewardHonor` agree on it (both marking it "need more info").
 */
float tbcHonorableKillPoints(uint killerLevel, uint victimLevel, uint groupSize, ref imported!"std.random".Random random)
{
    import std.random : uniform;
    import dmangos.world.character.experience : grayLevel;

    const grey = grayLevel(killerLevel);
    if (victimLevel <= grey)
        return 0;
    const share = killerLevel == grey ? 1.0f : float(victimLevel - grey) / (killerLevel - grey);
    static if (isWotlk)
    {
        // 3.3.5a: the killer's level times 1.55, rounded up, with no spread (TrinityCore 3.3.5 `Player::RewardHonor`,
        // `hk_honor_at_level_f`)
        import std.math : ceil;

        float honor = ceil(killerLevel * 1.55f * share);
        if (groupSize > 1)
            honor /= groupSize;
        return honor;
    }
    else
    {
        float honor = share * 200 / 6 * killerLevel / 70.0f;
        if (groupSize > 1)
            honor /= groupSize;
        return honor * uniform!"[]"(8, 12, random) / 10;
    }
}

/// Honor on the player's side: a part of `Character`.
final class Honor
{
    import dmangos.world.combat.combathandlers : Melee;
    import dmangos.world.character.roles : peer, PlayerInWorld;
    import dmangos.protocol.packet : ClientGuid;
    import dmangos.protocol.opcodes : Opcode;
    import dmangos.world.character : Character, PlayerDirectory;
    import dmangos.world.core.worldenvironment : WorldEnvironment;
    import dmangos.world.social.group : Groups;
    import dmangos.world.session : Handles, WorldState;
    import dmangos.bytes;

    private PlayerInWorld me;
    private Character character; // the whole player, for what takes it
    // The player's other parts it calls (`handPeers`).
    @peer private
    {
        Melee melee;
    }

    // What it uses of the world, handed at construction.
    private WorldEnvironment env;
    private Groups groups;
    private PlayerDirectory players;
    /// Told of each honorable kill credited to this player (3.3.5a: Wintergrasp's ranks); null: none.
    package(dmangos.world) void delegate() honorableKilled;

    ///
    this(Character me, WorldEnvironment env, Groups groups, PlayerDirectory players)
    {
        this.me = me;
        this.character = me;
        this.env = env;
        this.groups = groups;
        this.players = players;
    }

    import dmangos.bytes : ByteReader, ByteWriter;
    import dmangos.world.data.database : ArenaSeasonStamp, HonorColumns, HonorPointRecord, arenaSeasonSaveId, arenaSeasonStamp,
        keepArenaRollover;
    import dmangos.world.character.experience : isGray;
    import dmangos.world.combat.honor;
    import dmangos.world.combat.pvp : spellHonorlessTarget;
    import dmangos.world.core.defines : UnitFlags;
    import dmangos.world.character.player : DeathState;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.protocol.updatefields;

    private
    {
        HonorPoint[] honorPoints;  // `m_honorCP`
        package(dmangos.world) HonorColumns honorStored;  // the `characters` columns: stored rating and kills, highest rank, standing
        private ArenaSeasonStamp arenaSeasonAtLoad;
        HonorRank honorRank_;      // `m_honor_rank`
    }

    /// The rank points: the stored rating (the weekly maintenance adds each week's earning to it).
    @property float rankPoints()
    {
        return honorStored.storedRating;
    }

    /// The player's rank, as last worked out by `update`.
    package(dmangos.world) @property HonorRank honorRank() const
    {
        return honorRank_;
    }

    /// Loads the honor rows and the honor columns, at login or arrival.
    package(dmangos.world) void load()
    {
        const loaded = env.worldDatabase.loadHonor(me.state.lowGuid);
        honorStored = loaded.columns;
        arenaSeasonAtLoad = loaded.arenaSeason;
        honorPoints = null;
        foreach (ref p; loaded.points)
            honorPoints ~= HonorPoint(p, true);
        update();
    }

    /// Saves the new honor rows and the honor columns, with the character.
    package(dmangos.world) void save()
    {
        HonorPointRecord[] added;
        foreach (ref p; honorPoints)
            if (!p.saved)
            {
                added ~= p.record;
                p.saved = true;
            }
        static if (byVersion!(false, false, true))
            env.worldDatabase.saveWrathHonor(me.state.lowGuid, honorStored, added, arenaSeasonAtLoad);
        else
            env.worldDatabase.saveHonor(me.state.lowGuid, honorStored, added);
    }

    /**
     * Honor gained (or, dishonorable, rank points lost at once), the client told
     * (`SMSG_PVP_CREDIT`), the fields counted again. `victimType` 0 is honor from no kill.
     */
    package(dmangos.world) void addPoints(float honor, HonorType type, ubyte victimType = 0, uint victim = 0, ulong victimGuid = 0,
        uint victimRank = 0)
    {
        if (honor == 0)
            return;
        HonorPointRecord r;
        r.victimType = victimType;
        r.victim = victimType ? victim : me.state.lowGuid;
        r.honor = honor;
        r.date = honorDay(honorToday());
        r.type = type;
        if (type == HonorType.dishonorable)
        {
            const left = rankPoints - honor;
            honorStored.storedRating = left > 0 ? left : 0;
        }
        // 2.4.3: honor is points to spend, at most 75,000 (CMaNGOS-tbc `ModifyHonorPoints`)
        static if (isTbc)
            if (type != HonorType.dishonorable)
                modifyHonorCurrency(cast(int) honor);
        honorPoints ~= HonorPoint(r, false);
        me.deliver(pvpCredit(
            type == HonorType.dishonorable ? cast(uint)(-cast(int) honor) : cast(uint) honor, victimGuid, victimRank));
        update();
    }

    /// 2.4.3: honor points to spend, changed by `by` (spent, if negative), within 0 and the cap.
    package(dmangos.world) void modifyHonorCurrency(int by)
    {
        enum uint honorCap = 75_000;
        const now = cast(long) honorStored.honorCurrency + by;
        honorStored.honorCurrency = cast(uint)(now < 0 ? 0 : now > honorCap ? honorCap : now);
    }

    /// ditto, arena points (`withinArenaCap`)
    package(dmangos.world) void modifyArenaCurrency(int by)
    {
        refreshArenaSeason();
        honorStored.arenaCurrency = withinArenaCap(cast(long) honorStored.arenaCurrency + by);
    }

    /// Settle a vendor purchase against the balance already checked by the purchase handler.
    package(dmangos.world) void spendArenaCurrency(uint amount)
    {
        honorStored.arenaCurrency = withinArenaCap(cast(long) honorStored.arenaCurrency - amount);
    }

    /**
     * 3.3.5a (patch 3.3.3): a Random Battleground or Call to Arms battleground won: whether it is the player's first
     * such win of the day, which is then recorded, `arenaPoints` paid with it.
     */
    package(dmangos.world) bool firstBonusWinToday(uint arenaPoints)
    {
        const today = honorDay(honorToday());
        if (honorStored.bonusWinDay == today)
            return false;
        honorStored.bonusWinDay = today;
        modifyArenaCurrency(arenaPoints);
        save();
        update();
        return true;
    }

    /// ditto: what the player has
    package(dmangos.world) @property uint honorCurrency() const { return honorStored.honorCurrency; }
    /// ditto
    package(dmangos.world) @property uint arenaCurrency()
    {
        refreshArenaSeason();
        return honorStored.arenaCurrency;
    }

    package(dmangos.world) void refreshArenaSeason()
    {
        static if (byVersion!(false, false, true))
            if (arenaSeasonAtLoad != arenaSeasonStamp(env.worldDatabase.worldState(arenaSeasonSaveId)))
            {
                const fresh = env.worldDatabase.loadHonor(me.state.lowGuid);
                keepArenaRollover(honorStored, fresh.columns, arenaSeasonAtLoad, fresh.arenaSeason);
                arenaSeasonAtLoad = fresh.arenaSeason;
                update();
            }
    }

    /// The titles' bits there are: 2.4.3's 64; 3.3.5a's 192 (`PLAYER__FIELD_KNOWN_TITLES`' six words).
    enum uint titleBits = byVersion!(64, 64, 192);

    /// Whether the title of bit `bitIndex` is known.
    package(dmangos.world) bool knowsTitle(uint bitIndex) const
    {
        if (bitIndex >= titleBits)
            return false;
        const word = bitIndex < 64 ? honorStored.knownTitles : honorStored.moreTitles[bitIndex / 64 - 1];
        return (word & (1UL << (bitIndex % 64))) != 0;
    }

    private void setTitleBit(uint bitIndex, bool known)
    {
        auto word = bitIndex < 64 ? &honorStored.knownTitles : &honorStored.moreTitles[bitIndex / 64 - 1];
        if (known)
            *word |= 1UL << (bitIndex % 64);
        else
            *word &= ~(1UL << (bitIndex % 64));
    }

    /// 2.4.3: the title of bit `bitIndex` (`CharTitles.dbc`) learned: known, and the client told.
    package(dmangos.world) void learnTitle(uint bitIndex)
    {
        if (bitIndex == 0 || bitIndex >= titleBits || knowsTitle(bitIndex))
            return;
        setTitleBit(bitIndex, known: true);
        me.deliver(titleEarned(bitIndex, earned: true));
        update();
    }

    /// 2.4.3: the title of bit `bitIndex` forgotten (and no longer shown); false if it was not known.
    package(dmangos.world) bool forgetTitle(uint bitIndex)
    {
        if (bitIndex == 0 || !knowsTitle(bitIndex))
            return false;
        setTitleBit(bitIndex, known: false);
        if (honorStored.chosenTitle == bitIndex)
            honorStored.chosenTitle = 0;
        me.deliver(titleEarned(bitIndex, earned: false));
        update();
        return true;
    }

    /// 2.4.3: the title of bit `bitIndex` shown (0: none); false if it is not known.
    package(dmangos.world) bool showTitle(uint bitIndex)
    {
        if (bitIndex >= titleBits || (bitIndex && !knowsTitle(bitIndex)))
            return false;
        honorStored.chosenTitle = bitIndex;
        update();
        return true;
    }

    /// 2.4.3: the bits of the titles known, and the one shown.
    package(dmangos.world) @property ulong knownTitles() const { return honorStored.knownTitles; }
    /// ditto
    package(dmangos.world) @property uint chosenTitle() const { return honorStored.chosenTitle; }

    /// 2.4.3: the player shows a title it knows (by its bit; -1 or 0: none) (CMaNGOS-tbc `HandleSetTitleOpcode`).
    @Handles(Opcode.CMSG_SET_TITLE, WorldState.inWorld)
    void handleSetTitle(const ClientWord request)
    {
        const bit = cast(int) request.value;
        honorStored.chosenTitle = bit > 0 && knowsTitle(bit) ? bit : 0;
        update();
    }

    /// Kills of the player `victim` today, before this one.
    private uint killsTodayOf(uint victim)
    {
        const today = honorDay(honorToday());
        uint count;
        foreach (ref p; honorPoints)
            if (p.record.victimType == 4 && p.record.victim == victim && p.record.date == today)
                ++count;
        return count;
    }

    /**
     * Honor for a player killed: unless it is an Honorless Target, of this side, or grey
     * to this player, honor by the formula, shared among `groupSize`.
     */
    package(dmangos.world) void rewardForPlayer(typeof(character) victim, uint groupSize)
    {
        if (victim is null || victim is character || victim.state is null)
            return;
        rewardForPlayer(victim.honor.describeHonorVictim(), groupSize);
    }

    package(dmangos.world) HonorVictim describeHonorVictim()
    {
        // Patch 2.4.0: "Players that have the resurrection sickness debuff will be worth no honor."
        enum uint resurrectionSickness = 15007;
        const noCredit = me.state.auras.find(spellHonorlessTarget) !is null
            || me.state.auras.has(AuraType.noPvpCredit)
            || (isTbc && me.state.auras.find(resurrectionSickness) !is null);
        return HonorVictim(me.state.guid, me.state.level, me.state.race, honorRank.rank, honorRank.visualRank,
            noCredit, me.state.position, me.state.classId);
    }

    private void rewardForPlayer(const HonorVictim victim, uint groupSize)
    {
        if (victim.honorless || victim.guid == me.state.guid
            || env.clientData.teamForRace(victim.race) == env.clientData.teamForRace(me.state.race))
            return;
        if (isGray(me.state.level, victim.level))
            return;
        static if (isTbc)
            const points = tbcHonorableKillPoints(me.state.level, victim.level, groupSize, me.map.random);
        else
            const points = honorableKillPoints(me.state.level, victim.level, victim.visualRank,
                killsTodayOf(cast(uint) victim.guid), groupSize);
        static if (isWotlk) // (`MOD_HONOR_GAIN_PCT`: Honorable Defender's "Honor gained from kills increased by $s1%")
            const gained = points * (100 + me.state.auras.total(AuraType.modHonorGainPct)) / 100;
        else
            const gained = points;
        addPoints(gained, HonorType.honorable, 4, cast(uint) victim.guid, victim.guid, victim.rank);
        if (honorableKilled !is null)
            honorableKilled();
        static if (isWotlk) // achievements: TrinityCore's `HK_CLASS`, `HK_RACE`, `HONORABLE_KILL_AT_AREA`, `HONORABLE_KILL`
        {
            import dmangos.world.character.achievements : CountedOn, CriteriaType;

            if (victim.classId)
                me.state.countAchievement(CriteriaType.honorableKillClass, victim.classId);
            me.state.countAchievement(CriteriaType.honorableKillRace, victim.race);
            me.state.countAchievement(CriteriaType.honorableKillAtArea, me.state.area);
            me.state.countAchievement(CriteriaType.honorableKill, 0, 1, CountedOn(me.map.unit(victim.guid)));
        }
    }

    /**
     * Honor for a creature killed: a racial leader gives 398; a civilian of the other side (flagged for PvP) whose level
     * is grey to the killer costs rank points. The 1.12.1 client's dishonorable kill: "killing a civilian with a gray
     * level number"; patch 1.5.0, a "trivial" civilian (docs/research/rules-verification.md, 413). The client's "each
     * additional dishonorable kill in the same day has a larger effect" gives no amount: the cost stays the same.
     */
    package(dmangos.world) void rewardForCreature(Creature victim)
    {
        import dmangos.world.combat.relations : isEnemy;

        if (victim.auras.find(spellHonorlessTarget) !is null)
            return;
        const flagged = victim.values.hasAnyFlag!UNIT_FIELD_FLAGS(UnitFlags.pvp);
        const gray = isGray(me.state.level, victim.values.level);
        if (victim.template_.civilian && flagged && gray && isEnemy(victim.ai.relatingOf(), melee.relatingNow(), env.clientData))
            addPoints(dishonorableKillPoints(me.state.level), HonorType.dishonorable, 3,
                victim.template_.entry, victim.guid, 0);
        else if (victim.template_.racialLeader)
            addPoints(racialLeaderHonor, HonorType.honorable, 3, victim.template_.entry, victim.guid, 19);
    }

    /**
     * This player (or its pet) killed `victim`: honor to the living
     * members of its group near the kill, each a share; or all of it, alone.
     */
    package(dmangos.world) void playerKilledByMe(typeof(character) victim, bool worthNone = false)
    {
        if (victim is null || victim is character || victim.state is null)
            return;
        auto described = victim.honor.describeHonorVictim();
        described.honorless |= worthNone; // (2.4.3: dead 50 times in its battleground)
        playerKilledByMe(described);
    }

    package(dmangos.world) void playerKilledByMe(const HonorVictim victim)
    {
        playerKilledByMe(victim, me.map.id, me.map.instanceId);
    }

    package(dmangos.world) void playerKilledByMe(const HonorVictim victim, uint mapId, uint instance)
    {
        import dmangos.world.character.experience : groupXpDistance;
        import dmangos.world.instances.bgqueue : battlegroundOfMap, isArena;

        if (isArena(battlegroundOfMap(mapId)))
            return; // 2.4.3's arenas give no honor (CMaNGOS-tbc `RewardHonor`: "do not add honor in arenas")
        auto group = groups.of(me.state.guid);
        if (group is null)
            return rewardForPlayer(victim, 1);
        typeof(character)[] near;
        const v = victim.position;
        foreach (ref slot; group.members)
            if (auto member = players.onlinePlayer(slot.guid))
                if (member.state !is null && member.map !is null && member.map.id == mapId
                    && member.map.instanceId == instance)
                {
                    const p = member.state.position;
                    if (p.distanceSq(v) <= groupXpDistance ^^ 2
                        && (member.state.deathState == DeathState.alive || member is character))
                        near ~= member;
                }
        foreach (member; near)
            if (member.state.deathState == DeathState.alive)
                member.honor.rewardForPlayer(victim, cast(uint) near.length);
    }

    /// The honor rank and every honor field, worked out again from the rows and the stored columns.
    void update()
    {
        const today = honorDay(honorToday());
        const weekBegin = lastMaintenanceDay(honorToday(), env.settings.honorMaintenanceDay);
        const t = tallyHonor(honorPoints, today, weekBegin, cast(uint) honorStored.storedHonorableKills,
            cast(uint) honorStored.storedDishonorableKills);
        const rp = rankPoints;
        honorRank_ = rankOf(rp);
        // 2.0.1 ended the ranks: a rank earned before stays a title (`rankTitleBit`), none is earned after.
        static if (!isTbc)
            if (honorRank_.visualRank > 0 && honorRank_.rank > honorStored.highestRank)
                honorStored.highestRank = honorRank_.rank;
        ref v = me.state.values;
        static if (isTbc)
        {
            // 2.4.3 has no weekly ranks: its fields show the kills and the honor of today and yesterday, and the
            // lifetime's kills, and the honor and arena points to spend.
            v.set!PLAYER_FIELD_KILLS(t.todayKills | t.yesterdayKills << 16);
            v.set!PLAYER_FIELD_TODAY_CONTRIBUTION(cast(uint)(t.todayHonor > 0 ? t.todayHonor : 0));
            v.set!PLAYER_FIELD_YESTERDAY_CONTRIBUTION(cast(uint)(t.yesterdayHonor > 0 ? t.yesterdayHonor : 0));
            v.set!PLAYER_FIELD_LIFETIME_HONORABLE_KILLS(t.lifetimeKills);
            v.set!PLAYER_FIELD_HONOR_CURRENCY(honorStored.honorCurrency);
            v.set!PLAYER_FIELD_ARENA_CURRENCY(honorStored.arenaCurrency);
            // The highest rank ever reached gives its title (patch 2.0.1: "Players may display their highest
            // lifetime rank title").
            import dmangos.world.data.clientdata : Team;
            const horde = env.clientData.teamForRace(me.state.race) == Team.horde;
            if (const bit = rankTitleBit(cast(ubyte) honorStored.highestRank, horde))
                honorStored.knownTitles |= 1UL << bit;
            v.set!PLAYER__FIELD_KNOWN_TITLES(honorStored.knownTitles);
            static if (isWotlk)
                foreach (k, more; honorStored.moreTitles)
                    v.set!PLAYER__FIELD_KNOWN_TITLES(k + 1, more);
            v.set!PLAYER_CHOSEN_TITLE(honorStored.chosenTitle);
            me.flushPlayerChanges();
            return;
        }
        else
        {
        v.setByte!PLAYER_BYTES_3(3, honorRank_.rank);
        v.setByte!PLAYER_FIELD_BYTES(3, cast(ubyte) honorStored.highestRank);
        v.setByte!PLAYER_FIELD_BYTES2(0, cast(ubyte) rankBar(rp, honorRank_));
        v.set!PLAYER_FIELD_SESSION_KILLS(t.todayKills | t.todayDishonorable << 16);
        v.set!PLAYER_FIELD_YESTERDAY_KILLS(t.yesterdayKills);
        v.set!PLAYER_FIELD_LAST_WEEK_KILLS(t.lastWeekKills);
        v.set!PLAYER_FIELD_THIS_WEEK_KILLS(t.thisWeekKills);
        v.set!PLAYER_FIELD_THIS_WEEK_CONTRIBUTION(cast(uint)(t.thisWeekHonor > 0 ? t.thisWeekHonor : 0));
        v.set!PLAYER_FIELD_LIFETIME_HONORBALE_KILLS(t.lifetimeKills);
        v.set!PLAYER_FIELD_LIFETIME_DISHONORBALE_KILLS(t.lifetimeDishonorable);
        v.set!PLAYER_FIELD_YESTERDAY_CONTRIBUTION(cast(uint)(t.yesterdayHonor > 0 ? t.yesterdayHonor : 0));
        v.set!PLAYER_FIELD_LAST_WEEK_CONTRIBUTION(cast(uint)(t.lastWeekHonor > 0 ? t.lastWeekHonor : 0));
        v.set!PLAYER_FIELD_LAST_WEEK_RANK(honorStored.standing);
        me.flushPlayerChanges();
        }
    }

    // -----------------------------------------------------------------------
    // The `.honor` GM commands
    // -----------------------------------------------------------------------

    /// `.honor addpoints`: honor added to the selected player (here this week's, with no victim).
    bool handleAddHonorCommand(uint amount)
    {
        import std.format : format;

        auto plr = character.selectedCharacter(Yes.showError);
        if (plr is null)
            return true;
        me.blueSystemMessage(format!"Adding %u honor to player %s."(amount, plr.state.name));
        plr.greenSystemMessage(format!"You have had %u honor points added to your character."(amount));
        plr.honor.addPoints(amount, HonorType.honorable);
        return true;
    }

    /// `.honor addkills`: only the messages; no kills are added.
    bool handleAddKillCommand(uint amount)
    {
        import std.format : format;

        auto plr = character.selectedCharacter(Yes.showError);
        if (plr is null)
            return true;
        me.blueSystemMessage(format!"Adding %u kills to player %s."(amount, plr.state.name));
        plr.greenSystemMessage(format!"You have had %u honor kills added to your character."(amount));
        return true;
    }

    /// `.honor pvpcredit`: `SMSG_PVP_CREDIT` to oneself, for the selection, the points times ten.
    bool handlePvpCreditCommand(uint rank, uint points)
    {
        import std.format : format;

        points *= 10;
        const guid = me.state.values.get!UNIT_FIELD_TARGET;
        if (guid == 0)
        {
            me.redSystemMessage("A selection of a unit or player is required.");
            return true;
        }
        me.blueSystemMessage(format!"Building packet with Rank %u, Points %u, GUID %016X."(rank, points, guid));
        me.deliver(pvpCredit(points, guid, rank));
        return true;
    }

    /// `.honor globaldailyupdate`: not implemented; does nothing.
    bool handleGlobalHonorDailyMaintenanceCommand()
    {
        return false;
    }

    /// `.honor singledailyupdate`: ditto.
    bool handleNextDayCommand()
    {
        return false;
    }

    /**
     * The client inspects another player's honor: sent for one who is near
     * (28 yards) and may not attack it.
     */
    @Handles(Opcode.MSG_INSPECT_HONOR_STATS, WorldState.inWorld)
    void handleInspectHonorStats(const ClientGuid request)
    {
        import dmangos.world.combat.relations : canAttack;

        auto other = request.guid == me.state.guid ? character : players.onlinePlayer(request.guid);
        if (other is null || other.state is null || other.map !is me.map)
            return;
        const p = me.state.position, q = other.state.position;
        if (p.distanceSq2d(q) > 28.0f ^^ 2)
            return;
        if (other !is character && canAttack(melee.relatingNow(), other.melee.relatingNow(), env.clientData))
            return;
        me.deliver(inspectHonorStats(request.guid, other.state.values,
            cast(ubyte) rankInfo(cast(ubyte) other.honor.honorStored.highestRank).visualRank));
    }
}

/**
 * Arena points held, within 0 and the cap, however they come (a payout, a purchase, a quest): 5,000 (Blizzard's
 * "Honor System Updates for Burning Crusade Classic": "You can accrue up of 5,000 Arena points"); 3.3.5a's 10,000
 * (season 5's, as Wrath Classic restored it).
 */
uint withinArenaCap(long points) pure nothrow @nogc @safe
{
    enum long arenaCap = rules.arenaPointCap;
    return cast(uint)(points < 0 ? 0 : points > arenaCap ? arenaCap : points);
}

unittest
{
    assert(withinArenaCap(-5) == 0 && withinArenaCap(1200) == 1200);
    assert(withinArenaCap(1_000_000) == byVersion!(5_000, 5_000, 10_000));
}
