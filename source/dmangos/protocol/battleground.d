/**
 * The battleground packets of the 1.12 client (docs/PROTOCOL.md): the queue's status and list, a group's joining,
 * players joining and leaving a copy, its scoreboard, the positions on the minimap, honor gained and the spirit
 * healer's next pulse.
 */
module dmangos.protocol.battleground;

import std.typecons : Nullable;
import dmangos.serialization;
import dmangos.bytes : ByteWriter;
import dmangos.protocol.packet : Packet;
import dmangos.protocol.opcodes : Opcode;

import dmangos.clientversion : isTbc;
import dmangos.clientversion : isWotlk;

/// A battleground type: the index of `BattlemasterList.dbc` and of `battleground_template`.
enum BattlegroundType : ubyte
{
    none = 0,
    alteracValley = 1,
    warsongGulch = 2,
    arathiBasin = 3,
    nagrandArena = 4,     /// 2.4.3's arenas (`BattlemasterList.dbc`)
    bladesEdgeArena = 5,
    allArenas = 6,        /// what an arena battlemaster queues for: a match goes to one of the three
    eyeOfTheStorm = 7,    /// 2.4.3
    ruinsOfLordaeron = 8,
    strandOfTheAncients = 9, /// 3.3.5a's
    dalaranSewers = 10,      /// 3.3.5a's arenas
    ringOfValor = 11,
    /// 3.3.5a's Random Battleground (patch 3.3.3; `BattlemasterList.dbc` 32, `randomWireId`): a queue whose matches
    /// go to one of its battlegrounds (`randomPool`), as `allArenas`' to one of the arenas
    randomBattleground = 12,
    isleOfConquest = 13, /// 3.3.5a's (patch 3.2.0; `BattlemasterList.dbc` 30, `isleWireId`)
}

/// The types each version knows (an array's length).
enum uint battlegroundTypeCount = isWotlk ? 14
    : isTbc ? 9 : 4;

/// 3.3.5a: the Random Battleground's number in the client (`BattlemasterList.dbc`).
enum uint randomWireId = 32;

/// ditto: the Isle of Conquest's
enum uint isleWireId = 30;

/// Each type's map.
immutable uint[battlegroundTypeCount] battlegroundMaps = () {
    uint[battlegroundTypeCount] maps;
    static if (isWotlk)
        maps = [0, 30, 489, 529, 559, 562, 0, 566, 572, 607, 617, 618, 0, 628];
    else static if (isTbc)
        maps = [0, 30, 489, 529, 559, 562, 0, 566, 572];
    else
        maps = [0, 30, 489, 529];
    return maps;
}();

/**
 * How the client names a battleground: 1.12 by its map; 2.4.3 by its `BattlemasterList.dbc` id, which is the type
 * (AV 1, WSG 2, AB 3: CMaNGOS-tbc `BattleGroundTypeId`).
 */
uint battlegroundWireId(BattlegroundType type) pure nothrow @nogc @safe
{
    if (isWotlk && type == BattlegroundType.randomBattleground)
        return randomWireId;
    if (isWotlk && type == BattlegroundType.isleOfConquest)
        return isleWireId;
    return isTbc ? type : battlegroundMaps[type];
}

/// ditto: the battleground the client named; `none` if it is none
BattlegroundType battlegroundOfWireId(uint id) pure nothrow @nogc @safe
{
    if (isWotlk && id == randomWireId)
        return BattlegroundType.randomBattleground;
    if (isWotlk && id == isleWireId)
        return BattlegroundType.isleOfConquest;
    if (isWotlk && id == BattlegroundType.isleOfConquest)
        return BattlegroundType.none; // (our number, not the client's)
    static if (isTbc)
        return id > 0 && id < battlegroundMaps.length && (battlegroundMaps[id] || id == BattlegroundType.allArenas)
            ? cast(BattlegroundType) id : BattlegroundType.none;
    else
        return battlegroundOfMap(id);
}

