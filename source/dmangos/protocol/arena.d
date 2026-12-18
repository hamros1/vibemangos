/**
 * 2.4.3's arena team packets (docs/PROTOCOL.md): a team's query, stats and roster, its command results and events,
 * an invitation, an inspection of a player's teams, the arena organizer's charters (CMaNGOS-tbc `ArenaTeam.cpp`,
 * `ArenaTeamHandler.cpp`, `PetitionsHandler.cpp`; OregonCore agrees).
 */
module dmangos.protocol.arena;

import dmangos.serialization;
import dmangos.bytes : ByteWriter;
import dmangos.protocol.packet : Packet;
import dmangos.protocol.opcodes : Opcode;
import dmangos.clientversion : isWotlk;

/// The three team sizes, and the slot (0..2) a player keeps each in (`ArenaTeam::GetSlotByType`).
enum ubyte[3] arenaTypes = [2, 3, 5];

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

/// `SMSG_ARENA_TEAM_COMMAND_RESULT`: `command` on team `team` and player `player` came to `error`.
Packet arenaTeamCommandResult(ArenaTeamCommand command, string team, string player, ArenaTeamError error)
{
    ByteWriter w;
    w.put(cast(uint) command);
    w.putCString(team);
    w.putCString(player);
    w.put(cast(uint) error);
    return Packet(Opcode.SMSG_ARENA_TEAM_COMMAND_RESULT, w.data);
}

/// `SMSG_ARENA_TEAM_QUERY_RESPONSE`: a team's name, size and banner (`team`, here and below: as
/// `dmangos.world.data.database.ArenaTeamRecord` has them).
Packet arenaTeamQueryResponse(Team)(const ref Team team)
{
    ByteWriter w;
    w.put(team.id);
    w.putCString(team.name);
    w.put(uint(team.type));
    foreach (e; team.emblem)
        w.put(e);
    return Packet(Opcode.SMSG_ARENA_TEAM_QUERY_RESPONSE, w.data);
}

/// `SMSG_ARENA_TEAM_STATS`: a team's rating, games and rank.
Packet arenaTeamStats(Team)(const ref Team team)
{
    ByteWriter w;
    w.put(team.id);
    w.put(team.rating);
    w.put(team.gamesWeek);
    w.put(team.winsWeek);
    w.put(team.gamesSeason);
    w.put(team.winsSeason);
    w.put(team.rank);
    return Packet(Opcode.SMSG_ARENA_TEAM_STATS, w.data);
}

/// `SMSG_ARENA_TEAM_ROSTER`: a team's members, each with its guid (`guids`), and the level of those online (0: not).
Packet arenaTeamRoster(Team)(const ref Team team, const(ulong)[] guids, const(ubyte)[] onlineLevels)
{
    ByteWriter w;
    w.put(team.id);
    static if (isWotlk)
        w.put(ubyte(0)); // 3.3.5a: whether each member's matchmaking ratings follow (no); without it the client
                         // reads the count as some 33 million (`Packet_SMSG_ARENA_TEAM_ROSTER`, baaronz/decomp)
    w.put(cast(uint) team.members.length);
    w.put(uint(team.type));
    foreach (i, ref m; team.members)
    {
        w.put(guids[i]);
        w.put(ubyte(onlineLevels[i] != 0));
        w.putCString(m.name);
        w.put(uint(m.guid == team.captain ? 0 : 1));
        w.put(onlineLevels[i]);
        w.put(m.classId);
        w.put(m.gamesWeek);
        w.put(m.winsWeek);
        w.put(m.gamesSeason);
        w.put(m.winsSeason);
        w.put(m.personalRating);
    }
    return Packet(Opcode.SMSG_ARENA_TEAM_ROSTER, w.data);
}

/// `SMSG_ARENA_TEAM_INVITE`: `inviter` asks the player into team `team`.
Packet arenaTeamInvite(string inviter, string team)
{
    ByteWriter w;
    w.putCString(inviter);
    w.putCString(team);
    return Packet(Opcode.SMSG_ARENA_TEAM_INVITE, w.data);
}

