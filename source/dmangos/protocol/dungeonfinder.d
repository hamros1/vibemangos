/**
 * 3.3.5a's Dungeon Finder packets, as the client reads and writes them (baaronz/decomp `LFGPacketHandler`,
 * `CGLookingForGroup::ParseBlackList`, `ParsePartyInfo`; docs/wotlk-survey/dungeon-finder-wire.md).
 *
 * A dungeon is named by its slot: `LFGDungeons.dbc`'s id (bits 0-23) and its type (bits 24-31).
 */
module dmangos.protocol.dungeonfinder;

import dmangos.bytes : ByteWriter;
import dmangos.protocol.packet : Packet;
import dmangos.serialization : CString, LengthPrefix;
import dmangos.world.session.opcodes : Opcode;

/// `CMSG_LFG_JOIN`: the roles (filtered by the client by class), two switches, the dungeons, and a comment
/// (`CGLookingForGroup::Join`).
struct ClientLfgJoin
{
    uint roles;
    ubyte noPartial;
    ubyte achievements;
    @LengthPrefix!ubyte uint[] slots;
    @LengthPrefix!ubyte ubyte[] unknown; /// three bytes, the client's `LFGInfo.m_roles` (meaning not read)
    @CString string comment;
}

/// `CMSG_LFG_SET_ROLES`: a member's roles in its group's role check (none: it declines).
struct ClientLfgSetRoles
{
    ubyte roles;
}

/// `CMSG_LFG_PROPOSAL_RESULT`: a player's answer to the dungeon offered (`CGLookingForGroup::AcceptProposal`).
struct ClientLfgProposalResult
{
    uint proposal;
    ubyte accepted;
}

/// `CMSG_LFG_TELEPORT`: into the dungeon the Dungeon Finder made the player's group for, or out of it.
struct ClientLfgTeleport
{
    ubyte leaving;
}

/// Why a Dungeon Finder teleport was refused, as the client says it (`SMSG_LFG_TELEPORT_DENIED`).
enum TeleportDenied : uint
{
    dead = 1,
    falling = 2,
    fatigued = 4,
    invalidLocation = 6,
}

/// `SMSG_LFG_TELEPORT_DENIED`.
Packet lfgTeleportDenied(TeleportDenied reason)
{
    ByteWriter w;
    w.put(cast(uint) reason);
    return Packet(Opcode.SMSG_LFG_TELEPORT_DENIED, w.data);
}

/// An item a dungeon's reward gives: the item, how it looks (its display), how many.
struct DungeonRewardItem
{
    uint item;
    uint display;
    uint count;
}

/// A random dungeon's reward as the frame shows it: whether today's first was had, and what this one gives.
struct DungeonReward
{
    uint slot;
    bool done;                      /// today's first random dungeon is done (what follows is the further one's)
    uint money;
    uint xp;
    uint variableMoney, variableXp; /// paid per stranger in the group (none in 3.3.5a's data)
    const(DungeonRewardItem)[] items;
}

/// A dungeon the player may not join, and why (`LFG_INSTANCE_INVALID_CODES`, the client's LFGFrame.lua).
struct DungeonLock
{
    uint slot;
    uint reason;
}

/// Why a dungeon is closed to a player: the reasons the client names (LFGFrame.lua's `LFG_INSTANCE_INVALID_CODES`;
/// any other is "unspecified").
enum LockReason : uint
{
    expansionTooLow = 1,
    levelTooLow = 2,
    levelTooHigh = 3,
    gearTooLow = 4,
    gearTooHigh = 5,
    raidLocked = 6,       /// saved to a copy of it (a heroic dungeon's lockout)
    questNotCompleted = 1022,
    missingItem = 1025,
    notInSeason = 1031,   /// a holiday's dungeon, out of its time (TrinityCore's)
}

private void putLocks(ref ByteWriter w, const(DungeonLock)[] locks)
{
    w.put(cast(uint) locks.length);
    foreach (lock; locks)
    {
        w.put(lock.slot);
        w.put(lock.reason);
    }
}