/// The battleground on map `map`; `none` if it is none.
BattlegroundType battlegroundOfMap(uint map) pure nothrow @nogc @safe
{
    foreach (i, m; battlegroundMaps)
        if (m == map && m && i) // (a type of no map, `allArenas`, is no map's)
            return cast(BattlegroundType) i;
    return BattlegroundType.none;
}

/// Where a player (or a copy) stands, as `SMSG_BATTLEFIELD_STATUS` says it.
enum BattlegroundStatus : ubyte
{
    none = 0,
    waitQueue = 1,  /// waiting in a queue
    waitJoin = 2,   /// invited, or (a copy) made and not started
    inProgress = 3,
    waitLeave = 4,  /// (a copy) over: its players leave
}

/**
 * `SMSG_BATTLEFIELD_STATUS`: queue slot `slot`'s state. `time1` and `time2`: waiting, the average wait and the time
 * waited; invited, the time left to accept; in a copy, the time left before it sends everyone out (0 while running)
 * and the time since it was made. `alliance`: inside, the player's side (2.4.3 shows it).
 */
Packet battlefieldStatus(uint slot, BattlegroundType type, uint clientInstance, BattlegroundStatus status,
    uint time1 = 0, uint time2 = 0, bool alliance = false, ArenaStatus arena = ArenaStatus.init)
{
    ByteWriter w;
    w.put(slot);
    if (status == BattlegroundStatus.none || type == BattlegroundType.none)
    {
        static if (isTbc)
            w.put(ulong(0));
        else
            w.put(uint(0));
        return Packet(Opcode.SMSG_BATTLEFIELD_STATUS, w.data);
    }
    // 2.4.3 (CMaNGOS-tbc `BuildBattleGroundStatusPacket`): a guid-sized word (no arena, 0x0D, the type, 0x1F90 on top),
    // the copy, whether rated; the map once invited or inside, and the side shown once inside.
    static if (isTbc)
    {
        w.put(arena.arenaType | 0x0D00UL | ulong(battlegroundWireId(type)) << 16 | 0x1F90UL << 48);
        static if (isWotlk) // 3.3.5a: the bracket's levels (none told), and a 64-bit word after each map (none)
            w.put(ushort(0)); // (the client's `Packet_SMSG_BATTLEFIELD_STATUS`, baaronz/decomp)
        w.put(clientInstance);
        w.put(ubyte(arena.rated)); // (the minimap's icon: 1 an arena's)
    }
    else
    {
        w.put(battlegroundMaps[type]);
        w.put(ubyte(0));
        w.put(clientInstance);
    }
    w.put(cast(uint) status);
    final switch (status)
    {
    case BattlegroundStatus.waitQueue:
        w.put(time1);
        w.put(time2);
        break;
    case BattlegroundStatus.waitJoin:
        static if (isTbc)
            w.put(arena.map ? arena.map : battlegroundMaps[type]);
        static if (isWotlk)
            w.put(ulong(0));
        w.put(time1);
        break;
    case BattlegroundStatus.inProgress:
        static if (isTbc)
            w.put(arena.map ? arena.map : battlegroundMaps[type]);
        static if (isWotlk)
            w.put(ulong(0));
        w.put(time1);
        w.put(time2);
        static if (isTbc)
            w.put(ubyte(alliance)); // the side: 1 the Alliance (CMaNGOS-tbc passes the player's battleground team)
        break;
    case BattlegroundStatus.none, BattlegroundStatus.waitLeave:
        break;
    }
    return Packet(Opcode.SMSG_BATTLEFIELD_STATUS, w.data);
}

/// 2.4.3: what a status says of an arena queue: its size, whether rated, the map of the match once there is one.
struct ArenaStatus
{
    ubyte arenaType;
    bool rated;
    uint map;
}

