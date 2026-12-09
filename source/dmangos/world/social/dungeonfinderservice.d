/**
 * 3.3.5a's Dungeon Finder queue at work: the group service's part (on the coordinator in a cluster) that takes the
 * players' joins, role check answers and leaves (`GroupOp.dungeonJoin`, `dungeonRoles`, `dungeonLeave`), keeps
 * the queue (`dmangos.world.social.dungeonqueue`), and tells the players how they stand, wherever they are.
 *
 * A player's own node checks what only it can see before it sends a join or an answer: its roles against its class,
 * its locks (`dmangos.world.social.dungeonfinder`), a deserter's or random dungeon cooldown's debuff. What the
 * coordinator checks is the group's: led by the one joining, a party (not a raid) of members all online, roles that
 * make a group, a dungeon open to all.
 *
 * A ticket ends when its player or group leaves the queue (any member's leave ends its group's), when the group
 * changes (a member joins or goes, a new leader), when a member logs out, or when a player alone joins a group.
 */
module dmangos.world.social.dungeonfinderservice;

import dmangos.cluster.protocol : GroupCommand, GroupOp;
import dmangos.protocol.dungeonfinder : DungeonLock, JoinResult, lfgJoinResult, lfgQueueStatus, lfgRoleCheckUpdate,
    lfgRoleChosen, lfgUpdateParty, lfgUpdatePlayer, MemberLocks, QueueState, QueueWait, RoleCheckMember,
    RoleCheckState, UpdateType;
import dmangos.protocol.packet : Packet;
import dmangos.world.data.clientdata : LfgDungeonEntry;
import dmangos.world.social.dungeonqueue;
import dmangos.world.social.group : Group, GroupDirectory, Groups;
import std.typecons : Flag, No, Yes;

/// See the module documentation.
final class DungeonFinderService
{
    DungeonQueue queue;

    // What it uses, handed at construction.
    private Groups groups;
    private GroupDirectory directory;
    private const(LfgDungeonEntry)[] rows;      /// `LFGDungeons.dbc`
    private bool delegate(ulong guid) online;  /// whether a player is online on any node

    ///
    this(Groups groups, GroupDirectory directory, const(LfgDungeonEntry)[] rows, bool delegate(ulong guid) online)
    {
        this.groups = groups;
        this.directory = directory;
        this.rows = rows;
        this.online = online;
    }

    /// A player's Dungeon Finder command.
    void run(const GroupCommand c)
    {
        switch (c.op)
        {
        case GroupOp.dungeonJoin:
            return join(c);
        case GroupOp.dungeonRoles:
            return answer(c);
        case GroupOp.dungeonLeave:
            return leave(c.guid);
        default:
            return;
        }
    }

    /// Player `guid` logged out: alone, its ticket ends; in a group's, the group's, which the others are told.
    void logout(ulong guid)
    {
        auto t = queue.ticketOf(guid);
        if (t is null)
            return;
        const id = t.id;
        if (t.group)
        {
            if (t.checking)
                tellAll(*t, roleCheck(*t, RoleCheckState.aborted), guid);
            tellAll(*t, lfgUpdateParty(UpdateType.memberOffline, QueueState.init, lfgJoined: false), guid);
        }
        queue.remove(id);
    }