/// `SMSG_LFG_PLAYER_INFO`: the random dungeons' rewards, then the dungeons closed to the player.
Packet lfgPlayerInfo(const(DungeonReward)[] rewards, const(DungeonLock)[] locks)
{
    ByteWriter w;
    w.put(cast(ubyte) rewards.length);
    foreach (ref reward; rewards)
    {
        w.put(reward.slot);
        w.put(ubyte(reward.done));
        w.put(reward.money);
        w.put(reward.xp);
        w.put(reward.variableMoney);
        w.put(reward.variableXp);
        w.put(cast(ubyte) reward.items.length);
        foreach (item; reward.items)
        {
            w.put(item.item);
            w.put(item.display);
            w.put(item.count);
        }
    }
    putLocks(w, locks);
    return Packet(Opcode.SMSG_LFG_PLAYER_INFO, w.data);
}

/**
 * `SMSG_LFG_PLAYER_REWARD`: a random dungeon (`randomSlot`) done, in dungeon `actualSlot`, and its reward (whether
 * today's first was done before, which the client keeps unread; the strangers, by whom the variable parts are
 * multiplied). The client says the money and experience, and the completion frame shows the rest.
 */
Packet lfgPlayerReward(uint randomSlot, uint actualSlot, const ref DungeonReward reward, uint strangers = 0)
{
    ByteWriter w;
    w.put(randomSlot);
    w.put(actualSlot);
    w.put(ubyte(reward.done));
    w.put(strangers);
    w.put(reward.money);
    w.put(reward.xp);
    w.put(reward.variableMoney);
    w.put(reward.variableXp);
    w.put(cast(ubyte) reward.items.length);
    foreach (item; reward.items)
    {
        w.put(item.item);
        w.put(item.display);
        w.put(item.count);
    }
    return Packet(Opcode.SMSG_LFG_PLAYER_REWARD, w.data);
}

/// `CMSG_LFG_SET_BOOT_VOTE`: a member's vote on putting another out of the group.
struct ClientLfgSetBootVote
{
    ubyte agrees;
}

/// A vote to put a member out of a Dungeon Finder group, as one member sees it.
struct BootVoteView
{
    bool inProgress; /// over: the client says whether it passed (`agreeing` against `needed`)
    bool voted;      /// this member voted ...
    bool agrees;     /// ... this way
    ulong target;
    uint votes, agreeing;
    uint secondsLeft;
    uint needed;
    string reason;
}

/// `SMSG_LFG_BOOT_PROPOSAL_UPDATE`.
Packet lfgBootProposalUpdate(const ref BootVoteView v)
{
    ByteWriter w;
    w.put(ubyte(v.inProgress));
    w.put(ubyte(v.voted));
    w.put(ubyte(v.agrees));
    w.put(v.target);
    w.put(v.votes);
    w.put(v.agreeing);
    w.put(v.secondsLeft);
    w.put(v.needed);
    w.putCString(v.reason);
    return Packet(Opcode.SMSG_LFG_BOOT_PROPOSAL_UPDATE, w.data);
}

/// A group member's closed dungeons.
struct MemberLocks
{
    ulong guid;
    const(DungeonLock)[] locks;
}

/// `SMSG_LFG_PARTY_INFO`: the dungeons closed to each other member of the group.
Packet lfgPartyInfo(const(MemberLocks)[] members)
{
    ByteWriter w;
    w.put(cast(ubyte) members.length);
    foreach (ref member; members)
    {
        w.put(member.guid);
        putLocks(w, member.locks);
    }
    return Packet(Opcode.SMSG_LFG_PARTY_INFO, w.data);
}

/// How a join went (`SMSG_LFG_JOIN_RESULT`'s result; the client's `s_joinResultErrors` says each).
enum JoinResult : uint
{
    ok = 0,
    roleCheckFailed = 1,     /// with reason 3: timed out; 4: the roles make no group
    groupFull = 2,
    internalError = 4,       /// (`ERR_LFG_NO_LFG_OBJECT`)
    noSlotsPlayer = 5,       /// no dungeon the player may join
    noSlotsParty = 6,        /// none the whole group may: the members' locks follow
    mismatchedSlots = 7,     /// random and chosen dungeons mixed
    membersNotPresent = 9,
    invalidSlot = 11,
    deserterPlayer = 12,
    deserterParty = 13,
    randomCooldownPlayer = 14,
    randomCooldownParty = 15,
    tooManyMembers = 16,
}