/// `SMSG_BATTLEFIELD_LIST`: battlemaster `battlemaster`'s copies of `type` (their client ids).
Packet battlefieldList(ulong battlemaster, BattlegroundType type, const(uint)[] copies, bool fromPvpPanel = false)
{
    ByteWriter w;
    w.put(battlemaster);
    static if (isWotlk)
        w.put(ubyte(fromPvpPanel));
    w.put(battlegroundWireId(type));
    static if (isWotlk)
    {
        // Bracket levels, holiday win and holiday rewards (currently unset).
        w.put(ushort(0));
        w.put(ubyte(0));
        foreach (_; 0 .. 3)
            w.put(0u);
        const random = type == BattlegroundType.randomBattleground;
        w.put(ubyte(random));
        if (random)
        {
            w.put(ubyte(0)); // Random win today
            foreach (_; 0 .. 3)
                w.put(0u); // Random rewards
        }
    }
    else
        w.put(ubyte(0));
    w.put(cast(uint) copies.length);
    foreach (id; copies)
        w.put(id);
    return Packet(Opcode.SMSG_BATTLEFIELD_LIST, w.data);
}

/// `SMSG_GROUP_JOINED_BATTLEGROUND`: the group queued for the map `value`, or (negative) why it could not.
Packet groupJoinedBattleground(int value)
{
    ByteWriter w;
    w.put(value);
    return Packet(Opcode.SMSG_GROUP_JOINED_BATTLEGROUND, w.data);
}

/// `SMSG_BATTLEGROUND_PLAYER_JOINED`, `SMSG_BATTLEGROUND_PLAYER_LEFT`: `guid` came into the copy, or left it.
Packet battlegroundPlayerJoined(ulong guid)
{
    ByteWriter w;
    w.put(guid);
    return Packet(Opcode.SMSG_BATTLEGROUND_PLAYER_JOINED, w.data);
}

/// ditto
Packet battlegroundPlayerLeft(ulong guid)
{
    ByteWriter w;
    w.put(guid);
    return Packet(Opcode.SMSG_BATTLEGROUND_PLAYER_LEFT, w.data);
}

/// A player's line on the scoreboard.
struct ScoreRow
{
    ulong guid;
    uint rank; /// the honor rank shown
    uint killingBlows, honorableKills, deaths, bonusHonor;
    const(uint)[] extra; /// the battleground's own columns
    ubyte side;          /// 2.4.3's arenas: 0 gold, 1 green
}

/// 2.4.3: the arena scoreboard's head: each side's (0 gold, 1 green) team's name, its rating before and after.
struct ArenaScoreHeader
{
    string[2] names;
    uint[2] oldRatings, newRatings;
}

/// `MSG_PVP_LOG_DATA`: the scoreboard; `over`: the battle is won, by `winner`.
Packet pvpLogData(bool over, ubyte winner, const(ScoreRow)[] rows, const(ArenaScoreHeader)* arena = null)
{
    ByteWriter w;
    // 2.4.3 (CMaNGOS-tbc and OregonCore `BuildPvpLogDataPacket`): whether an arena's first; no honor rank; the damage
    // and healing done after the bonus honor (not counted yet: none). An arena's: its teams' ratings and names, by
    // winner (the green side's first: `Winner` 0), each the rating before and after (the client's
    // `GetBattlefieldTeamInfo`); its rows the side (1 gold) for the kills, deaths and honor.
    static if (isTbc)
    {
        w.put(ubyte(arena !is null));
        if (arena !is null)
        {
            foreach (side; [1, 0])
            {
                w.put(arena.oldRatings[side]);
                w.put(arena.newRatings[side]);
                static if (isWotlk)
                    w.put(0u); // 3.3.5a: the matchmaking rating (not kept)
            }
            w.putCString(arena.names[1].length ? arena.names[1] : "Unknown");
            w.putCString(arena.names[0].length ? arena.names[0] : "Unknown");
        }
    }
    w.put(ubyte(over));
    if (over)
        w.put(winner);
    w.put(cast(uint) rows.length);
    foreach (ref r; rows)
    {
        w.put(r.guid);
        static if (!isTbc)
            w.put(r.rank);
        w.put(r.killingBlows);
        if (arena !is null)
            w.put(ubyte(r.side == 0));
        else
        {
            w.put(r.honorableKills);
            w.put(r.deaths);
            w.put(r.bonusHonor);
        }
        static if (isTbc)
        {
            w.put(0u);
            w.put(0u);
        }
        w.put(cast(uint) r.extra.length);
        foreach (e; r.extra)
            w.put(e);
    }
    return Packet(Opcode.MSG_PVP_LOG_DATA, w.data);
}