/// `SMSG_ARENA_TEAM_EVENT`: `event` with up to three strings, and a guid (0: none).
Packet arenaTeamEvent(ArenaTeamEvent event, const(string)[] strings, ulong guid = 0)
{
    ByteWriter w;
    w.put(cast(ubyte) event);
    w.put(cast(ubyte) strings.length);
    foreach (s; strings)
        w.putCString(s);
    if (guid)
        w.put(guid);
    return Packet(Opcode.SMSG_ARENA_TEAM_EVENT, w.data);
}

/// `MSG_INSPECT_ARENA_TEAMS`: player `guid`'s team in slot `slot`, and its own games and rating there.
Packet inspectArenaTeams(Team)(ulong guid, ubyte slot, const ref Team team, uint memberGamesSeason,
    uint personalRating)
{
    ByteWriter w;
    w.put(guid);
    w.put(slot);
    w.put(team.id);
    w.put(team.rating);
    w.put(team.gamesSeason);
    w.put(team.winsSeason);
    w.put(memberGamesSeason);
    w.put(personalRating);
    return Packet(Opcode.MSG_INSPECT_ARENA_TEAMS, w.data);
}

/// `SMSG_ARENA_ERROR`: "You are not in a %dv%d arena team" (`SendNotInArenaTeamPacket`).
Packet arenaNoTeam(ubyte type)
{
    ByteWriter w;
    w.put(uint(0));
    w.put(type);
    return Packet(Opcode.SMSG_ARENA_ERROR, w.data);
}

/// `SMSG_PETITION_SHOWLIST` of an arena organizer: the three charters, each its item (`items`, by team size),
/// model, price (`prices`) and signatures.
Packet arenaCharterList(ulong npc, uint displayId, const uint[arenaTypes.length] items,
    const uint[arenaTypes.length] prices)
{
    ByteWriter w;
    w.put(npc);
    w.put(cast(ubyte) arenaTypes.length);
    foreach (i, type; arenaTypes)
    {
        w.put(cast(uint)(i + 1));
        w.put(items[i]);
        w.put(displayId);
        w.put(prices[i]);
        w.put(uint(isWotlk ? 1 : type)); // (3.3.5a: 1 marks an arena charter, `OnPetitionShowList`)
        w.put(uint(type));
    }
    return Packet(Opcode.SMSG_PETITION_SHOWLIST, w.data);
}

/// `MSG_PETITION_RENAME`: charter `charter` is called `name` now.
Packet petitionRenamed(ulong charter, string name)
{
    ByteWriter w;
    w.put(charter);
    w.putCString(name);
    return Packet(Opcode.MSG_PETITION_RENAME, w.data);
}

unittest
{
    static struct Team { uint id; string name; ubyte type; uint[5] emblem; }
    Team t;
    t.id = 3;
    t.name = "Pit";
    t.type = 2;
    const q = arenaTeamQueryResponse(t);
    assert(q.body_.length == 4 + 4 + 4 + 5 * 4 && q.body_[4 .. 8] == cast(const(ubyte)[]) "Pit\0");
    assert(arenaTeamEvent(ArenaTeamEvent.joined, ["A", "Pit"], 9).body_.length == 2 + 2 + 4 + 8);
    assert(arenaCharterList(1, 16161, [1, 2, 3], [4, 5, 6]).body_.length == 8 + 1 + 3 * 24);
}

/// `CMSG_ARENA_TEAM_QUERY`, `CMSG_ARENA_TEAM_ROSTER`, `CMSG_ARENA_TEAM_LEAVE`, `CMSG_ARENA_TEAM_DISBAND`
struct ClientArenaTeamId
{
    uint team;
}

/// `CMSG_ARENA_TEAM_INVITE`, `CMSG_ARENA_TEAM_REMOVE`, `CMSG_ARENA_TEAM_LEADER`
struct ClientArenaTeamName
{
    uint team;
    @CString string name;
}

/// `MSG_PETITION_RENAME`
struct ClientPetitionRename
{
    ulong charter;
    @CString string name;
}

/// `CMSG_TURN_IN_PETITION`: the charter, and (2.4.3, an arena team's) the banner chosen: background colour, emblem
/// style, emblem colour, border style, border colour.
struct ClientTurnInPetition
{
    ulong charter;
    @Remainder ubyte[] banner;
}