/// `SMSG_LFG_JOIN_RESULT`: how a join went; for `JoinResult.noSlotsParty`, each member's locks.
Packet lfgJoinResult(JoinResult result, uint reason = 0, const(MemberLocks)[] members = null)
{
    ByteWriter w;
    w.put(cast(uint) result);
    w.put(reason);
    if (result == JoinResult.noSlotsParty)
    {
        w.put(cast(ubyte) members.length);
        foreach (ref member; members)
        {
            w.put(member.guid);
            putLocks(w, member.locks);
        }
    }
    return Packet(Opcode.SMSG_LFG_JOIN_RESULT, w.data);
}

/// Why the queue state changed (`SMSG_LFG_UPDATE_PLAYER` and `_PARTY`'s first byte). The client acts on three:
/// a leave with `removed` or `memberOffline` says "You have left the queue"; `groupFound` ends a proposal as a
/// success (for a group also `leaderUnknown`, `groupDisbanded`). The others are this server's names for the rest.
enum UpdateType : ubyte
{
    none = 0,
    leaderUnknown = 1,
    roleCheckAborted = 4,
    joined = 5,
    roleCheckFailed = 6,
    removed = 7,
    proposalFailed = 8,
    proposalDeclined = 9,
    groupFound = 10,
    addedToQueue = 12,
    proposalBegins = 13,
    status = 14,
    memberOffline = 15,
    groupDisbanded = 16,
}

/// The queue state the client keeps: in the Dungeon Finder (`joined`), waiting (`queued`), for which dungeons.
struct QueueState
{
    bool joined;
    bool queued;
    bool noPartial;
    bool achievements;
    const(uint)[] slots;
    string comment;
}

/// `SMSG_LFG_UPDATE_PLAYER`: a player's own queue state.
Packet lfgUpdatePlayer(UpdateType type, const QueueState state)
{
    ByteWriter w;
    w.put(cast(ubyte) type);
    w.put(ubyte(state.joined));
    if (state.joined)
    {
        w.put(ubyte(state.queued));
        w.put(ubyte(state.noPartial));
        w.put(ubyte(state.achievements));
        putSlots(w, state.slots, state.comment);
    }
    return Packet(Opcode.SMSG_LFG_UPDATE_PLAYER, w.data);
}

/// `SMSG_LFG_UPDATE_PARTY`: its group's queue state (`lfgJoined`: past the role check).
Packet lfgUpdateParty(UpdateType type, const QueueState state, bool lfgJoined)
{
    ByteWriter w;
    w.put(cast(ubyte) type);
    w.put(ubyte(state.joined));
    if (state.joined)
    {
        w.put(ubyte(lfgJoined));
        w.put(ubyte(state.queued));
        w.put(ubyte(state.noPartial));
        w.put(ubyte(state.achievements));
        foreach (i; 0 .. 3)
            w.put(ubyte(0)); // (the client's `LFGInfo.m_roles`)
        putSlots(w, state.slots, state.comment);
    }
    return Packet(Opcode.SMSG_LFG_UPDATE_PARTY, w.data);
}

private void putSlots(ref ByteWriter w, const(uint)[] slots, string comment)
{
    w.put(cast(ubyte) slots.length);
    foreach (slot; slots)
        w.put(slot);
    w.putCString(comment);
}

/// A role check's state as the client reads it: `inProgress` asks a member who has not answered; `aborted` says
/// the check was called off; `noRole` (a member declined) ends it with a sound. The others only end it.
enum RoleCheckState : uint
{
    none = 0,
    finished = 1,
    inProgress = 2,
    missingRole = 3,
    wrongRoles = 4,
    aborted = 5,
    noRole = 6,
}

/// A member in a role check.
struct RoleCheckMember
{
    ulong guid;
    bool confirmed;
    uint roles;
    ubyte level;
}