/// A player on the battleground's minimap.
struct PositionMark
{
    ulong guid;
    float x = 0, y = 0;
}

/// What one side sees on the minimap: its players, and the flag carriers shown to it (the 3.3.5a client holds two).
struct PlayerPositions
{
    PositionMark[] team;
    PositionMark[] carriers;
}

/// `MSG_BATTLEGROUND_PLAYER_POSITIONS`
Packet battlegroundPlayerPositions(const PlayerPositions p)
{
    ByteWriter w;
    // 2.4.3 sends no team's positions and counts the flag carriers in a word (CMaNGOS-tbc
    // `HandleBattleGroundPlayerPositionsOpcode`).
    static if (isTbc)
    {
        w.put(0u);
        w.put(cast(uint) p.carriers.length);
    }
    else
    {
        w.put(cast(uint) p.team.length);
        foreach (ref m; p.team)
        {
            w.put(m.guid);
            w.put(m.x);
            w.put(m.y);
        }
        w.put(cast(ubyte) p.carriers.length);
    }
    foreach (ref m; p.carriers)
    {
        w.put(m.guid);
        w.put(m.x);
        w.put(m.y);
    }
    return Packet(Opcode.MSG_BATTLEGROUND_PLAYER_POSITIONS, w.data);
}

/// `SMSG_PVP_CREDIT`: honor gained (`honor`, as the client takes it) for `victim` of `rank`.
Packet pvpCredit(uint honor, ulong victim, uint rank)
{
    ByteWriter w;
    w.put(honor);
    w.put(victim);
    w.put(rank);
    return Packet(Opcode.SMSG_PVP_CREDIT, w.data);
}

/// `SMSG_AREA_SPIRIT_HEALER_TIME`: spirit guide `guide`'s next pulse in `ms`.
Packet areaSpiritHealerTime(ulong guide, uint ms)
{
    ByteWriter w;
    w.put(guide);
    w.put(ms);
    return Packet(Opcode.SMSG_AREA_SPIRIT_HEALER_TIME, w.data);
}

static if (!isTbc) // (1.12's layout; 2.4.3's and 3.3.5a's differ)
unittest
{
    assert(battlefieldStatus(1, BattlegroundType.none, 0, BattlegroundStatus.none).body_ == [1, 0, 0, 0, 0, 0, 0, 0]);
    PlayerPositions none;
    assert(battlegroundPlayerPositions(none).body_ == (isTbc ? new ubyte[8] : new ubyte[5]));
    PlayerPositions two;
    two.carriers = [PositionMark(7), PositionMark(8)];
    const shown = battlegroundPlayerPositions(two).body_;
    assert(shown[4] == 2 /* after the count of players, none */ && shown.length == (isTbc ? 8 : 5) + 2 * 16 && shown[$ - 16] == 8);
}

