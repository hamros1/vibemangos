/**
 * 2.4.3's arena teams: a team of two, three or five (its type), founded from a charter its captain bought from an
 * arena organizer and others signed; up to twice its size in members; its rating and games, each member's own; and
 * the rules that move them. `dmangos.world.social.arenahandlers` does what players ask.
 *
 * Every team is kept in memory beside the guilds (`Guilds.arenaTeams`), and in a cluster changed as a guild is: one
 * change at a time across the cluster (`GuildWriter`), the other nodes told to read the team again.
 *
 * The rules are Blizzard's published ones: a rating moves as Elo's with K = 32 (the arena's own FAQ: "a team's
 * rating changes by 32 times the difference between the result and the expected result"); a new team and a new
 * member start at 1500 (seasons 1 to 4; 2.4.3 is season 3 and 4's); a charter costs 80, 120 or 200 gold and needs
 * one signature fewer than the team's size. CMaNGOS-tbc and OregonCore agree.
 */
module dmangos.world.social.arenateam;

import std.uni : toLower;

import dmangos.world.data.database : ArenaTeamMemberRecord, ArenaTeamRecord;

/// The three team sizes, and the slot (0..2) a player keeps each in (`ArenaTeam::GetSlotByType`).
enum ubyte[3] arenaTypes = [2, 3, 5];

/// A team's slot (0 for 2v2, 1 for 3v3, 2 for 5v5); `arenaTypes.length` for no team size.
uint slotOf(uint type) pure nothrow @nogc @safe
{
    foreach (i, t; arenaTypes)
        if (t == type)
            return cast(uint) i;
    return arenaTypes.length;
}

/// Whether `type` is a team size.
bool isArenaType(uint type) pure nothrow @nogc @safe
{
    return slotOf(type) < arenaTypes.length;
}

/// The members a team of `type` may have (`GetMaxMembersSize`): twice its size.
uint maxMembers(uint type) pure nothrow @nogc @safe
{
    return type * 2;
}

/// A new team's rating, and a new member's: 1500 in seasons 1 to 4; 0 from season 6 (3.3.5a's: TrinityCore 3.3.5's
/// default, the cores' estimate)
enum uint arenaStartRating = imported!"dmangos.clientversion".isWotlk ? 0 : 1500;

/// The charters of each size (by slot): the item, its price (copper), the signatures it needs.
enum uint[3] arenaCharters = [23560, 23561, 23562];
/// ditto
enum uint[3] arenaCharterCosts = [800_000, 1_200_000, 2_000_000];

/// The signatures a charter for a team of `type` needs: one fewer than its size.
uint signaturesNeeded(uint type) pure nothrow @nogc @safe
{
    return type - 1;
}

/// The level a player must be to buy, sign or join (the level cap: CMaNGOS-tbc `CONFIG_UINT32_MAX_PLAYER_LEVEL`).
enum uint arenaLevel = imported!"dmangos.clientversion".isWotlk ? 80 : 70;

/// The command a `SMSG_ARENA_TEAM_COMMAND_RESULT` answers (`ArenaTeamCommandTypes`).
enum ArenaTeamCommand : uint
{
    create = 0x00,
    invite = 0x01,
    quit = 0x03,
    founder = 0x0E,
}

/// Its errors (`ArenaTeamCommandErrors`; the client's `ERR_ARENA_TEAM_*` strings).
enum ArenaTeamError : uint
{
    none = 0x00,
    internal = 0x01,
    alreadyInArenaTeam = 0x02,
    alreadyInArenaTeamS = 0x03,
    invitedToArenaTeam = 0x04,
    alreadyInvitedS = 0x05,
    nameInvalid = 0x06,
    nameExistsS = 0x07,
    leaderLeaveS = 0x08,
    permissions = 0x08,
    playerNotInTeam = 0x09,
    playerNotInTeamSS = 0x0A,
    playerNotFoundS = 0x0B,
    notAllied = 0x0C,
    ignoringYouS = 0x13,
    targetTooLowS = 0x15,
    tooManyMembersS = 0x16,
    teamsLocked = 0x1D, /// WoW 2.4.3 build 8606 maps this command result to ERR_ARENA_TEAMS_LOCKED.
}

/// The events of `SMSG_ARENA_TEAM_EVENT` (`ArenaTeamEvents`).
enum ArenaTeamEvent : ubyte
{
    joined = 3,         /// player, team
    left = 4,           /// player, team
    removed = 5,        /// player, team, captain
    leaderIs = 6,       /// player, team
    leaderChanged = 7,  /// old captain, new captain, team
    disbanded = 8,      /// captain, team
}

/// The fields of a player's team slot (`PLAYER_FIELD_ARENA_TEAM_INFO_1_1` + slot * 6, 3.3.5a's * 7: `ArenaTeamInfoType`).
enum ArenaTeamInfo : uint
{
    id = 0,
    member = imported!"dmangos.clientversion".isWotlk ? 2 : 1, /// 0: its captain; 1: a member (the client hides the captain's buttons)
    gamesWeek = member + 1,
    gamesSeason = member + 2,
    winsSeason = member + 3,
    personalRating = member + 4,
}

