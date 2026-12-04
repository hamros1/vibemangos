/**
 * 2.4.3's arena team packets (docs/PROTOCOL.md): a team's query, stats and roster, its command results and events,
 * an invitation, an inspection of a player's teams, the arena organizer's charters (CMaNGOS-tbc `ArenaTeam.cpp`,
 * `ArenaTeamHandler.cpp`, `PetitionsHandler.cpp`; OregonCore agrees).
 */
module dmangos.protocol.arena;

import dmangos.serialization;
import dmangos.bytes : ByteWriter;
import dmangos.protocol.packet : Packet;
import dmangos.world.data.database : ArenaTeamRecord;
import dmangos.world.social.arenateam : ArenaTeamCommand, ArenaTeamError, ArenaTeamEvent, arenaCharterCosts,
    arenaCharters, arenaTypes, signaturesNeeded;
import dmangos.world.session.opcodes : Opcode;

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

/// `SMSG_ARENA_TEAM_QUERY_RESPONSE`: a team's name, size and banner.
Packet arenaTeamQueryResponse(const ref ArenaTeamRecord team)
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
Packet arenaTeamStats(const ref ArenaTeamRecord team)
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
Packet arenaTeamRoster(const ref ArenaTeamRecord team, const(ulong)[] guids, const(ubyte)[] onlineLevels)
{
    ByteWriter w;
    w.put(team.id);
    static if (imported!"dmangos.clientversion".isWotlk)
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
Packet inspectArenaTeams(ulong guid, ubyte slot, const ref ArenaTeamRecord team, uint memberGamesSeason,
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

/// `SMSG_PETITION_SHOWLIST` of an arena organizer: the three charters, each its item, model, price and signatures.
Packet arenaCharterList(ulong npc, uint displayId)
{
    ByteWriter w;
    w.put(npc);
    w.put(cast(ubyte) arenaTypes.length);
    foreach (i, type; arenaTypes)
    {
        w.put(cast(uint)(i + 1));
        w.put(arenaCharters[i]);
        w.put(displayId);
        w.put(arenaCharterCosts[i]);
        w.put(uint(imported!"dmangos.clientversion".isWotlk ? 1 : type)); // (3.3.5a: 1 marks an arena charter, `OnPetitionShowList`)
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
    ArenaTeamRecord t;
    t.id = 3;
    t.name = "Pit";
    t.type = 2;
    const q = arenaTeamQueryResponse(t);
    assert(q.body_.length == 4 + 4 + 4 + 5 * 4 && q.body_[4 .. 8] == cast(const(ubyte)[]) "Pit\0");
    assert(arenaTeamEvent(ArenaTeamEvent.joined, ["A", "Pit"], 9).body_.length == 2 + 2 + 4 + 8);
    assert(arenaCharterList(1, 16161).body_.length == 8 + 1 + 3 * 24);
    assert(signaturesNeeded(arenaTypes[0]) == 1);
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