/// `MSG_INSPECT_HONOR_STATS`: player `guid`'s honor, from its fields `v` (`dmangos.world.objects.UpdateValues`), and
/// its highest rank's `visualRank`.
Packet inspectHonorStats(Values)(ulong guid, const ref Values v, ubyte visualRank)
{
    import dmangos.protocol.updatefields;

    ByteWriter w;
    w.put(guid);
    static if (isTbc)
    {
        // 2.4.3: the highest rank, today's and yesterday's kills, honor, and the lifetime's kills (CMaNGOS-tbc).
        w.put(visualRank);
        w.put(v.get!PLAYER_FIELD_KILLS);
        w.put(v.get!PLAYER_FIELD_TODAY_CONTRIBUTION);
        w.put(v.get!PLAYER_FIELD_YESTERDAY_CONTRIBUTION);
        w.put(v.get!PLAYER_FIELD_LIFETIME_HONORABLE_KILLS);
        return Packet(Opcode.MSG_INSPECT_HONOR_STATS, w.data);
    }
    else
    {
    w.put(v.getByte!PLAYER_FIELD_BYTES2(0));
    w.put(v.get!PLAYER_FIELD_SESSION_KILLS);
    w.put(v.get!PLAYER_FIELD_YESTERDAY_KILLS);
    w.put(v.get!PLAYER_FIELD_LAST_WEEK_KILLS);
    w.put(v.get!PLAYER_FIELD_THIS_WEEK_KILLS);
    w.put(v.get!PLAYER_FIELD_LIFETIME_HONORBALE_KILLS);
    w.put(v.get!PLAYER_FIELD_LIFETIME_DISHONORBALE_KILLS);
    w.put(v.get!PLAYER_FIELD_YESTERDAY_CONTRIBUTION);
    w.put(v.get!PLAYER_FIELD_LAST_WEEK_CONTRIBUTION);
    w.put(v.get!PLAYER_FIELD_THIS_WEEK_CONTRIBUTION);
    w.put(v.get!PLAYER_FIELD_LAST_WEEK_RANK);
    w.put(visualRank);
    return Packet(Opcode.MSG_INSPECT_HONOR_STATS, w.data);
    }
}

/// `SMSG_ZONE_UNDER_ATTACK`: zone `zone` is attacked (to its defenders).
Packet zoneUnderAttack(uint zone)
{
    ByteWriter w;
    w.put(zone);
    return Packet(Opcode.SMSG_ZONE_UNDER_ATTACK, w.data);
}

/// `SMSG_DEFENSE_MESSAGE`: `words` on the defense channel of `zone`.
Packet defenseMessage(uint zone, string words)
{
    ByteWriter w;
    w.put(zone);
    w.put(cast(uint)(words.length + 1));
    w.putCString(words);
    return Packet(Opcode.SMSG_DEFENSE_MESSAGE, w.data);
}

/// `CMSG_BATTLEFIELD_PORT`
struct ClientBattlefieldPort
{
    static if (isTbc)
    {
        ubyte arenaType, unknown1; /// 2.4.3 (CMaNGOS-tbc `HandleBattlefieldPortOpcode`)
        uint mapId;                /// 2.4.3: the battleground's type (`battlegroundOfWireId`)
        ushort unknown2;
    }
    else
        uint mapId;
    ubyte action;
}

/// `CMSG_BATTLEFIELD_LIST`
struct ClientBattlefieldList
{
    uint mapId;
    static if (isWotlk)
    {
        ubyte fromPvpPanel;
        ubyte xpLocked;
    }
}

/// `CMSG_BATTLEMASTER_JOIN`
struct ClientBattlemasterJoin
{
    ulong battlemaster;
    uint mapId;
    uint instance;            /// the copy asked for; 0: the first open
    @Optional ubyte asGroup;  /// 1: the whole group
}

/// `CMSG_BATTLEMASTER_JOIN_ARENA` (2.4.3)
struct ClientBattlemasterJoinArena
{
    ulong battlemaster;
    ubyte arenaSlot;  /// 0, 1, 2: 2v2, 3v3, 5v5
    ubyte asGroup;
    ubyte rated;
}

/// `CMSG_LEAVE_BATTLEFIELD`: the battleground's map, left out by some clients (the current one).
struct ClientLeaveBattlefield
{
    static if (isTbc)
        @Optional Nullable!ulong mapId; /// 2.4.3: the type in bits 16 to 47
    else
        @Optional Nullable!uint mapId;
}