/// `SMSG_LFG_ROLE_CHECK_UPDATE`: how a group's role check stands (`beginning` on the first).
Packet lfgRoleCheckUpdate(RoleCheckState state, bool beginning, const(uint)[] slots,
    const(RoleCheckMember)[] members)
{
    ByteWriter w;
    w.put(cast(uint) state);
    w.put(ubyte(beginning));
    w.put(cast(ubyte) slots.length);
    foreach (slot; slots)
        w.put(slot);
    w.put(cast(ubyte) members.length);
    foreach (ref member; members)
    {
        w.put(member.guid);
        w.put(ubyte(member.confirmed));
        w.put(member.roles);
        w.put(member.level);
    }
    return Packet(Opcode.SMSG_LFG_ROLE_CHECK_UPDATE, w.data);
}

/// `SMSG_LFG_ROLE_CHOSEN`: member `guid` answered the role check (`accepted` false: it declined).
Packet lfgRoleChosen(ulong guid, bool accepted, uint roles)
{
    ByteWriter w;
    w.put(guid);
    w.put(ubyte(accepted));
    w.put(roles);
    return Packet(Opcode.SMSG_LFG_ROLE_CHOSEN, w.data);
}

/// A proposal's state (`SMSG_LFG_PROPOSAL_UPDATE`'s): the client only hands it to the frame.
enum ProposalState : ubyte
{
    initiating = 0,
    failed = 1,
    succeeded = 2,
}

/// A member of a proposal as one player sees it.
struct ProposalMemberView
{
    uint roles;      /// the role it would take
    bool isMe;
    bool inDungeon;  /// already in the dungeon (a group that lost a member)
    bool sameGroup;  /// in the player's own group
    bool answered;
    bool accepted;
}

/**
 * `SMSG_LFG_PROPOSAL_UPDATE`: the dungeon offered (`slot`; a random dungeon's for those who asked for one), the
 * proposal's state and id, the bosses already killed there, and its members (the client reads five at most). The
 * client shows a new proposal unless `silent`; a member who answered without accepting ends it: the player's own
 * answer "You declined", another of its group's "A member of your group declined".
 */
Packet lfgProposalUpdate(uint slot, ProposalState state, uint id, uint bossesKilled, bool silent,
    const(ProposalMemberView)[] members)
{
    ByteWriter w;
    w.put(slot);
    w.put(cast(ubyte) state);
    w.put(id);
    w.put(bossesKilled);
    w.put(ubyte(silent));
    w.put(cast(ubyte) members.length);
    foreach (ref m; members)
    {
        w.put(m.roles);
        w.put(ubyte(m.isMe));
        w.put(ubyte(m.inDungeon));
        w.put(ubyte(m.sameGroup));
        w.put(ubyte(m.answered));
        w.put(ubyte(m.accepted));
    }
    return Packet(Opcode.SMSG_LFG_PROPOSAL_UPDATE, w.data);
}

/// The wait the queue tells: in seconds, -1 for not known.
struct QueueWait
{
    int average = -1;
    int tank = -1, healer = -1, damage = -1;
    int mine = -1;
}

/// `SMSG_LFG_QUEUE_STATUS`: the wait for `slot`, what the group still needs, and how long it has waited.
Packet lfgQueueStatus(uint slot, const ref QueueWait wait, ubyte tanks, ubyte healers, ubyte damage,
    uint secondsQueued)
{
    ByteWriter w;
    w.put(slot);
    w.put(wait.average);
    w.put(wait.tank);
    w.put(wait.healer);
    w.put(wait.damage);
    w.put(wait.mine);
    w.put(tanks);
    w.put(healers);
    w.put(damage);
    w.put(secondsQueued);
    return Packet(Opcode.SMSG_LFG_QUEUE_STATUS, w.data);
}

unittest
{
    static immutable items = [DungeonRewardItem(47241, 62992, 2)];
    const p = lfgPlayerInfo([DungeonReward(261 | 6 << 24, false, 148000, 0, 0, 0, items)],
        [DungeonLock(205 | 5 << 24, LockReason.levelTooLow)]);
    assert(p.opcode == Opcode.SMSG_LFG_PLAYER_INFO);
    const(ubyte)[] want = [1, 5, 1, 0, 6, 0, 0x20, 0x42, 2, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, // one reward
        1, 0x89, 0xB8, 0, 0, 0x10, 0xF6, 0, 0, 2, 0, 0, 0, // its item
        1, 0, 0, 0, 205, 0, 0, 5, 2, 0, 0, 0]; // one lock
    assert(p.body_ == want);
    const q = lfgPartyInfo([MemberLocks(2, [DungeonLock(205 | 5 << 24, LockReason.raidLocked)])]);
    assert(q.body_ == [1, 2, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 205, 0, 0, 5, 6, 0, 0, 0]);
}

