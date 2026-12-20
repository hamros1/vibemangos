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
 *
 * Each second the queue is searched for tickets that make a group (`dmangos.world.social.dungeonmatch`); they are
 * offered one of the dungeons open to them all, at random. When all accept, the largest of their groups takes the
 * others in (a new group is made if they came alone, led by the first who offered to lead, else by the one who
 * waited longest), and becomes the Dungeon Finder's group for the dungeon: set to its difficulty, each member in its
 * role. Each member's node then takes it into the dungeon. One who declines, leaves or logs out, or does not answer
 * in time, leaves the queue with its ticket; the others wait again.
 */
module dmangos.world.social.dungeonfinderservice;

import dmangos.cluster.protocol : DungeonFinderOrder, DungeonOrder, GroupCommand, GroupOp;
import dmangos.protocol.dungeonfinder : DungeonLock, JoinResult, lfgJoinResult, lfgProposalUpdate, lfgQueueStatus,
    lfgRoleCheckUpdate, lfgRoleChosen, lfgUpdateParty, lfgUpdatePlayer, MemberLocks, ProposalMemberView,
    ProposalState, QueueState, RoleCheckMember, RoleCheckState, UpdateType;
import dmangos.protocol.packet : Packet;
import dmangos.world.data.clientdata : LfgDungeonEntry;
import dmangos.world.social.dungeonfinder : lfgRandomType, rewardsSeeker;
import dmangos.world.social.dungeonmatch : DungeonMatch, findMatch;
import dmangos.world.social.dungeonqueue;
import dmangos.world.social.group : Group, GroupDirectory, Groups, RemoveMethod;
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
    private string delegate(ulong guid) nameOf; /// a player's name, wherever it is online
    /// Has a player's node do what the Dungeon Finder decided for it (take it in, its group made).
    private void delegate(const DungeonFinderOrder order) order;
    /// Which of `count` dungeons a match is offered (at random; tests choose).
    size_t delegate(size_t count) pick;

    ///
    this(Groups groups, GroupDirectory directory, const(LfgDungeonEntry)[] rows, bool delegate(ulong guid) online,
        string delegate(ulong guid) nameOf, void delegate(const DungeonFinderOrder order) order)
    {
        this.groups = groups;
        this.directory = directory;
        this.rows = rows;
        this.online = online;
        this.nameOf = nameOf;
        this.order = order;
        pick = (size_t count) {
            import std.random : uniform;

            return uniform(size_t(0), count);
        };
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
        case GroupOp.dungeonProposal:
            return answerProposal(c);
        case GroupOp.dungeonDone:
            if (auto group = groups.of(c.guid))
                group.dungeonFinished(c.number);
            return;
        case GroupOp.dungeonKickVote:
            return kickVote(c.guid, c.number != 0);
        case GroupOp.dungeonStatus:
            return sendQueueView(c.guid);
        default:
            return;
        }
    }

    /// Send the active pane first and clear the other pane. Only a waiting ticket appears queued.
    private void sendQueueView(ulong guid)
    {
        const group = groups.of(guid);
        auto ticket = queue.ticketOf(guid);
        if (ticket !is null && (ticket.group != (group is null ? 0 : group.id)
            || (group !is null && !sameMembers(*ticket, group))))
            ticket = null;
        const state = ticket is null ? QueueState.init : stateOf(*ticket);
        if (group !is null)
        {
            send(guid, lfgUpdateParty(UpdateType.status, state, lfgJoined: ticket !is null && !ticket.checking));
            send(guid, lfgUpdatePlayer(UpdateType.status, QueueState.init));
        }
        else
        {
            send(guid, lfgUpdatePlayer(UpdateType.status, state));
            send(guid, lfgUpdateParty(UpdateType.status, QueueState.init, lfgJoined: false));
        }
    }

    /// Player `guid` logged out: alone, its ticket ends; in a group's, the group's, which the others are told.
    void logout(ulong guid)
    {
        auto t = queue.ticketOf(guid);
        if (t is null)
            return;
        const id = t.id;
        if (t.proposal)
            failProposal(t.proposal, [id], UpdateType.proposalFailed, except: guid);
        else if (t.group)
        {
            if (t.checking)
                tellAll(*t, roleCheck(*t, RoleCheckState.aborted), guid);
            tellAll(*t, lfgUpdateParty(UpdateType.memberOffline, QueueState.init, lfgJoined: false), guid);
        }
        queue.remove(id);
    }

    /// `ms` passed: role checks and proposals that ran out of time fail, tickets whose player or group changed end,
    /// and tickets that make a group are offered a dungeon.
    void tick(long ms)
    {
        uint[] lateProposals;
        foreach (id; queue.update(ms, lateProposals))
            if (auto t = queue.ticket(id))
                fail(*t, RoleCheckState.missingRole, lfgJoinResult(JoinResult.roleCheckFailed, 3));
        foreach (id; lateProposals)
            if (auto p = queue.proposal(id))
                failProposal(id, p.unanswered, UpdateType.proposalFailed);
        foreach (id; ticketIds())
        {
            auto t = queue.ticket(id);
            if (t is null)
                continue;
            const first = t.members[0].guid;
            if (!t.group)
            {
                if (!online(first))
                {
                    if (t.proposal)
                        failProposal(t.proposal, [id], UpdateType.proposalFailed);
                    queue.remove(id);
                }
                else if (groups.of(first) !is null)
                    end(*t, UpdateType.removed);
                continue;
            }
            auto group = groups.byId.get(t.group, null);
            if (group is null || group.leader != first || !sameMembers(*t, group))
                end(*t, UpdateType.removed);
        }
        offerDungeons();
        foreach (ref vote; queue.kickVotes)
            vote.leftMs -= ms;
        foreach (group; kickVoteGroups())
            settleKickVote(group);
    }

    /**
     * 3.3.5a: in group `group`, the Dungeon Finder's, `asker` asks to put `target` out, for `reason`: the other members
     * but the target vote, the asker agreeing; `kickVotesNeeded` must agree (fewer in a smaller group), within
     * `kickVoteTime`. One vote a group at a time.
     */
    void startKickVote(Group group, ulong asker, ulong target, string reason)
    {
        if (asker == target || !group.isMember(target) || kickVoteOf(group.id) !is null || group.members.length < 3)
            return;
        queue.kickVotes ~= KickVote(group.id, target, reason, [asker], [true], kickVoteTime);
        tellKickVote(*kickVoteOf(group.id), group, inProgress: true);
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
        if (group.dungeonSlot && !(group.dungeonFlags & dungeonDone))
        {
            // a group the Dungeon Finder made, short of a member: for its own dungeon alone, as the client offers
            if (wanted != [group.dungeonSlot & 0xFF_FFFF])
                return send(c.guid, lfgJoinResult(JoinResult.invalidSlot));
            t.backfill = true;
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

    // Ticket `t` ends: its players are told (`type`), and a role check under way is called off; a proposal it is in
    // fails.
    void end(ref DungeonTicket t, UpdateType type)
    {
        const id = t.id;
        if (t.proposal)
            return failProposal(t.proposal, [id], type);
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
        const wait = queue.waits.estimate(t.asked[0] & 0xFF_FFFF, t.members[0].roles, needs, alone: !t.group);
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
        return QueueState(joined: true, queued: t.waiting, noPartial: t.noPartial, achievements: t.achievements,
            slots: t.asked, comment: t.comment);
    }

    // A member's vote on putting another out of its group.
    void kickVote(ulong guid, bool agrees)
    {
        auto group = groups.of(guid);
        auto vote = group is null ? null : kickVoteOf(group.id);
        bool before;
        if (vote is null || vote.target == guid || vote.voted(guid, before))
            return;
        vote.voters ~= guid;
        vote.agreed ~= agrees;
        settleKickVote(group.id);
    }

    // Group `id`'s vote, told as it stands; ended when enough agree (the member is put out), when it can no longer
    // pass, or when its time is up.
    void settleKickVote(uint id)
    {
        auto vote = kickVoteOf(id);
        auto group = groups.byId.get(id, null);
        if (vote is null)
            return;
        if (group is null || !group.isMember(vote.target))
            return dropKickVote(id);
        const needed = neededToKick(group);
        const voters = group.members.length - 1;
        const unanswered = voters > vote.voters.length ? voters - vote.voters.length : 0;
        const passed = vote.agreeing >= needed;
        const over = passed || vote.leftMs <= 0 || vote.agreeing + unanswered < needed;
        tellKickVote(*vote, group, inProgress: !over);
        if (!over)
            return;
        const target = vote.target;
        dropKickVote(id);
        if (passed)
            group.removeMember(target, RemoveMethod.kick);
    }

    // Vote `vote` as each member but its target sees it.
    void tellKickVote(const ref KickVote vote, const Group group, bool inProgress)
    {
        import dmangos.protocol.dungeonfinder : BootVoteView, lfgBootProposalUpdate;

        foreach (ref m; group.members)
            if (m.guid != vote.target)
            {
                BootVoteView view;
                view.inProgress = inProgress;
                view.voted = vote.voted(m.guid, view.agrees);
                view.target = vote.target;
                view.votes = cast(uint) vote.voters.length;
                view.agreeing = vote.agreeing;
                view.secondsLeft = vote.leftMs > 0 ? cast(uint)(vote.leftMs / 1000) : 0;
                view.needed = neededToKick(group);
                view.reason = vote.reason;
                send(m.guid, lfgBootProposalUpdate(view));
            }
    }

    static uint neededToKick(const Group group)
    {
        const voters = cast(uint) group.members.length - 1;
        return voters < kickVotesNeeded ? voters : kickVotesNeeded;
    }

    KickVote* kickVoteOf(uint group)
    {
        foreach (ref vote; queue.kickVotes)
            if (vote.group == group)
                return &vote;
        return null;
    }

    uint[] kickVoteGroups()
    {
        uint[] ids;
        foreach (ref vote; queue.kickVotes)
            ids ~= vote.group;
        return ids;
    }

    void dropKickVote(uint group)
    {
        foreach (i, ref vote; queue.kickVotes)
            if (vote.group == group)
                return cast(void)(queue.kickVotes = queue.kickVotes[0 .. i] ~ queue.kickVotes[i + 1 .. $]);
    }

    // Every match the queue makes is offered its dungeon: its tickets wait no more, and their players are asked.
    void offerDungeons()
    {
        DungeonMatch match;
        while (findMatch(queue.tickets, match))
        {
            const id = queue.propose(match.dungeons[pick(match.dungeons.length)], match.members);
            const p = queue.proposal(id);
            foreach (ticketId; p.tickets)
                if (const t = queue.ticket(ticketId))
                    tellQueue(*t, UpdateType.proposalBegins);
            tellProposal(*p, ProposalState.initiating);
        }
    }

    // A player's answer to the dungeon offered.
    void answerProposal(const ref GroupCommand c)
    {
        const t = queue.ticketOf(c.guid);
        auto p = queue.proposal(c.number);
        if (t is null || p is null || t.proposal != p.id)
            return;
        auto m = p.member(c.guid);
        if (m is null || m.answered)
            return;
        m.answered = true;
        m.accepted = c.number2 != 0;
        if (!m.accepted)
            return failProposal(p.id, [t.id], UpdateType.proposalDeclined);
        if (!p.accepted)
            return tellProposal(*p, ProposalState.initiating);
        groupFound(p.id);
    }

    /**
     * Proposal `id` fails: the tickets `out_` (of those who declined, left or did not answer) end as `why`, and the
     * others wait again in their places. Its players see how it ended (but `except`, gone).
     */
    void failProposal(uint id, const(uint)[] out_, UpdateType why, ulong except = 0)
    {
        import std.algorithm.searching : canFind;

        const p = queue.proposal(id);
        if (p is null)
            return;
        const proposal = DungeonProposal(p.id, p.dungeon, p.members.dup, p.leftMs);
        foreach (ref m; proposal.members)
            if (m.guid != except)
                send(m.guid, proposalUpdate(proposal, m.guid, ProposalState.failed));
        queue.dropProposal(id);
        foreach (ticketId; proposal.tickets)
        {
            auto t = queue.ticket(ticketId);
            if (t is null)
                continue;
            if (out_.canFind(ticketId))
            {
                end(*t, why);
                continue;
            }
            tellQueue(*t, UpdateType.proposalFailed); // (in the queue again: the client says the proposal failed)
            sendStatus(*t);
        }
    }

    // Every player of proposal `id` accepted: their group is made for its dungeon, and each is taken in.
    void groupFound(uint id)
    {
        const p = queue.proposal(id);
        const proposal = DungeonProposal(p.id, p.dungeon, p.members.dup, p.leftMs);
        tellProposal(proposal, ProposalState.succeeded);
        DungeonTicket[] tickets;
        foreach (ticketId; proposal.tickets)
            if (auto t = queue.ticket(ticketId))
            {
                tickets ~= *t;
                if (t.group)
                    tellAll(*t, lfgUpdateParty(UpdateType.groupFound, QueueState.init, lfgJoined: false));
                else
                    send(t.members[0].guid, lfgUpdatePlayer(UpdateType.groupFound, QueueState.init));
            }
        queue.dropProposal(id);
        foreach (ref t; tickets)
        {
            if (!t.backfill) // (a group already in its dungeon waits for one more, not to be placed)
                foreach (ref m; proposal.members)
                    if (m.ticket == t.id)
                        queue.waits.record(t.asked[0] & 0xFF_FFFF, m.role, t.waitedMs);
            queue.remove(t.id);
        }
        uint[ulong] randoms;
        foreach (ref t; tickets)
            foreach (asked; t.asked) // (a holiday's only if that is where they go)
                if (asked >> 24 == lfgRandomType || (rewardsSeeker(asked) && (asked & 0xFF_FFFF) == proposal.dungeon))
                    foreach (ref m; t.members)
                        randoms[m.guid] = asked & 0xFF_FFFF;
        bool[ulong] inside; // (a backfill's group: there already)
        foreach (ref t; tickets)
            if (t.backfill)
                foreach (ref m; t.members)
                    inside[m.guid] = true;
        if (formGroup(proposal, tickets, randoms) is null)
            return;
        foreach (ref m; proposal.members)
            if (m.guid !in inside)
                order(DungeonFinderOrder(m.guid, DungeonOrder.enter, proposal.dungeon, randoms.get(m.guid, 0u)));
    }

    /**
     * The group of `proposal`'s players: the largest of their groups, which takes the others in (out of theirs), or
     * a new one; made the Dungeon Finder's group for the dungeon, in its difficulty, each member in its role (and
     * with the random dungeon it queued for, from `randoms`).
     */
    Group formGroup(const ref DungeonProposal proposal, const(DungeonTicket)[] tickets, const uint[ulong] randoms)
    {
        const row = rowOf(proposal.dungeon);
        if (row is null)
            return null;
        Group kept;
        foreach (ref t; tickets)
            if (auto group = t.group ? groups.byId.get(t.group, null) : null)
                if (kept is null || t.backfill || (group.members.length > kept.members.length && !kept.dungeonSlot))
                    kept = group;
        if (kept is null)
        {
            const leader = leaderOf(proposal, tickets);
            kept = groups.newGroup();
            if (!kept.addLeaderInvite(leader, nameOf(leader)))
                return null;
            kept.create();
        }
        ubyte[ulong] roles;
        foreach (ref m; proposal.members)
        {
            roles[m.guid] = m.role;
            if (kept.isMember(m.guid))
                continue;
            if (auto old = groups.of(m.guid))
                old.removeMember(m.guid, RemoveMethod.leave);
            kept.addMember(m.guid, nameOf(m.guid));
        }
        if (kept.difficulty != row.difficulty)
            kept.setDifficulty(cast(ubyte) row.difficulty);
        foreach (ref t; tickets)
            if (!t.backfill)
                foreach (ref m; t.members)
                    kept.queuedIn[m.guid] = t.id;
        kept.formedForDungeon(row.slot, roles, randoms);
        return kept;
    }

    // Who leads a new group: the first who offered to (the leader's role), else the one who waited longest.
    static ulong leaderOf(const ref DungeonProposal proposal, const(DungeonTicket)[] tickets)
    {
        foreach (ref m; proposal.members)
            foreach (ref t; tickets)
                if (const seeker = t.member(m.guid))
                    if (seeker.roles & DungeonRole.leader)
                        return m.guid;
        return proposal.members[0].guid;
    }

    // Proposal `p` as each of its players sees it now.
    void tellProposal(const ref DungeonProposal p, ProposalState state)
    {
        foreach (ref m; p.members)
            send(m.guid, proposalUpdate(p, m.guid, state));
    }

    // Proposal `p` as player `guid` sees it: the dungeon (the random one it asked for, if it did), its members.
    Packet proposalUpdate(const ref DungeonProposal p, ulong guid, ProposalState state)
    {
        const mine = p.member(guid);
        const t = mine is null ? null : queue.ticket(mine.ticket);
        uint slot;
        if (t !is null)
            foreach (asked; t.asked)
                if (asked >> 24 == lfgRandomType)
                    slot = asked;
        if (!slot)
            if (const row = rowOf(p.dungeon))
                slot = row.slot;
        ProposalMemberView[] members;
        foreach (ref m; p.members)
            members ~= ProposalMemberView(m.role, isMe: m.guid == guid, inDungeon: backfills(m.ticket),
                sameGroup: mine !is null && m.ticket == mine.ticket && t !is null && t.group != 0,
                answered: m.answered, accepted: m.accepted);
        return lfgProposalUpdate(slot, state, p.id, 0, silent: false, members);
    }

    // Whether ticket `id` is a group's already in its dungeon.
    bool backfills(uint id)
    {
        const t = queue.ticket(id);
        return t !is null && t.backfill;
    }

    // Ticket `t`'s players are told its queue state, as `type`.
    void tellQueue(const ref DungeonTicket t, UpdateType type)
    {
        if (t.group)
            tellAll(t, lfgUpdateParty(type, stateOf(t), lfgJoined: true));
        else
            send(t.members[0].guid, lfgUpdatePlayer(type, stateOf(t)));
    }

    const(LfgDungeonEntry)* rowOf(uint dungeon)
    {
        foreach (ref row; rows)
            if (row.id == dungeon)
                return &row;
        return null;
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
    import dmangos.protocol.opcodes : Opcode;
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
    auto service = new DungeonFinderService(groups, directory, [random, keep],
        (ulong guid) => (guid in directory.players) !is null, (ulong guid) => "", (const DungeonFinderOrder o) {});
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

/// Five who make a group are offered a dungeon. One who declines leaves the queue, and the others wait again; when all
/// accept, the largest of their groups takes the others in, for the dungeon, and each is taken in.
unittest
{
    import dmangos.world.data.clientdata : lfgListed;
    import dmangos.world.data.database.memory : MemoryWorldDatabase;
    import dmangos.protocol.opcodes : Opcode;
    import dmangos.world.social.group : FakeDirectory, FakePlayer;

    auto directory = new FakeDirectory;
    auto groups = new Groups(new MemoryWorldDatabase, directory, 10);
    FakePlayer[7] players;
    foreach (i; 1 .. 7)
        directory.players[i] = players[i] = new FakePlayer(i, "P" ~ cast(char)('0' + i));
    LfgDungeonEntry heroic;
    heroic.id = 205;
    heroic.type = 5;
    heroic.difficulty = 1;
    heroic.flags = lfgListed;
    heroic.group = 5;
    auto normal = heroic;
    normal.id = 206;
    normal.difficulty = 0;
    ulong[] takenIn;
    auto service = new DungeonFinderService(groups, directory, [heroic, normal],
        (ulong guid) => (guid in directory.players) !is null, (ulong guid) => "P" ~ cast(char)('0' + guid),
        (const DungeonFinderOrder o) {
            assert(o.order == DungeonOrder.enter && o.dungeon == 205 && o.random == 0);
            takenIn ~= o.player;
        });
    service.pick = (size_t count) => count - 1;
    enum uint slot = 205 | 5 << 24;
    void ask(ulong guid, GroupOp op, ubyte roles)
    {
        service.run(GroupCommand(guid, "", 1, staff: false, op, 0, "", "", DungeonAsk(roles, 80).packed, 0,
            dungeonNumbers(op == GroupOp.dungeonJoin ? [slot] : null, null)));
    }
    void answer(ulong guid, uint proposal, bool accept)
    {
        service.run(GroupCommand(guid, "", 1, staff: false, GroupOp.dungeonProposal, 0, "", "", proposal, accept));
    }

    // A party of a tank (who would lead) and one dealing damage; a healer and three dealing damage alone.
    auto party = groups.newGroup();
    assert(party.addLeaderInvite(1, "P1"));
    party.create();
    assert(party.addMember(2, "P2"));
    ask(1, GroupOp.dungeonJoin, DungeonRole.tank | DungeonRole.leader);
    ask(2, GroupOp.dungeonRoles, DungeonRole.damage);
    ask(3, GroupOp.dungeonJoin, DungeonRole.healer);
    foreach (guid; 4 .. 7)
        ask(guid, GroupOp.dungeonJoin, DungeonRole.damage);
    foreach (p; players[1 .. 7])
        p.take();

    // The party and the first three alone are offered the dungeon; the last waits.
    service.tick(1000);
    const first = service.queue.ticketOf(1).proposal;
    assert(first && service.queue.proposal(first).members.length == 5 && service.queue.ticketOf(6).waiting);
    assert(players[1].take() == [Opcode.SMSG_LFG_UPDATE_PARTY, Opcode.SMSG_LFG_PROPOSAL_UPDATE]);
    assert(players[3].take() == [Opcode.SMSG_LFG_UPDATE_PLAYER, Opcode.SMSG_LFG_PROPOSAL_UPDATE]);
    assert(players[6].take() == []);
    ask(1, GroupOp.dungeonStatus, 0);
    assert(players[1].bodies[0][0 .. 4] == [UpdateType.status, 1, 1, 0]);
    assert(players[1].bodies[1] == [UpdateType.status, 0]);
    assert(players[1].take() == [Opcode.SMSG_LFG_UPDATE_PARTY, Opcode.SMSG_LFG_UPDATE_PLAYER]);
    ask(3, GroupOp.dungeonStatus, 0);
    assert(players[3].bodies[0][0 .. 3] == [UpdateType.status, 1, 0]);
    assert(players[3].bodies[1] == [UpdateType.status, 0]);
    assert(players[3].take() == [Opcode.SMSG_LFG_UPDATE_PLAYER, Opcode.SMSG_LFG_UPDATE_PARTY]);
    assert(service.queue.ticketOf(1).proposal == first && service.queue.ticketOf(3).proposal == first);
    // One declines: out of the queue; the others wait again, and are matched with the last.
    answer(1, first, accept: true);
    answer(4, first, accept: false);
    assert(service.queue.ticketOf(4) is null && service.queue.proposal(first) is null);
    assert(players[4].take()[$ - 2 .. $] == [Opcode.SMSG_LFG_PROPOSAL_UPDATE, Opcode.SMSG_LFG_UPDATE_PLAYER]);
    assert(players[3].take()[$ - 3 .. $] == [Opcode.SMSG_LFG_PROPOSAL_UPDATE, Opcode.SMSG_LFG_UPDATE_PLAYER,
        Opcode.SMSG_LFG_QUEUE_STATUS]);
    service.tick(1000);
    const second = service.queue.ticketOf(6).proposal;
    assert(second && second != first);
    // Not answering in time is declining.
    service.tick(proposalTime);
    assert(service.queue.tickets.length == 0, "nobody answered: all out");

    // All accept: the party takes the others in, for the heroic dungeon, each in its role, and all are taken in.
    ask(1, GroupOp.dungeonJoin, DungeonRole.tank | DungeonRole.leader);
    ask(2, GroupOp.dungeonRoles, DungeonRole.damage);
    ask(3, GroupOp.dungeonJoin, DungeonRole.healer);
    ask(5, GroupOp.dungeonJoin, DungeonRole.damage);
    ask(6, GroupOp.dungeonJoin, DungeonRole.damage);
    service.tick(1000);
    const third = service.queue.ticketOf(1).proposal;
    foreach (guid; [1, 2, 3, 5, 6])
        answer(guid, third, accept: true);
    assert(service.queue.tickets.length == 0 && service.queue.proposals.length == 0);
    assert(groups.of(6) is party && party.members.length == 5 && party.leader == 1);
    assert(party.dungeonSlot == slot && party.difficulty == 1);
    assert(party.members[2].dungeonRole == DungeonRole.healer && party.members[0].dungeonRole == DungeonRole.tank);
    assert(takenIn == [1, 2, 3, 5, 6]);

    // A vote to put one out: the asker agrees; two more of the four who vote must.
    foreach (p; players[1 .. 7])
        p.take();
    service.startKickVote(party, 2, 6, "afk");
    assert(players[1].take() == [Opcode.SMSG_LFG_BOOT_PROPOSAL_UPDATE] && players[6].take() == []);
    service.run(GroupCommand(6, "", 1, staff: false, GroupOp.dungeonKickVote, 0, "", "", 0, 0)); // (not its own)
    service.run(GroupCommand(1, "", 1, staff: false, GroupOp.dungeonKickVote, 0, "", "", 1, 0));
    service.run(GroupCommand(1, "", 1, staff: false, GroupOp.dungeonKickVote, 0, "", "", 0, 0)); // (once)
    assert(party.isMember(6));
    service.run(GroupCommand(3, "", 1, staff: false, GroupOp.dungeonKickVote, 0, "", "", 1, 0));
    assert(!party.isMember(6) && party.members.length == 4 && service.queue.kickVotes.length == 0);
    // Of four, all three who vote must agree: one no, and it can no longer pass; another runs out of time.
    service.startKickVote(party, 1, 5, "");
    service.run(GroupCommand(2, "", 1, staff: false, GroupOp.dungeonKickVote, 0, "", "", 0, 0));
    assert(service.queue.kickVotes.length == 0 && party.isMember(5));
    service.startKickVote(party, 1, 5, "");
    service.tick(kickVoteTime);
    assert(service.queue.kickVotes.length == 0 && party.isMember(5));

    // Short of one, the group asks for more for its dungeon (alone: another would be refused). Its members are in
    // the dungeon, as the offer shows; only the one found is taken in, and the group stays as it was made.
    service.run(GroupCommand(1, "", 1, staff: false, GroupOp.dungeonJoin, 0, "", "",
        DungeonAsk(DungeonRole.tank, 80).packed, 0, dungeonNumbers([206 | 5 << 24], null)));
    assert(service.queue.tickets.length == 0);
    ask(1, GroupOp.dungeonJoin, DungeonRole.tank);
    ask(2, GroupOp.dungeonRoles, DungeonRole.damage);
    ask(3, GroupOp.dungeonRoles, DungeonRole.healer);
    ask(5, GroupOp.dungeonRoles, DungeonRole.damage);
    assert(service.queue.ticketOf(1).backfill);
    ask(4, GroupOp.dungeonJoin, DungeonRole.damage);
    service.tick(1000);
    const fourth = service.queue.ticketOf(4).proposal;
    assert(fourth && service.backfills(service.queue.ticketOf(1).id));
    assert(!service.backfills(service.queue.ticketOf(4).id));
    foreach (guid; [1, 2, 3, 5, 4])
        answer(guid, fourth, accept: true);
    assert(takenIn == [1, 2, 3, 5, 6, 4] && groups.of(4) is party && party.members.length == 5);
    assert(party.dungeonSlot == slot && party.leader == 1);
}