    /// `ms` passed: role checks that ran out of time fail, and tickets whose player or group changed end.
    void tick(long ms)
    {
        foreach (id; queue.update(ms))
            if (auto t = queue.ticket(id))
                fail(*t, RoleCheckState.missingRole, lfgJoinResult(JoinResult.roleCheckFailed, 3));
        foreach (id; ticketIds())
        {
            auto t = queue.ticket(id);
            if (t is null)
                continue;
            const first = t.members[0].guid;
            if (!t.group)
            {
                if (!online(first))
                    queue.remove(id);
                else if (groups.of(first) !is null)
                    end(*t, UpdateType.removed);
                continue;
            }
            auto group = groups.byId.get(t.group, null);
            if (group is null || group.leader != first || !sameMembers(*t, group))
                end(*t, UpdateType.removed);
        }
    }

private:
    void join(const ref GroupCommand c)
    {
        const ask = DungeonAsk.of(c.number);
        uint[] asked;
        DungeonLock[] locks;
        if (!readDungeonNumbers(c.numbers, asked, locks))
            return;
        if (c.number2)
            return send(c.guid, lfgJoinResult(cast(JoinResult) c.number2));
        if (auto old = queue.ticketOf(c.guid))
        {
            if (old.checking)
                return; // (its group's role check goes on)
            queue.remove(old.id);
        }
        if (asked.length == 0 || asked.length > ubyte.max)
            return send(c.guid, lfgJoinResult(JoinResult.invalidSlot));
        if (mixesRandom(asked))
            return send(c.guid, lfgJoinResult(JoinResult.mismatchedSlots));
        if (ask.randomCooldown && asksRandom(asked))
            return send(c.guid, lfgJoinResult(JoinResult.randomCooldownPlayer));
        if (!(ask.roles & groupRoles))
            return send(c.guid, lfgJoinResult(JoinResult.internalError));
        const wanted = dungeonsAsked(asked, rows);
        if (!wanted.length)
            return send(c.guid, lfgJoinResult(JoinResult.invalidSlot));

        DungeonTicket t;
        t.asked = asked;
        t.comment = c.text;
        t.noPartial = ask.noPartial;
        t.achievements = ask.achievements;
        t.members = [DungeonSeeker(c.guid, ask.roles, ask.level, answered: true, locks: locks)];
        auto group = groups.of(c.guid);
        if (group is null)
        {
            t.dungeons = openTo(wanted, [locks]);
            if (!t.dungeons.length)
                return send(c.guid, lfgJoinResult(JoinResult.noSlotsPlayer));
            const ticket = queue.ticket(queue.add(t));
            send(c.guid, lfgJoinResult(JoinResult.ok));
            send(c.guid, lfgUpdatePlayer(UpdateType.joined, stateOf(*ticket)));
            return sendStatus(*ticket);
        }
        if (!group.isLeader(c.guid))
            return; // (the client offers its leader alone to join for the group)
        if (group.isRaid || group.members.length > tanksWanted + healersWanted + damageWanted)
            return send(c.guid, lfgJoinResult(JoinResult.tooManyMembers));
        foreach (ref m; group.members)
            if (!online(m.guid))
                return send(c.guid, lfgJoinResult(JoinResult.membersNotPresent));
        foreach (ref m; group.members)
        {
            if (queue.ticketOf(m.guid) !is null)
                leave(m.guid); // a member alone in the queue leaves it for its group's
            if (m.guid != c.guid)
                t.members ~= DungeonSeeker(m.guid);
        }
        t.group = group.id;
        t.checking = true;
        t.checkLeftMs = roleCheckTime;
        const ticket = queue.ticket(queue.add(t));
        tellAll(*ticket, roleCheck(*ticket, RoleCheckState.inProgress, Yes.beginning));
        tellAll(*ticket, lfgUpdateParty(UpdateType.joined, stateOf(*ticket), lfgJoined: false));
    }

    // A member's answer to its group's role check.
    void answer(const ref GroupCommand c)
    {
        auto t = queue.ticketOf(c.guid);
        if (t is null || !t.checking)
            return;
        auto m = t.member(c.guid);
        if (m.answered)
            return;
        uint[] asked;
        DungeonLock[] locks;
        if (!readDungeonNumbers(c.numbers, asked, locks))
            return;
        if (c.number2)
            return fail(*t, RoleCheckState.wrongRoles, lfgJoinResult(forGroup(cast(JoinResult) c.number2)));
        const ask = DungeonAsk.of(c.number);
        if (ask.randomCooldown && asksRandom(t.asked))
            return fail(*t, RoleCheckState.wrongRoles, lfgJoinResult(JoinResult.randomCooldownParty));
        if (!(ask.roles & groupRoles))
        {
            tellAll(*t, lfgRoleChosen(c.guid, accepted: false, roles: 0));
            return fail(*t, RoleCheckState.noRole);
        }
        m.roles = ask.roles;
        m.level = ask.level;
        m.locks = locks;
        m.answered = true;
        tellAll(*t, lfgRoleChosen(c.guid, accepted: true, roles: ask.roles));
        if (!t.allAnswered)
            return tellAll(*t, roleCheck(*t, RoleCheckState.inProgress));
        ubyte[3] needs;
        if (!rolesFill(t.roles, needs))
            return fail(*t, RoleCheckState.wrongRoles, lfgJoinResult(JoinResult.roleCheckFailed, 4));
        t.dungeons = openTo(dungeonsAsked(t.asked, rows), t.locks);
        if (!t.dungeons.length)
        {
            MemberLocks[] members;
            foreach (ref member; t.members)
                members ~= MemberLocks(member.guid, member.locks);
            return fail(*t, RoleCheckState.finished, lfgJoinResult(JoinResult.noSlotsParty, 0, members));
        }
        t.checking = false;
        tellAll(*t, roleCheck(*t, RoleCheckState.finished));
        tellAll(*t, lfgJoinResult(JoinResult.ok));
        tellAll(*t, lfgUpdateParty(UpdateType.addedToQueue, stateOf(*t), lfgJoined: true));
        sendStatus(*t);
    }