unittest
{
    import dmangos.bytes : ByteReader;
    import dmangos.serialization : deserialize;

    // A join as `CGLookingForGroup::Join` writes it: tank and damage, one random dungeon, no comment.
    const(ubyte)[] join = [0x0A, 0, 0, 0, 0, 0, 1, 5, 1, 0, 6, 3, 0, 0, 0, 0];
    auto reader = ByteReader(join);
    const j = deserialize!ClientLfgJoin(reader);
    assert(j.roles == 0x0A && j.slots == [261 | 6 << 24] && j.comment == "");

    const state = QueueState(true, true, false, false, [261 | 6 << 24], "hi");
    assert(lfgUpdatePlayer(UpdateType.joined, state).body_ == [5, 1, 1, 0, 0, 1, 5, 1, 0, 6, 'h', 'i', 0]);
    assert(lfgUpdatePlayer(UpdateType.removed, QueueState.init).body_ == [7, 0]);
    assert(lfgUpdateParty(UpdateType.joined, state, false).body_
        == [5, 1, 0, 1, 0, 0, 0, 0, 0, 1, 5, 1, 0, 6, 'h', 'i', 0]);
    assert(lfgJoinResult(JoinResult.deserterPlayer).body_ == [12, 0, 0, 0, 0, 0, 0, 0]);
    assert(lfgJoinResult(JoinResult.noSlotsParty, 0, [MemberLocks(2, null)]).body_
        == [6, 0, 0, 0, 0, 0, 0, 0, 1, 2, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]);
    assert(lfgRoleCheckUpdate(RoleCheckState.inProgress, true, [261 | 6 << 24], [RoleCheckMember(2, true, 3, 80)])
        .body_ == [2, 0, 0, 0, 1, 1, 5, 1, 0, 6, 1, 2, 0, 0, 0, 0, 0, 0, 0, 1, 3, 0, 0, 0, 80]);
    assert(lfgRoleChosen(2, true, 8).body_ == [2, 0, 0, 0, 0, 0, 0, 0, 1, 8, 0, 0, 0]);
    assert(lfgTeleportDenied(TeleportDenied.dead).body_ == [1, 0, 0, 0]);
    const vote = BootVoteView(inProgress: true, voted: true, agrees: true, target: 3, votes: 1, agreeing: 1,
        secondsLeft: 60, needed: 3, reason: "afk");
    assert(lfgBootProposalUpdate(vote).body_ == [1, 1, 1, 3, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0, 60, 0, 0,
        0, 3, 0, 0, 0, 'a', 'f', 'k', 0]);
    const reward = DungeonReward(261 | 6 << 24, done: true, money: 2, xp: 3, items: [DungeonRewardItem(4, 5, 1)]);
    assert(lfgPlayerReward(261 | 6 << 24, 206 | 1 << 24, reward).body_ == [5, 1, 0, 6, 206, 0, 0, 1, 1, 0, 0, 0, 0,
        2, 0, 0, 0, 3, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 4, 0, 0, 0, 5, 0, 0, 0, 1, 0, 0, 0]);
    assert(lfgProposalUpdate(206 | 1 << 24, ProposalState.initiating, 3, 0, false,
        [ProposalMemberView(8, isMe: true), ProposalMemberView(2, sameGroup: true, answered: true, accepted: true)])
        .body_ == [206, 0, 0, 1, 0, 3, 0, 0, 0, 0, 0, 0, 0, 0, 2, 8, 0, 0, 0, 1, 0, 0, 0, 0, 2, 0, 0, 0, 0, 0, 1, 1,
            1]);
    QueueWait wait;
    ubyte[] status = [5, 1, 0, 6];
    foreach (i; 0 .. 5 * 4)
        status ~= 0xFF; // five waits, not known (-1)
    status ~= [1, 1, 2, 30, 0, 0, 0];
    assert(lfgQueueStatus(261 | 6 << 24, wait, 1, 1, 2, 30).body_ == status);
}