/// The fields of each slot.
/// (3.3.5a's second is the team's size: `Ui/ArenaTeamInfo.cpp`, baaronz/decomp.)
enum uint arenaTeamInfoFields = imported!"dmangos.clientversion".isWotlk ? 7 : 6;

/**
 * The chance of a team (or a member) rated `own` beating one rated `enemy`: Elo's, on a scale of 400
 * (`GetChanceAgainst`, seasons before 6).
 */
double chanceAgainst(uint own, uint enemy) pure nothrow @nogc @safe
{
    import std.math : pow;

    return 1.0 / (1.0 + pow(10.0, (cast(double) enemy - cast(double) own) / 400.0));
}

/// What a rating `own` gains by beating one rated `enemy` (`WonAgainst`): K = 32, rounded down.
int ratingWon(uint own, uint enemy) pure nothrow @nogc @safe
{
    import std.math : ceil, floor;

    // 3.3.5a: K 48 below 1000, falling to 24 at 1300, 24 above; rounded up (TrinityCore 3.3.5 `GetRatingMod` with
    // its default modifiers: the cores' estimate)
    static if (imported!"dmangos.clientversion".isWotlk)
    {
        const k = own < 1000 ? 48.0 : own < 1300 ? 24.0 + 24.0 * (1300.0 - own) / 300.0 : 24.0;
        return cast(int) ceil(k * (1.0 - chanceAgainst(own, enemy)));
    }
    else
        return cast(int) floor(32.0 * (1.0 - chanceAgainst(own, enemy)));
}

/// What a rating `own` loses (negative) by losing to one rated `enemy` (`LostAgainst`): K = 32, rounded up.
int ratingLost(uint own, uint enemy) pure nothrow @nogc @safe
{
    import std.math : ceil;

    enum double k = imported!"dmangos.clientversion".isWotlk ? 24.0 : 32.0; // (3.3.5a's: the cores' estimate)
    return cast(int) ceil(-k * chanceAgainst(own, enemy));
}

/// `rating` moved by `change`, never below 0.
uint movedRating(uint rating, int change) pure nothrow @nogc @safe
{
    return cast(int) rating + change < 0 ? 0 : rating + change;
}

/**
 * The arena points a week a member rated `personal` earns with a team of `type` rated `team` (patch 2.2's formula,
 * `GetPoints`): by the team's rating, or by its own when that is more than 150 below; at most 1500 is
 * 0.22 r + 14, above it 1511.26 / (1 + 1639.28 e^(-0.00412 r)); a 2v2 team's 76% of it, a 3v3's 88%.
 */
uint arenaPoints(uint type, uint team, uint personal) pure nothrow @nogc @safe
{
    import std.math : exp;

    const rating = personal + 150 < team ? personal : team;
    // (3.3.5a, season 6 on: at most 1500 earns 1500's 344, TrinityCore 3.3.5 `GetPoints`)
    enum bool floorAt1500 = imported!"dmangos.clientversion".isWotlk;
    double points = rating <= 1500 ? (floorAt1500 ? 344.0 : rating * 0.22 + 14.0)
        : 1511.26 / (1.0 + 1639.28 * exp(-0.00412 * rating));
    if (type == 2)
        points *= 0.76;
    else if (type == 3)
        points *= 0.88;
    return cast(uint) points;
}

unittest
{
    assert(slotOf(2) == 0 && slotOf(5) == 2 && !isArenaType(4) && maxMembers(3) == 6 && signaturesNeeded(5) == 4);
    // Even teams: a win is +16, a loss -16.
    assert(ratingWon(1500, 1500) == 16 && ratingLost(1500, 1500) == -16);
    // A team 400 above its enemy expects to win 10 in 11: its win is worth 2 (2.9 down), its loss 29 (29.1 up).
    assert(ratingWon(1900, 1500) == 2 && ratingLost(1900, 1500) == -29);
    assert(movedRating(10, -16) == 0);
    // 1500 is worth 344 points a week to a 5v5 team, 261 to a 2v2's member; a member 150+ below earns by its own.
    assert(arenaPoints(5, 1500, 1500) == 344 && arenaPoints(2, 1500, 1500) == 261);
    assert(arenaPoints(5, 2000, 1800) == arenaPoints(5, 1800, 1800) && arenaPoints(5, 2000, 1900) > arenaPoints(5, 1900, 1900));
}

/// See the module documentation.
final class ArenaTeam
{
    ArenaTeamRecord record;
    alias record this;

    ///
    this(ArenaTeamRecord record)
    {
        this.record = record;
    }

    /// Its slot in a player's fields.
    @property uint slot() const
    {
        return slotOf(record.type);
    }

    /// The member `guid` (low guid); null if it is not one.
    inout(ArenaTeamMemberRecord)* member(uint guid) inout
    {
        foreach (ref m; record.members)
            if (m.guid == guid)
                return &m;
        return null;
    }