    // Player `guid` leaves the queue; any member's leave is its group's.
    void leave(ulong guid)
    {
        if (auto t = queue.ticketOf(guid))
            end(*t, UpdateType.removed);
    }

    // Ticket `t` ends: its players are told (`type`), and a role check under way is called off.
    void end(ref DungeonTicket t, UpdateType type)
    {
        const id = t.id;
        if (!t.group)
            send(t.members[0].guid, lfgUpdatePlayer(type, QueueState.init));
        else
        {
            if (t.checking)
                tellAll(t, roleCheck(t, RoleCheckState.aborted));
            tellAll(t, lfgUpdateParty(type, QueueState.init, lfgJoined: false));
        }
        queue.remove(id);
    }

    // A group's role check fails as `state`, with `result` (if any) told; its ticket ends.
    void fail(ref DungeonTicket t, RoleCheckState state, const(Packet)[] result...)
    {
        const id = t.id;
        tellAll(t, roleCheck(t, state));
        foreach (packet; result)
            tellAll(t, packet);
        tellAll(t, lfgUpdateParty(UpdateType.roleCheckFailed, QueueState.init, lfgJoined: false));
        queue.remove(id);
    }

    // Each member is told how long the wait is and what its group still needs.
    void sendStatus(const ref DungeonTicket t)
    {
        ubyte[3] needs;
        rolesFill(t.roles, needs);
        QueueWait wait; // (not yet known: no group has been made)
        const packet = lfgQueueStatus(t.asked[0], wait, needs[0], needs[1], needs[2], cast(uint)(t.waitedMs / 1000));
        tellAll(t, packet);
    }

    Packet roleCheck(const ref DungeonTicket t, RoleCheckState state, Flag!"beginning" beginning = No.beginning)
    {
        RoleCheckMember[] members;
        foreach (ref m; t.members)
            members ~= RoleCheckMember(m.guid, m.answered, m.roles, m.level);
        return lfgRoleCheckUpdate(state, beginning, t.asked, members);
    }

    static QueueState stateOf(const ref DungeonTicket t)
    {
        return QueueState(joined: true, queued: !t.checking, noPartial: t.noPartial, achievements: t.achievements,
            slots: t.asked, comment: t.comment);
    }

    // What a member's node refused it for, said of its group.
    static JoinResult forGroup(JoinResult result)
    {
        switch (result)
        {
        case JoinResult.deserterPlayer:
            return JoinResult.deserterParty;
        case JoinResult.randomCooldownPlayer:
            return JoinResult.randomCooldownParty;
        default:
            return result;
        }
    }

    static bool sameMembers(const ref DungeonTicket t, const Group group)
    {
        if (group.members.length != t.members.length)
            return false;
        foreach (ref m; group.members)
            if (t.member(m.guid) is null)
                return false;
        return true;
    }

    uint[] ticketIds()
    {
        uint[] ids;
        foreach (ref t; queue.tickets)
            ids ~= t.id;
        return ids;
    }

    void send(ulong guid, const Packet packet)
    {
        directory.deliverTo(guid, packet);
    }

    void tellAll(const ref DungeonTicket t, const Packet packet, ulong except = 0)
    {
        foreach (ref m; t.members)
            if (m.guid != except)
                directory.deliverTo(m.guid, packet);
    }

}

unittest
{
    import dmangos.world.data.database.memory : MemoryWorldDatabase;
    import dmangos.world.session.opcodes : Opcode;
    import dmangos.world.social.dungeonfinder : lfgRandomType;
    import dmangos.world.data.clientdata : lfgListed;
    import dmangos.world.social.group : FakeDirectory, FakePlayer;

    auto directory = new FakeDirectory;
    auto groups = new Groups(new MemoryWorldDatabase, directory, 10);
    FakePlayer[4] players;
    foreach (i; 1 .. 4)
        directory.players[i] = players[i] = new FakePlayer(i, "P" ~ cast(char)('0' + i));
    LfgDungeonEntry random, keep;
    random.id = 261;
    random.type = lfgRandomType;
    random.flags = lfgListed;
    random.group = 4;
    keep.id = 202;
    keep.type = 1;
    keep.flags = lfgListed;
    keep.group = 4;
    auto service = new DungeonFinderService(groups, directory, [random, keep], (ulong guid) => (guid in directory.players) !is null);
    enum uint slot = 261 | lfgRandomType << 24;

    GroupCommand command(ulong guid, GroupOp op, ubyte roles, const(uint)[] asked = [slot], uint refusal = 0,
        bool cooldown = false)
    {
        const ask = DungeonAsk(roles, 80, noPartial: false, achievements: false, randomCooldown: cooldown);
        return GroupCommand(guid, "", 1, staff: false, op, 0, "", "", ask.packed, refusal, dungeonNumbers(asked, null));
    }

    // Alone: taken at once, and told so; out again on leaving.
    service.run(command(1, GroupOp.dungeonJoin, DungeonRole.damage));
    assert(players[1].take() == [Opcode.SMSG_LFG_JOIN_RESULT, Opcode.SMSG_LFG_UPDATE_PLAYER,
        Opcode.SMSG_LFG_QUEUE_STATUS]);
    assert(service.queue.ticketOf(1).dungeons == [202]);
    service.run(command(1, GroupOp.dungeonLeave, 0));
    assert(players[1].take() == [Opcode.SMSG_LFG_UPDATE_PLAYER] && service.queue.tickets.length == 0);
    // Locked out of every dungeon of the random one, or on its cooldown: refused.
    service.run(GroupCommand(1, "", 1, staff: false, GroupOp.dungeonJoin, 0, "", "",
        DungeonAsk(DungeonRole.damage, 80).packed, 0, dungeonNumbers([slot], [DungeonLock(202 | 1 << 24, 2)])));
    service.run(command(1, GroupOp.dungeonJoin, DungeonRole.damage, [slot], 0, cooldown: true));
    service.run(command(1, GroupOp.dungeonJoin, DungeonRole.damage, [slot], JoinResult.deserterPlayer));
    assert(players[1].take() == [Opcode.SMSG_LFG_JOIN_RESULT, Opcode.SMSG_LFG_JOIN_RESULT,
        Opcode.SMSG_LFG_JOIN_RESULT] && service.queue.tickets.length == 0);

    // A party: its leader joins as its tank, and the others are asked.
    auto group = groups.newGroup();
    assert(group.addLeaderInvite(1, "P1"));
    group.create();
    assert(group.addMember(2, "P2") && group.addMember(3, "P3"));
    foreach (p; players[1 .. 4])
        p.take();
    service.run(command(2, GroupOp.dungeonJoin, DungeonRole.tank)); // (not its leader: ignored)
    service.run(command(1, GroupOp.dungeonJoin, DungeonRole.tank | DungeonRole.leader));
    foreach (p; players[1 .. 4])
        assert(p.take() == [Opcode.SMSG_LFG_ROLE_CHECK_UPDATE, Opcode.SMSG_LFG_UPDATE_PARTY]);
    service.run(command(2, GroupOp.dungeonRoles, DungeonRole.healer, null));
    assert(players[3].take() == [Opcode.SMSG_LFG_ROLE_CHOSEN, Opcode.SMSG_LFG_ROLE_CHECK_UPDATE]);
    service.run(command(3, GroupOp.dungeonRoles, DungeonRole.damage, null));
    assert(players[3].take() == [Opcode.SMSG_LFG_ROLE_CHOSEN, Opcode.SMSG_LFG_ROLE_CHECK_UPDATE,
        Opcode.SMSG_LFG_JOIN_RESULT, Opcode.SMSG_LFG_UPDATE_PARTY, Opcode.SMSG_LFG_QUEUE_STATUS]);
    assert(!service.queue.ticketOf(3).checking);
    // A member leaving the group ends its ticket.
    group.removeMember(3, imported!"dmangos.world.social.group".RemoveMethod.leave);
    foreach (p; players[1 .. 4])
        p.take();
    service.tick(1000);
    assert(service.queue.tickets.length == 0 && players[1].take() == [Opcode.SMSG_LFG_UPDATE_PARTY]);

    // A member declining ends the check; so does its running out of time.
    service.run(command(1, GroupOp.dungeonJoin, DungeonRole.tank | DungeonRole.leader));
    service.run(command(2, GroupOp.dungeonRoles, 0, null));
    assert(service.queue.tickets.length == 0);
    assert(players[1].take()[$ - 3 .. $] == [Opcode.SMSG_LFG_ROLE_CHOSEN, Opcode.SMSG_LFG_ROLE_CHECK_UPDATE,
        Opcode.SMSG_LFG_UPDATE_PARTY]);
    service.run(command(1, GroupOp.dungeonJoin, DungeonRole.tank | DungeonRole.leader));
    service.tick(roleCheckTime);
    assert(service.queue.tickets.length == 0);
    assert(players[2].take()[$ - 3 .. $] == [Opcode.SMSG_LFG_ROLE_CHECK_UPDATE, Opcode.SMSG_LFG_JOIN_RESULT,
        Opcode.SMSG_LFG_UPDATE_PARTY]);
    // Two tanks make no group.
    service.run(command(1, GroupOp.dungeonJoin, DungeonRole.tank | DungeonRole.leader));
    service.run(command(2, GroupOp.dungeonRoles, DungeonRole.tank, null));
    assert(service.queue.tickets.length == 0);
}