    /// The member called `name` (any case); null if none.
    inout(ArenaTeamMemberRecord)* memberNamed(string name) inout
    {
        const wanted = toLower(name);
        foreach (ref m; record.members)
            if (toLower(m.name) == wanted)
                return &m;
        return null;
    }

    /// Whether it has as many members as it may.
    @property bool full() const
    {
        return record.members.length >= maxMembers(record.type);
    }

    /// The fields of its slot for member `guid` (`ArenaTeamInfo` order); all 0 for one not in it.
    uint[arenaTeamInfoFields] infoFor(uint guid) const
    {
        uint[arenaTeamInfoFields] fields;
        if (auto m = member(guid))
        {
            fields[0] = record.id;
            static if (imported!"dmangos.clientversion".isWotlk)
                fields[1] = record.type;
            fields[ArenaTeamInfo.member .. $] = [guid == record.captain ? 0 : 1, m.gamesWeek, m.gamesSeason,
                m.winsSeason, m.personalRating];
        }
        return fields;
    }
}

/// The arena teams of the server, by id, by name, and by member and size.
final class ArenaTeams
{
    private ArenaTeam[uint] byId;
    private uint[string] byName;            // lower-case name -> id
    private uint[uint][arenaTypes.length] memberOf;  // per slot: member low guid -> team id

    /// Every team as saved.
    void load(const(ArenaTeamRecord)[] records)
    {
        byId = null;
        byName = null;
        memberOf = typeof(memberOf).init;
        foreach (ref r; records)
            put(new ArenaTeam(cast(ArenaTeamRecord) r));
    }

    /// An independent copy, for a change that may be discarded.
    ArenaTeams copy()
    {
        auto result = new ArenaTeams;
        foreach (team; byId)
        {
            auto record = team.record;
            record.members = record.members.dup;
            result.put(new ArenaTeam(record));
        }
        return result;
    }

    /// Adds a team (founded, or read).
    void put(ArenaTeam team)
    {
        if (!isArenaType(team.type))
            return;
        byId[team.id] = team;
        byName[toLower(team.name)] = team.id;
        foreach (ref m; team.members)
            memberOf[team.slot][m.guid] = team.id;
    }

    /// A team gone from memory.
    void remove(uint id)
    {
        if (auto t = id in byId)
        {
            byName.remove(toLower(t.name));
            foreach (ref m; t.members)
                if (memberOf[t.slot].get(m.guid, 0) == id)
                    memberOf[t.slot].remove(m.guid);
            byId.remove(id);
        }
    }

    /// One team as saved now (another node changed it); null: it is gone.
    void replace(uint id, ArenaTeam team)
    {
        remove(id);
        if (team !is null)
            put(team);
    }

    /// A member joined or left `team` (the index kept up to date).
    void memberJoined(ArenaTeam team, uint member)
    {
        memberOf[team.slot][member] = team.id;
    }

    /// ditto
    void memberLeft(ArenaTeam team, uint member)
    {
        if (memberOf[team.slot].get(member, 0) == team.id)
            memberOf[team.slot].remove(member);
    }

    /// The team `id`; null if none.
    ArenaTeam find(uint id)
    {
        return byId.get(id, null);
    }

    /// The team called `name` (any case); null if none.
    ArenaTeam named(string name)
    {
        if (const id = toLower(name) in byName)
            return byId.get(*id, null);
        return null;
    }

    /// The team of size slot `slot` that `member` (low guid) is in; null if none.
    ArenaTeam of(uint member, uint slot)
    {
        if (slot >= arenaTypes.length)
            return null;
        if (const id = member in memberOf[slot])
            return byId.get(*id, null);
        return null;
    }

    /// Every team.
    ArenaTeam[] all()
    {
        return byId.values;
    }

    /// The rank of a team of `type` rated `rating` among the teams of its size (`FinishGame`): 1 + those above it.
    uint rankOf(uint type, uint rating)
    {
        uint rank = 1;
        foreach (t; byId)
            if (t.type == type && t.rating > rating)
                ++rank;
        return rank;
    }
}

unittest
{
    ArenaTeamRecord r;
    r.id = 4;
    r.name = "Gladiators";
    r.captain = 7;
    r.type = 3;
    r.members = [ArenaTeamMemberRecord(7, 0, 0, 0, 0, 1500, "Anduin"), ArenaTeamMemberRecord(8, 1, 0, 1, 0, 1484,
        "Jaina")];
    auto teams = new ArenaTeams;
    teams.load([r]);
    auto t = teams.named("GLADIATORS");
    assert(t !is null && teams.of(8, 1) is t && teams.of(8, 0) is null && t.slot == 1);
    assert(t.infoFor(7)[ArenaTeamInfo.member] == 0 && t.infoFor(8)[ArenaTeamInfo.member] == 1);
    assert(t.infoFor(8)[ArenaTeamInfo.personalRating] == 1484 && t.infoFor(9)[ArenaTeamInfo.id] == 0);
    auto copied = teams.copy();
    copied.find(4).members[0].personalRating = 1;
    assert(t.members[0].personalRating == 1500, "a copy is its own");
    teams.memberLeft(t, 8);
    assert(teams.of(8, 1) is null);
}
