/**
 * Groups as a cluster service (docs/CLUSTER.md): the rules for what changes a group:
 * invitations, leaving, kicks, leadership, loot settings, raids and subgroups.
 *
 * A group's members may be simulated by any node, so its changes happen in one place: the
 * coordinator's `Groups` (standalone, the one server's), which saves them and tells the members
 * wherever they are. A player's group command is a `GroupCommand` carrying what the rules need of
 * it; another node sends it to the coordinator, which runs it as for its own players and sends the
 * changed group to every node's mirror (`Groups.mirror`). What only reads a group (party chat,
 * member stats, ready checks, rolls) stays on the player's node, with its mirror.
 */
module dmangos.world.social.groupservice;

import std.format : format;
import std.typecons : Flag, No, Yes;
import dmangos.clientversion : isTbc, isWotlk;

import dmangos.protocol.group : meetingStoneComplete, meetingStoneInProgress;
import dmangos.protocol.dungeonfinder : DungeonLock, MemberLocks, lfgPartyInfo;
import dmangos.protocol.lfg : lfgUpdate;

public import dmangos.cluster.protocol : GroupOp; // a cluster message's field

import dmangos.cluster.protocol : DungeonFinderOrder, DungeonOrder, GroupCommand;
import dmangos.cluster.services : Call, Service, ServiceKind;
import dmangos.world.character : PlayerDirectory;
import dmangos.world.social.group;
import dmangos.world.core.map : packetBody;
import dmangos.world.social.meetingstone;
import dmangos.world.social.lookingforgroup;
import dmangos.world.social.dungeonfinder : carryOutDungeonOrder;
import dmangos.world.social.dungeonfinderservice : DungeonFinderService;
import dmangos.world.social.dungeonqueue : DungeonQueue, dungeonDone, dungeonNumbers, readDungeonNumbers;
import core.time : Duration, MonoTime, msecs, seconds;
import dmangos.world.core.online : OnlinePlayer;
import dmangos.protocol.opcodes : Opcode;
import dmangos.world.session.packets;

struct LootTurnRequest
{
    uint group;
    ulong recipient;
    ulong[] eligible;
    ushort node;
    ulong token;
    long issuedAt;
}

struct LootTurnReply
{
    ulong looter;
}

/// The cursor belongs to the coordinator's real group, wherever the drop was made.
@Service(ServiceKind.lootTurns)
struct LootTurnHost
{
    import dmangos.world.core.worldenvironment : WorldEnvironment;

    Groups groups;
    WorldEnvironment env; /// null: nothing is saved

    @Call LootTurnReply take(const ref LootTurnRequest request)
    {
        import dmangos.log : warning;
        import dmangos.world.data.database : GroupLootRotation;

        auto group = groups.of(request.recipient);
        if (group is null || group.id != request.group)
            return LootTurnReply.init;
        if (env is null || !env.settings.cluster.enabled || !group.persistentLootTurns)
            return LootTurnReply(group.takeLootTurn(request.eligible));
        const now = env.unixTime, age = now - request.issuedAt;
        if (!env.canWrite() || !request.node || !request.token || age < -5 || age > 60)
            return LootTurnReply.init;
        const previous = group.nextLooter;
        try
        {
            const recorded = env.worldDatabase.loadGroupLootRotation(request.group, request.node, request.token);
            if (recorded.assigned)
                return LootTurnReply(recorded.assigned);
            const order = group.lootTurnOrder(recorded.order);
            group.nextLooter = recorded.nextLooter;
            const chosen = group.takeLootTurn(request.eligible, order);
            const turn = GroupLootRotation(group.nextLooter, chosen, order);
            if (chosen && env.worldDatabase.recordGroupLootRotation(request.group, request.node, request.token, turn, now))
                return LootTurnReply(chosen);
        }
        catch (Exception error)
            warning!"group %s: could not save the round-robin turn: %s"(group.id, error.msg);
        group.nextLooter = previous;
        return LootTurnReply.init;
    }
}

unittest
{
    import dmangos.world.character.store : GroupMemberRecord, GroupRecord;
    import dmangos.world.core.config : WorldConfig;
    import dmangos.world.tests.testclient : newCreationContext, newDatabase;

    void clustered(ref WorldConfig config) { config.cluster.nodeId = 1; }
    auto db = newDatabase();
    db.groups[42] = GroupRecord(id: 42, leader: 7, leaderName: "Anduin",
        members: [GroupMemberRecord(7, "Anduin"), GroupMemberRecord(9, "Varian"), GroupMemberRecord(8, "Jaina")]);
    auto first = newCreationContext(db, &clustered);
    auto oldHost = LootTurnHost(first.groups, first);
    const now = first.unixTime;
    auto turn = LootTurnRequest(42, 7, [7UL, 8, 9], 1, 100, now);
    assert(oldHost.take(turn).looter == 7);
    turn.node = 2;
    assert(oldHost.take(turn).looter == 9);

    db.groups[42].members = [db.groups[42].members[0], db.groups[42].members[2], db.groups[42].members[1]];
    auto second = newCreationContext(db, &clustered);
    auto replacement = LootTurnHost(second.groups, second);
    turn.node = 1;
    assert(replacement.take(turn).looter == 7, "a retry gets the original answer");
    turn.token = 101;
    assert(replacement.take(turn).looter == 8, "the cursor survives the coordinator switch");
    turn.token = 102;
    assert(replacement.take(turn).looter == 7, "the original party order also survives");
    turn.token = 103;
    turn.issuedAt -= 61;
    assert(replacement.take(turn).looter == 0, "a parked request older than the retry window cannot advance the cursor");
}

/// `op` by `who`.
GroupCommand groupCommand(const OnlinePlayer who, GroupOp op, ulong target = 0, string text = null,
    string text2 = null, uint number = 0, uint number2 = 0, const(uint)[] numbers = null)
{
    const p = who.state;
    return GroupCommand(p.guid, p.data.name, p.data.race, who.isStaff, op, target, text, text2, number,
        number2, numbers.dup);
}

/// See the module documentation.
final class GroupService
{
    import dmangos.world.core.worldenvironment : WorldEnvironment;
    private WorldEnvironment env; /// what it runs on (docs/ARCHITECTURE.md, "Dependencies")

    private PlayerDirectory players;
    private GroupDirectory directory;
    private Groups allGroups;
    /// The realm-wide checkpoint of a service (`dmangos.world.cluster.servicecheckpoint`), made by the world.
    private imported!"dmangos.world.cluster.servicecheckpoint".RealmServiceCheckpoint delegate(ServiceKind) checkpointOf;
    /// Who waits at the meeting stones (`dmangos.world.social.meetingstone`).
    MeetingStoneQueue meetingStones;
    /// 2.4.3: who uses the Looking For Group tool (`dmangos.world.social.lookingforgroup`).
    LookingForGroupList lookingForGroup;
    /// 3.3.5a: who waits in the Dungeon Finder (`dmangos.world.social.dungeonfinderservice`).
    DungeonFinderService dungeonFinder;
    private long sinceMeetingStones; // milliseconds since the queue last moved
    private imported!"dmangos.world.cluster.servicecheckpoint".RealmServiceCheckpoint durable;
    private bool savesCoordinatorState, clearOldCheckpoint;
    private ubyte[] lastSavedState;
    private MonoTime recoveredInvitesUntil;

    private struct PartyLockQuery
    {
        uint group;
        ulong id;
        MonoTime expires;
        ushort[ulong] waiting;       // member -> worker asked
        DungeonLock[][ulong] locks;  // includes members who have no locks
    }

    private ulong delegate() nextQuery;
    private PartyLockQuery[ulong] partyLockQueries; // one pending query per requester

    private static struct CoordinatorState
    {
        OpenGroupInvite[] invites;
        MeetingStoneQueue stones;
        LookingForGroupList lookingForGroup;
        DungeonQueue dungeonQueue;
    }

    // Each older layout ends at a field boundary. Once a later field starts, require it in full.
    private static CoordinatorState readCoordinatorState(const(ubyte)[] bytes)
    {
        import std.exception : enforce;
        import dmangos.plaindata : decode;

        CoordinatorState state;
        decode(bytes, state.invites);
        decode(bytes, state.stones);
        if (bytes.length)
            decode(bytes, state.lookingForGroup);
        if (bytes.length)
            decode(bytes, state.dungeonQueue);
        enforce(!bytes.length, "bytes left after group checkpoint");
        return state;
    }

    unittest
    {
        import std.exception : assertThrown;
        import dmangos.plaindata : encode;

        CoordinatorState state;
        state.invites = [OpenGroupInvite(1, 2, 3, "Anduin", "Jaina")];
        ubyte[] bytes;
        encode(bytes, state.invites);
        encode(bytes, state.stones);
        assert(readCoordinatorState(bytes).invites == state.invites);

        state.lookingForGroup.entries.length = 1;
        state.lookingForGroup.entries[0].guid = 7;
        encode(bytes, state.lookingForGroup);
        assert(readCoordinatorState(bytes).lookingForGroup.entries[0].guid == 7);
        assertThrown(readCoordinatorState(bytes[0 .. $ - 1]));

        state.dungeonQueue.nextProposal = 42;
        bytes = null;
        encode(bytes, state);
        assert(readCoordinatorState(bytes).dungeonQueue.nextProposal == 42);
        assertThrown(readCoordinatorState(bytes[0 .. $ - 1]));
        bytes ~= ubyte(0);
        assertThrown(readCoordinatorState(bytes));
    }

    /// The groups' service: what it runs on (`env`), the players (`players`), the members' view across nodes
    /// (`directory`) and the groups themselves.
    this(WorldEnvironment env, PlayerDirectory players, GroupDirectory directory, Groups allGroups,
        imported!"dmangos.world.cluster.servicecheckpoint".RealmServiceCheckpoint delegate(ServiceKind) checkpointOf,
        ulong delegate() nextQuery)
    {
        this.checkpointOf = checkpointOf;
        this.env = env;
        this.players = players;
        this.directory = directory;
        this.allGroups = allGroups;
        this.nextQuery = nextQuery;
        allGroups.leavingDungeonGroup = &leavingDungeonGroup;
        dungeonFinder = new DungeonFinderService(allGroups, directory,
            env.clientData is null ? null : env.clientData.lfgDungeons.rows, &online, &nameOf, &dungeonOrder);
    }

    /// Refresh the write revision on startup and restore the old coordinator's queues on promotion.
    void startCoordinator(bool takeOver)
    {
        import dmangos.log : warning;

        stopCoordinator();
        savesCoordinatorState = true;
        durable = checkpointOf(ServiceKind.groupQueue);
        ushort previous;
        Duration age;
        const saved = durable.load(takeOver, previous, age);
        clearOldCheckpoint = !saved.length;
        if (!saved.length)
            return;
        try
        {
            auto state = readCoordinatorState(saved);
            foreach (ref invite; state.invites)
                allGroups.restoreInvitation(invite);
            meetingStones = state.stones;
            lookingForGroup = state.lookingForGroup;
            dungeonFinder.queue = state.dungeonQueue;
            lastSavedState = saved.dup;
            const cluster = env.settings.cluster;
            recoveredInvitesUntil = env.now() + (long(cluster.leaseMs) + cluster.failureTimeoutMs + 2000).msecs;
        }
        catch (Exception error)
        {
            clearOldCheckpoint = true;
            warning!"groups: saved invitations and meeting stones could not be restored: %s"(error.msg);
        }
    }

    void stopCoordinator()
    {
        savesCoordinatorState = false;
        clearOldCheckpoint = false;
        lastSavedState = null;
        recoveredInvitesUntil = MonoTime.init;
        sinceMeetingStones = 0;
        meetingStones = MeetingStoneQueue.init;
        lookingForGroup = LookingForGroupList.init;
        dungeonFinder.queue = DungeonQueue.init;
        partyLockQueries = null;
    }

    private ubyte[] saveCoordinatorState()
    {
        import dmangos.plaindata : encode;

        ubyte[] bytes;
        const state = CoordinatorState(allGroups.openInvitations(), meetingStones, lookingForGroup,
            dungeonFinder.queue);
        encode(bytes, state);
        return bytes;
    }

    private void checkpoint(Flag!"changed" changed)
    {
        if (!savesCoordinatorState || !env.canWrite())
            return;
        const active = allGroups.invitedTo.length || meetingStones.players.length || meetingStones.parties.length
            || meetingStones.offline.length || lookingForGroup.entries.length || dungeonFinder.queue.tickets.length;
        if (!active && !lastSavedState.length && !clearOldCheckpoint)
            return;
        ubyte[] state;
        if (changed)
        {
            state = saveCoordinatorState();
            if (!clearOldCheckpoint && state == lastSavedState)
                return;
        }
        if (durable.save(changed || clearOldCheckpoint ? Yes.changed : No.changed, () {
            if (!state.length)
                state = saveCoordinatorState();
            return state;
        }))
        {
            lastSavedState = active ? state : null;
            clearOldCheckpoint = false;
        }
    }

    /// Runs a command that came from node `via` (this node's own id for its own players).
    void run(const GroupCommand c, ushort via)
    {
        if (!env.canWrite())
            return;
        if (c.op == GroupOp.dungeonPartyLocksReply)
            return dungeonPartyLocksReply(c, via);
        scope (success) checkpoint(Yes.changed);
        players.heardFrom(c.guid, via);
        auto groups = allGroups;
        final switch (c.op) // the deserializer refused any other value
        {
        case GroupOp.invite:
            return invite(c);
        case GroupOp.accept:
            auto group = groups.invitationOf(c.guid);
            if (group is null || group.leader == c.guid)
                return;
            group.removeInvite(c.guid);
            if (group.isFull)
                return result(c, PartyOperation.PARTY_OP_INVITE, "", PartyResult.ERR_GROUP_FULL);
            if (!group.isCreated)
                group.create();
            return cast(void) group.addMember(c.guid, c.name);
        case GroupOp.decline:
            auto group = groups.invitationOf(c.guid);
            if (group is null)
                return;
            const leader = group.leader;
            groups.uninvite(c.guid);
            directory.deliverTo(leader, imported!"dmangos.protocol.packet".packet(ServerGroupDecline(c.name)));
            return;
        case GroupOp.uninviteGuid:
            if (c.target != c.guid)
                uninvite(c, c.target, null);
            return;
        case GroupOp.uninvite:
            if (c.text == c.name)
                return;
            auto group = groups.of(c.guid);
            if (group is null)
                return result(c, PartyOperation.PARTY_OP_LEAVE, "", canUninvite(c));
            ulong guid = group.memberGuid(c.text);
            if (guid == 0)
                guid = group.invitedGuid(c.text);
            return uninvite(c, guid, c.text);
        case GroupOp.setLeader:
            auto group = groups.of(c.guid);
            if (group is null || !group.isLeader(c.guid) || directory.statusOf(c.target) == MemberStatus.offline
                || groups.of(c.target) !is group)
                return;
            group.changeLeader(c.target);
            return;
        case GroupOp.disband:
            if (auto group = groups.of(c.guid))
            {
                result(c, PartyOperation.PARTY_OP_LEAVE, c.name, PartyResult.ERR_PARTY_RESULT_OK);
                group.removeMember(c.guid, RemoveMethod.leave);
            }
            else if (auto pending = groups.invitationOf(c.guid))
                if (pending.leader == c.guid)
                {
                    result(c, PartyOperation.PARTY_OP_LEAVE, c.name, PartyResult.ERR_PARTY_RESULT_OK);
                    pending.disband();
                }
            return;
        case GroupOp.lootMethod:
            auto group = groups.of(c.guid);
            if (group is null || !group.isLeader(c.guid) || c.number > LootMethod.max)
                return;
            group.setLoot(cast(LootMethod) c.number, c.target, cast(ubyte) c.number2);
            return;
        case GroupOp.targetIcon:
            auto group = groups.of(c.guid);
            if (group !is null && (group.isLeader(c.guid) || group.isAssistant(c.guid)))
                group.setTargetIcon(cast(ubyte) c.number, c.target, c.guid);
            return;
        case GroupOp.raidConvert:
            auto group = groups.of(c.guid);
            if (group is null || !group.isLeader(c.guid) || group.members.length < group.membersMinCount)
                return;
            result(c, PartyOperation.PARTY_OP_INVITE, "", PartyResult.ERR_PARTY_RESULT_OK);
            group.convertToRaid();
            return;
        case GroupOp.changeSubGroup:
            auto group = groups.of(c.guid);
            if (group is null || c.number >= maxRaidSubGroups
                || !group.isLeader(c.guid) && !group.isAssistant(c.guid) || !group.hasFreeSlot(cast(ubyte) c.number))
                return;
            if (const guid = group.memberGuid(c.text))
                group.changeSubGroup(guid, cast(ubyte) c.number);
            return;
        case GroupOp.swapSubGroup:
            auto group = groups.of(c.guid);
            if (group is null || !group.isRaid || !group.isLeader(c.guid) && !group.isAssistant(c.guid))
                return;
            const first = group.memberGuid(c.text), second = group.memberGuid(c.text2);
            if (first == 0 || second == 0)
                return;
            const a = group.subGroupOf(first), b = group.subGroupOf(second);
            if (a == b)
                return;
            group.changeSubGroup(first, b);
            group.changeSubGroup(second, a);
            return;
        case GroupOp.assistant, GroupOp.partyAssignment:
            return roleCommand(c);
        case GroupOp.battlegroundAdd:
            return battlegroundAdd(c);
        case GroupOp.meetingStoneJoin, GroupOp.meetingStoneLeave, GroupOp.meetingStoneInfo, GroupOp.lfgWish,
            GroupOp.lfgMore, GroupOp.lfgComment, GroupOp.lfgClearWishes, GroupOp.lfgSwitch, GroupOp.lfgList,
            GroupOp.dungeonJoin, GroupOp.dungeonLeave, GroupOp.dungeonRoles, GroupOp.dungeonProposal,
            GroupOp.dungeonDone, GroupOp.dungeonKickVote, GroupOp.boardBrowse, GroupOp.boardPick:
            return queueCommand(c);
        case GroupOp.dungeonStatus:
            return dungeonFinder.run(c);
        case GroupOp.dungeonPartyLocks:
            return askDungeonPartyLocks(c.guid);
        case GroupOp.dungeonPartyLocksReply:
            return;
        case GroupOp.logout:
            // Logging out: invitations lapse; a party (not a raid) is left when logging out normally.
            leaveQueues(c.guid);
            groups.uninvite(c.guid);
            auto group = groups.of(c.guid);
            if (group !is null && !group.isRaid && !group.dungeonSlot && c.number) // (the Dungeon Finder's: kept)
                group.removeMember(c.guid, RemoveMethod.leave);
            return;
        }
    }

    /**
     * The meeting stones' queue moves once a second: parties checked against their groups (disbanded, a new
     * leader, made a raid, filled by invitation), players who found a party taken out, then the queue's
     * own rules (`MeetingStoneQueue.update`), carried out.
     */
    void meetingStonesTick(Duration elapsed)
    {
        import std.sumtype : match;

        expireDungeonPartyLocks();
        scope (success) checkpoint(No.changed);
        if (recoveredInvitesUntil != MonoTime.init)
        {
            if (env.now() < recoveredInvitesUntil)
                return; // a gateway may still be restoring its players and their presence
            recoveredInvitesUntil = MonoTime.init;
            foreach (ref invite; allGroups.openInvitations())
                if (!invite.group && !online(invite.leader))
                    allGroups.uninvite(invite.leader);
                else if (!online(invite.recipient))
                    allGroups.uninvite(invite.recipient);
        }
        sinceMeetingStones += elapsed.total!"msecs";
        if (sinceMeetingStones < 1000)
            return;
        const ms = sinceMeetingStones;
        sinceMeetingStones = 0;
        if (env.canWrite())
            foreach (group; allGroups.byId)
                group.updateOfflineLeader(env.unixTime, env.settings.offlineGroupLeaderDelay);
        if (env.canWrite())
            lookingForGroupMatch();
        if (env.canWrite())
            dungeonFinder.tick(ms);
        if (meetingStones.parties.length == 0 && meetingStones.players.length == 0)
            return;
        auto groups = allGroups;
        foreach (q; meetingStones.parties.dup)
        {
            auto group = groups.byId.get(q.group, null);
            if (group is null)
            {
                meetingStones.removeParty(q.group);
                continue;
            }
            if (group.leader != q.leader || group.isRaid)
            {
                meetingStones.removeParty(q.group);
                broadcast(group, ServerMeetingStoneSetQueue(0, QueueStatus.leftQueue));
                continue;
            }
            if (group.members.length != q.members)
            {
                auto party = meetingStones.party(q.group);
                MeetingStoneQueue.fillRoles(*party, classesOf(group));
                if (party.members >= partySize)
                {
                    meetingStones.removeParty(q.group);
                    completed(group);
                }
            }
        }
        foreach (p; meetingStones.players.dup)
            if (!online(p.guid)) // its node went away without its logout: as if it logged out
                meetingStones.setOffline(p.guid);
            else if (groups.of(p.guid) !is null)
            {
                meetingStones.removePlayer(p.guid);
                send(p.guid, ServerMeetingStoneSetQueue(0, QueueStatus.none));
            }
        foreach (event; meetingStones.update(ms))
            event.match!(
                (Joins j) {
                    auto group = groups.byId.get(j.group, null);
                    if (group is null || group.isFull || groups.of(j.player) !is null)
                        return;
                    broadcast(group, ServerMeetingStoneMemberAdded(j.player));
                    group.addMember(j.player, j.name);
                },
                (Forms f) {
                    if (groups.of(f.leader) !is null || groups.of(f.member) !is null)
                        return;
                    send(f.leader, ServerMeetingStoneMemberAdded(f.member));
                    auto group = groups.newGroup();
                    if (!group.addLeaderInvite(f.leader, f.leaderName))
                        return;
                    group.create();
                    group.addMember(f.member, f.memberName);
                    queueParty(group, f.area, f.team);
                },
                (Completes c) {
                    if (auto group = groups.byId.get(c.group, null))
                        completed(group);
                },
                (StillLooking s) {
                    if (auto group = groups.byId.get(s.group, null))
                        foreach (ref m; group.members)
                            directory.deliverTo(m.guid, meetingStoneInProgress());
                });
    }

    /// 2.4.3: told when a player becomes listed in the Looking For Group tool, or no longer is (the
    /// LookingForGroup channel's rule).
    void delegate(ulong guid, bool listed) listingChanged;

    /// 3.3.5a: sends a `DungeonFinderOrder` to the node that simulates its player (a cluster's).
    void delegate(ushort node, const ref DungeonFinderOrder entry) dungeonOrderElsewhere;

    /// 3.3.5a: what the Dungeon Finder has a player's node do (`DungeonFinderOrder`), wherever it is.
    void dungeonOrder(const DungeonFinderOrder order)
    {
        if (players.onlinePlayer(order.player) !is null)
            return dungeonOrderHere(order);
        const remote = players.remotePlayer(order.player);
        if (remote !is null && dungeonOrderElsewhere !is null)
            dungeonOrderElsewhere(remote.node, order);
    }

    /**
     * 3.3.5a: member `guid` leaves a group the Dungeon Finder made, or is put out: its node takes it out of the
     * dungeon, and one that left before the dungeon was done gets Dungeon Deserter.
     */
    void leavingDungeonGroup(const Group group, ulong guid, RemoveMethod method)
    {
        const deserted = method == RemoveMethod.leave && !(group.dungeonFlags & dungeonDone);
        dungeonOrder(DungeonFinderOrder(guid, deserted ? DungeonOrder.deserted : DungeonOrder.removed,
            group.dungeonSlot & 0xFF_FFFF));
    }

    /// ditto, for a player this node simulates (none: nothing).
    void dungeonOrderHere(const ref DungeonFinderOrder order)
    {
        static if (isWotlk)
            if (auto who = players.onlinePlayer(order.player))
            {
                if (order.order != DungeonOrder.locks)
                    return carryOutDungeonOrder(who, order, env.clientData, env.worldData);
                if (!who.transferring)
                    who.grouping.groupCommand(GroupOp.dungeonPartyLocksReply, order.requester,
                        number: cast(uint) order.query, number2: cast(uint)(order.query >> 32),
                        numbers: dungeonNumbers(null, who.grouping.dungeonLocks()));
            }
    }

private:
    void askDungeonPartyLocks(ulong requester)
    {
        auto group = allGroups.of(requester);
        PartyLockQuery query;
        if (auto pending = requester in partyLockQueries)
        {
            if (group !is null && pending.group == group.id)
                return;
            partyLockQueries.remove(requester);
        }
        if (group is null)
            return sendDungeonPartyLocks(requester, query);

        query.group = group.id;
        foreach (ref member; group.members)
        {
            const guid = member.guid;
            if (guid == requester)
                continue;
            if (auto local = players.onlinePlayer(guid))
                query.locks[guid] = local.grouping.dungeonLocks();
            else if (dungeonOrderElsewhere !is null)
                if (const remote = players.remotePlayer(guid))
                    query.waiting[guid] = remote.node;
        }
        if (!query.waiting.length)
            return sendDungeonPartyLocks(requester, query);

        query.id = nextQuery();
        query.expires = env.now() + 2.seconds;
        partyLockQueries[requester] = query;
        foreach (guid, node; query.waiting.dup)
        {
            const order = DungeonFinderOrder(player: guid, order: DungeonOrder.locks,
                requester: requester, query: query.id);
            dungeonOrderElsewhere(node, order);
        }
    }

    void dungeonPartyLocksReply(const ref GroupCommand c, ushort via)
    {
        auto query = c.target in partyLockQueries;
        if (query is null || query.id != ((cast(ulong) c.number2 << 32) | c.number))
            return;
        auto expected = c.guid in query.waiting;
        const remote = players.remotePlayer(c.guid);
        if (expected is null || *expected != via || remote is null || remote.node != via)
            return;
        uint[] asked;
        DungeonLock[] locks;
        if (!readDungeonNumbers(c.numbers, asked, locks) || asked.length)
            return;
        query.locks[c.guid] = locks;
        query.waiting.remove(c.guid);
        if (!query.waiting.length)
            finishDungeonPartyLocks(c.target);
    }

    void expireDungeonPartyLocks()
    {
        if (!partyLockQueries.length)
            return;
        const now = env.now();
        ulong[] expired;
        foreach (requester, ref query; partyLockQueries)
            if (query.expires <= now)
                expired ~= requester;
        foreach (requester; expired)
            finishDungeonPartyLocks(requester);
    }

    void finishDungeonPartyLocks(ulong requester)
    {
        auto query = partyLockQueries[requester];
        partyLockQueries.remove(requester);
        sendDungeonPartyLocks(requester, query);
    }

    void sendDungeonPartyLocks(ulong requester, const ref PartyLockQuery query)
    {
        MemberLocks[] result;
        if (auto group = allGroups.of(requester))
            if (group.id == query.group)
                foreach (ref member; group.members)
                    if (auto locks = member.guid in query.locks)
                        result ~= MemberLocks(member.guid, *locks);
        directory.deliverTo(requester, lfgPartyInfo(result));
    }

    // A battleground's team raid invites without prompting. Make its leader's group if needed.
    void battlegroundAdd(const ref GroupCommand c)
    {
        if (allGroups.of(c.target) !is null || allGroups.invitationOf(c.target) !is null)
            return;
        auto group = allGroups.of(c.guid);
        if (group is null)
        {
            if (allGroups.invitationOf(c.guid) !is null)
                return;
            group = allGroups.newGroup();
            if (!group.addLeaderInvite(c.guid, c.name))
                return;
            group.create();
        }
        else if (!group.isLeader(c.guid))
            return;
        if (group.isFull)
            return;
        group.addMember(c.target, c.text);
        if (!group.isRaid)
            group.convertToRaid();
    }

    // At a stone: a party's leader queues its party; a player alone queues itself.
    /// The assistant flag, by the leader; 2.4.3's main tank and main assist, by the leader or an assistant (TrinityCore
    /// 3.3.5 `HandlePartyAssignmentOpcode`).
    void roleCommand(const ref GroupCommand c)
    {
        auto group = allGroups.of(c.guid);
        if (group is null)
            return;
        if (c.op == GroupOp.assistant && group.isLeader(c.guid))
            group.setAssistant(c.target, c.number != 0);
        else if (c.op == GroupOp.partyAssignment && (group.isLeader(c.guid) || group.isAssistant(c.guid)))
            group.setAssignment(c.number, c.target, c.number2 != 0);
    }

    void meetingStoneJoin(const ref GroupCommand c)
    {
        auto groups = allGroups;
        const team = cast(uint) env.clientData.teamForRace(c.race);
        if (auto group = groups.of(c.guid))
        {
            if (!group.isLeader(c.guid))
                return send(c.guid, ServerMeetingStoneJoinFailed(JoinFailure.notPartyLeader));
            if (group.isRaid)
                return send(c.guid, ServerMeetingStoneJoinFailed(JoinFailure.raid));
            if (group.isFull)
                return send(c.guid, ServerMeetingStoneJoinFailed(JoinFailure.partyFull));
            return queueParty(group, c.number, team, recordImmediately: true);
        }
        meetingStones.removePlayer(c.guid);
        meetingStones.players ~= QueuedPlayer(c.guid, c.name, cast(ubyte) c.number2, team, c.number);
        checkpoint(Yes.changed);
        send(c.guid, ServerMeetingStoneSetQueue(c.number, QueueStatus.joinedQueue));
    }

    void meetingStoneLeave(const ref GroupCommand c)
    {
        if (auto group = allGroups.of(c.guid))
        {
            if (group.isLeader(c.guid) && meetingStones.removeParty(group.id))
                return broadcast(group, ServerMeetingStoneSetQueue(0, QueueStatus.leftQueue));
            return send(c.guid, ServerMeetingStoneSetQueue(0, QueueStatus.none));
        }
        const left = meetingStones.removePlayer(c.guid) || meetingStones.forgetOffline(c.guid);
        send(c.guid, ServerMeetingStoneSetQueue(0, left ? QueueStatus.leftQueue : QueueStatus.none));
    }

    /// A command for the meeting stones or the Looking For Group tool.
    void queueCommand(const ref GroupCommand c)
    {
        if (c.op >= GroupOp.dungeonJoin && c.op <= GroupOp.dungeonKickVote)
            dungeonFinder.run(c);
        else if (c.op == GroupOp.meetingStoneJoin)
            meetingStoneJoin(c);
        else if (c.op == GroupOp.meetingStoneLeave)
            meetingStoneLeave(c);
        else if (c.op == GroupOp.meetingStoneInfo)
            meetingStoneInfo(c);
        else
            lookingForGroupCommand(c);
    }

    // A player logging out: its place in the meeting stone's queue is kept for its return; the Looking For Group
    // tool's state (the session's) goes with it, as does a Dungeon Finder ticket.
    void leaveQueues(ulong guid)
    {
        meetingStones.setOffline(guid);
        lookingForGroup.remove(guid);
        dungeonFinder.logout(guid);
        boardRows.remove(guid);
    }

    // -----------------------------------------------------------------------
    // A Forever realm's Group Finder board (`dmangos.world.social.groupfinder`): 1.12's gossip
    // -----------------------------------------------------------------------

    private ulong[][ulong] boardRows; // by player: the listings it last browsed, in the menu's order (not saved)
    private uint[ulong] boardBrowsed; // ditto: the activity (its slot)

    /// The listings for an activity, as the board's menu, to the player browsing.
    private void boardBrowse(const ref GroupCommand c, uint team)
    {
        import dmangos.protocol.npc : GossipMessageItem, ServerGossipMessage;
        import dmangos.world.social.groupfinder : listingText, maxShown;

        const wish = LfgSlot.of(cast(LfgType) c.number, c.number2);
        size_t total;
        ulong[] rows;
        ServerGossipMessage menu;
        menu.guid = c.target;
        menu.textId = 0xFF_FFFF; // (the client's own greeting: npchandlers' `defaultGossipMessage`)
        foreach (listed; lookingForGroup.list(wish, team, (ulong) => false, total))
            if (listed.entry.guid != c.guid && rows.length < maxShown)
            {
                uint level, zone;
                whereIs(listed.entry.guid, level, zone);
                menu.items ~= GossipMessageItem(index: cast(uint) rows.length, icon: 0, coded: false,
                    message: listingText(nameOf(listed.entry.guid), level, listed.entry.comment));
                rows ~= listed.entry.guid;
            }
        boardRows[c.guid] = rows;
        boardBrowsed[c.guid] = wish.data;
        if (rows.length)
            return send(c.guid, menu);
        send(c.guid, ServerGossipComplete());
        tell(c.guid, "Nobody is listed for that yet. List yourself, and others will see you.");
    }

    /// The listing at `c.number` of the last browsed: its player told who would join, with the name to whisper.
    private void boardPick(const ref GroupCommand c)
    {
        import dmangos.world.social.chatstyle : playerChatLink;
        import dmangos.world.social.groupfinder : activityOf;

        send(c.guid, ServerGossipComplete());
        auto rows = c.guid in boardRows;
        if (rows is null || c.number >= rows.length)
            return;
        const lister = (*rows)[c.number];
        const activity = activityOf(env.clientData, boardBrowsed.get(c.guid, 0));
        const name = nameOf(lister);
        if (lookingForGroup.find(lister) is null || !name.length)
            return tell(c.guid, "That listing is gone.");
        uint level, zone;
        whereIs(c.guid, level, zone);
        tell(lister, format!"Group Finder: %s (level %s) would like to join your group%s."(playerChatLink(c.name),
            level, activity is null ? "" : " for " ~ activity.name));
        tell(c.guid, format!"Group Finder: %s has been told you would like to join."(name));
    }

    /// 1.12: a listing set (the board's wish) or taken away, told to its player.
    private void boardListed(const ref GroupCommand c)
    {
        import dmangos.world.social.groupfinder : activityOf;

        if (c.op == GroupOp.lfgWish)
            if (const activity = activityOf(env.clientData, c.number2))
                tell(c.guid, format!"Group Finder: you are listed for %s."(activity.name));
        if (c.op == GroupOp.lfgClearWishes)
            tell(c.guid, "Group Finder: your listing is taken down.");
    }

    private void tell(ulong guid, string text)
    {
        import dmangos.world.social.chatstyle : systemLine;

        const line = systemLine(text);
        directory.deliverTo(guid, line.opcode, line.body_);
    }

    /// 2.4.3: a Looking For Group command: a wish, the "more", the comment, a switch set; or the list asked for.
    void lookingForGroupCommand(const ref GroupCommand c)
    {
        const team = cast(uint) env.clientData.teamForRace(c.race);
        if (c.op == GroupOp.lfgList)
            return sendList(c.guid, team, LfgSlot.of(cast(LfgType) c.number, c.number2));
        if (c.op == GroupOp.boardBrowse)
            return boardBrowse(c, team);
        if (c.op == GroupOp.boardPick)
            return boardPick(c);
        const before = listed(c.guid);
        auto e = lookingForGroup.entryOf(c.guid, team);
        final switch (c.op)
        {
        case GroupOp.lfgWish:
            if (c.number >= e.wishes.length)
                return;
            e.wishes[c.number] = LfgSlot(c.number2);
            break;
        case GroupOp.lfgMore:
            e.more = LfgSlot(c.number2);
            break;
        case GroupOp.lfgComment:
            e.comment = c.text;
            break;
        case GroupOp.lfgClearWishes:
            e.wishes = LfgSlot.init;
            break;
        case GroupOp.lfgSwitch:
            if (c.number == 0)
                e.autoJoin = c.number2 != 0;
            else
                e.autoFill = c.number2 != 0;
            break;
        case GroupOp.lfgList:
        case GroupOp.invite: case GroupOp.accept: case GroupOp.decline: case GroupOp.uninviteGuid:
        case GroupOp.uninvite: case GroupOp.setLeader: case GroupOp.disband: case GroupOp.lootMethod:
        case GroupOp.targetIcon: case GroupOp.raidConvert: case GroupOp.changeSubGroup: case GroupOp.swapSubGroup:
        case GroupOp.assistant: case GroupOp.logout: case GroupOp.battlegroundAdd: case GroupOp.meetingStoneJoin:
        case GroupOp.meetingStoneLeave: case GroupOp.meetingStoneInfo: case GroupOp.partyAssignment:
        case GroupOp.dungeonJoin: case GroupOp.dungeonLeave: case GroupOp.dungeonRoles: case GroupOp.dungeonProposal:
        case GroupOp.dungeonDone: case GroupOp.dungeonKickVote: case GroupOp.boardBrowse: case GroupOp.boardPick:
        case GroupOp.dungeonStatus: case GroupOp.dungeonPartyLocks: case GroupOp.dungeonPartyLocksReply:
            return;
        }
        const status = lfgUpdate(e.queued, e.lookingForGroup, e.lookingForMore,
            e.more.data);
        lookingForGroup.forgetIfIdle(c.guid);
        checkpoint(Yes.changed);
        static if (isTbc)
            directory.deliverTo(c.guid, status.opcode, status.body_);
        else // (1.12 has no tool: the Forever Group Finder board's listing, told)
            boardListed(c);
        listing(c.guid, before);
        lookingForGroupMatch();
    }

    /// ditto, if it changed
    private void listing(ulong guid, bool before)
    {
        const now = listed(guid);
        if (now != before && listingChanged !is null)
            listingChanged(guid, now);
    }

    /// Whether `guid` is listed in the Looking For Group tool.
    private bool listed(ulong guid)
    {
        const e = lookingForGroup.find(guid);
        return e !is null && (e.lookingForGroup || e.lookingForMore);
    }

    /// 2.4.3: the automatic search's matches (`dmangos.world.social.lookingforgroup.matches`) carried out.
    void lookingForGroupMatch()
    {
        bool inGroup(ulong guid) { return allGroups.of(guid) !is null; }
        bool mayLead(ulong guid)
        {
            auto group = allGroups.of(guid);
            return group is null ? allGroups.invitationOf(guid) is null : group.isLeader(guid);
        }
        uint room(ulong guid)
        {
            auto group = allGroups.of(guid);
            if (group is null)
                return maxGroupSize - 1;
            return group.isRaid ? 0 : cast(uint)(maxGroupSize - group.members.length);
        }

        foreach (m; matches(lookingForGroup, &inGroup, &mayLead, &room))
            autoJoin(m);
    }

    /// 2.4.3: a match carried out: the joiner put in the leader's group (made if need be), without an invitation;
    /// the joiner no longer looks for a group, and a group now full no longer looks for more. Both are told.
    void autoJoin(const LfgMatch m)
    {
        if (!online(m.joiner) || !online(m.leader) || allGroups.invitationOf(m.joiner) !is null)
            return;
        auto group = allGroups.of(m.leader);
        if (group is null)
        {
            group = allGroups.newGroup();
            if (!group.addLeaderInvite(m.leader, nameOf(m.leader)))
                return;
            group.create();
        }
        if (!group.addMember(m.joiner, nameOf(m.joiner)))
            return;
        const joinerBefore = listed(m.joiner), leaderBefore = listed(m.leader);
        if (auto joiner = lookingForGroup.find(m.joiner))
        {
            joiner.wishes = LfgSlot.init;
            tellLookingForGroup(*joiner);
        }
        if (auto leader = lookingForGroup.find(m.leader))
            if (group.isFull)
            {
                leader.more = LfgSlot.init;
                tellLookingForGroup(*leader);
            }
        lookingForGroup.forgetIfIdle(m.joiner);
        lookingForGroup.forgetIfIdle(m.leader);
        checkpoint(Yes.changed);
        listing(m.joiner, joinerBefore);
        listing(m.leader, leaderBefore);
    }

    /// 2.4.3: `SMSG_LFG_UPDATE` to the player of entry `e`.
    void tellLookingForGroup(const ref LfgEntry e)
    {
        const status = lfgUpdate(e.queued, e.lookingForGroup, e.lookingForMore,
            e.more.data);
        directory.deliverTo(e.guid, status.opcode, status.body_);
    }

    /// A player's name, here or on another node ("" if it is not online).
    string nameOf(ulong guid)
    {
        if (auto local = players.onlinePlayer(guid))
            return local.state.name;
        if (auto remote = players.remotePlayer(guid))
            return remote.entry.name;
        return "";
    }

    /// 2.4.3: the list for `wish`, to player `guid` of faction `team`: each listed player's level and zone, and its
    /// group's other members, as the players' presence has them.
    void sendList(ulong guid, uint team, LfgSlot wish)
    {
        import dmangos.protocol.lfg : LfgRow, lookingForGroupList;

        size_t total;
        LfgRow[] rows;
        foreach (listed; lookingForGroup.list(wish, team, (ulong player) => allGroups.of(player) !is null, total))
        {
            const e = listed.entry;
            uint level, zone;
            whereIs(e.guid, level, zone);
            auto row = LfgRow(e.guid, level, zone, listed.forMore);
            if (listed.forMore)
                row.wishes = [e.more.data, 0, 0];
            else
                foreach (i, w; e.wishes)
                    row.wishes[i] = w.data;
            row.comment = e.comment;
            if (auto group = allGroups.of(e.guid))
                foreach (ref m; group.members)
                    if (m.guid != e.guid)
                    {
                        uint memberLevel, memberZone;
                        whereIs(m.guid, memberLevel, memberZone);
                        row.members ~= m.guid;
                        row.memberLevels ~= memberLevel;
                    }
            rows ~= row;
        }
        const list = lookingForGroupList(wish.type, wish.entry, rows, cast(uint) total);
        directory.deliverTo(guid, list.opcode, list.body_);
    }

    /// A player's level and zone, here or on another node (0 if it is not online).
    void whereIs(ulong guid, out uint level, out uint zone)
    {
        if (auto local = players.onlinePlayer(guid))
        {
            level = local.state.level;
            zone = local.state.zone;
        }
        else if (auto remote = players.remotePlayer(guid))
        {
            level = remote.entry.level;
            zone = remote.entry.zone;
        }
    }

    void meetingStoneInfo(const ref GroupCommand c)
    {
        if (auto group = allGroups.of(c.guid))
        {
            meetingStones.forgetOffline(c.guid); // in a group now: its own place is no more
            if (const party = meetingStones.party(group.id))
                return send(c.guid, ServerMeetingStoneSetQueue(party.area, QueueStatus.joinedQueue));
            return send(c.guid, ServerMeetingStoneSetQueue(0, QueueStatus.none));
        }
        meetingStones.restore(c.guid); // back from a logout: waiting again
        if (const p = meetingStones.player(c.guid))
            return send(c.guid, ServerMeetingStoneSetQueue(p.area, QueueStatus.joinedQueue));
        send(c.guid, ServerMeetingStoneSetQueue(0, QueueStatus.none));
    }

    // `group` waits for members for `area`, its open roles from its members' classes.
    void queueParty(Group group, uint area, uint team, bool recordImmediately = false)
    {
        meetingStones.removeParty(group.id);
        auto party = QueuedParty(group.id, group.leader, team, area);
        MeetingStoneQueue.fillRoles(party, classesOf(group));
        meetingStones.parties ~= party;
        if (recordImmediately)
            checkpoint(Yes.changed);
        broadcast(group, ServerMeetingStoneSetQueue(area, QueueStatus.joinedQueue));
    }

    // A party is complete: told so, and its stone windows emptied.
    void completed(Group group)
    {
        foreach (ref m; group.members)
            directory.deliverTo(m.guid, meetingStoneComplete());
        broadcast(group, ServerMeetingStoneSetQueue(0, QueueStatus.none));
    }

    // The members' classes, as this node knows them (its own players, the others' presence); 0 for one offline.
    ubyte[] classesOf(const Group group)
    {
        ubyte[] classes;
        foreach (ref m; group.members)
        {
            ubyte c;
            if (auto local = players.onlinePlayer(m.guid))
                c = local.state.classId;
            else if (auto remote = players.remotePlayer(m.guid))
                c = remote.entry.classId;
            classes ~= c;
        }
        return classes;
    }

    bool online(ulong guid)
    {
        return players.onlinePlayer(guid) !is null || players.remotePlayer(guid) !is null;
    }

    void send(T)(ulong guid, const T packet)
    {
        directory.deliverTo(guid, T.opcode, packetBody(packet));
    }

    void broadcast(T)(const Group group, const T packet)
    {
        const body_ = packetBody(packet);
        foreach (ref m; group.members)
            directory.deliverTo(m.guid, T.opcode, body_);
    }

    /// `SMSG_PARTY_COMMAND_RESULT` to the player who gave the command.
    void result(const ref GroupCommand c, PartyOperation operation, string member, PartyResult code)
    {
        directory.deliverTo(c.guid, imported!"dmangos.protocol.packet".packet(
            ServerPartyCommandResult(operation, member, code)));
    }

    /// An invitation; the name is checked on the player's node.
    void invite(const ref GroupCommand c)
    {
        with (PartyOperation) with (PartyResult)
        {
            const name = c.text;
            auto raids = allGroups.battlegroundRaids;
            if (raids !is null && raids.of(c.guid) !is null)
                return result(c, PARTY_OP_INVITE, name, ERR_ALREADY_IN_GROUP_S);
            ulong recipient;
            ubyte recipientRace;
            string recipientName;
            if (auto local = players.onlinePlayer(name))
            {
                recipient = local.state.guid;
                recipientRace = local.state.race;
                recipientName = local.state.name;
            }
            else if (auto remote = players.remotePlayer(name))
            {
                recipient = remote.entry.guid;
                recipientRace = remote.entry.race;
                recipientName = remote.entry.name;
            }
            if (recipient == 0 || recipient == c.guid)
                return result(c, PARTY_OP_INVITE, name, ERR_BAD_PLAYER_NAME_S);
            if (!c.staff && env.worldDatabase.isIgnoring(cast(uint) recipient, cast(uint) c.guid))
                return result(c, PARTY_OP_INVITE, name, ERR_IGNORING_YOU_S);
            if (!c.staff && !env.settings.allowTwoSideInteractionGroup
                && env.clientData.teamForRace(c.race) != env.clientData.teamForRace(recipientRace))
                return result(c, PARTY_OP_INVITE, name, ERR_PLAYER_WRONG_FACTION);

            auto groups = allGroups;
            auto group = groups.of(c.guid);
            if (group is null)
                group = groups.invitationOf(c.guid);
            if (groups.invitationOf(recipient) !is null || groups.of(recipient) !is null)
                return result(c, PARTY_OP_INVITE, name, ERR_ALREADY_IN_GROUP_S);
            if (group !is null)
            {
                if (!group.isLeader(c.guid) && !group.isAssistant(c.guid))
                {
                    if (group.isCreated)
                        result(c, PARTY_OP_INVITE, "", ERR_NOT_LEADER);
                    return;
                }
                if (group.isFull)
                    return result(c, PARTY_OP_INVITE, "", ERR_GROUP_FULL);
                if (!group.addInvite(recipient, recipientName))
                    return;
            }
            else
            {
                group = groups.newGroup();
                if (!group.addLeaderInvite(c.guid, c.name))
                    return;
                if (!group.addInvite(recipient, recipientName))
                    return group.removeAllInvites();
            }
            checkpoint(Yes.changed);
            directory.deliverTo(recipient, imported!"dmangos.protocol.packet".packet(ServerGroupInvite(inviter: c.name)));
            result(c, PARTY_OP_INVITE, name, ERR_PARTY_RESULT_OK);
        }
    }

    /// Whether the player may uninvite: only a group's leader or an assistant.
    PartyResult canUninvite(const ref GroupCommand c)
    {
        auto group = allGroups.of(c.guid);
        if (group is null)
            return PartyResult.ERR_NOT_IN_GROUP;
        if (!group.isLeader(c.guid) && !group.isAssistant(c.guid))
            return PartyResult.ERR_NOT_LEADER;
        return PartyResult.ERR_PARTY_RESULT_OK;
    }

    /// The common part of the two uninvites: kick a member, or withdraw an invitation. 3.3.5a: in the Dungeon
    /// Finder's group, any member asks for a vote instead (`text2` its reason).
    void uninvite(const ref GroupCommand c, ulong guid, string name)
    {
        if (auto group = allGroups.of(c.guid))
            if (group.dungeonSlot && guid && group.isMember(guid))
                return dungeonFinder.startKickVote(group, c.guid, guid, c.text2);
        const allowed = canUninvite(c);
        if (allowed != PartyResult.ERR_PARTY_RESULT_OK)
            return result(c, PartyOperation.PARTY_OP_LEAVE, "", allowed);
        auto group = allGroups.of(c.guid);
        if (group.isLeader(guid))
            return result(c, PartyOperation.PARTY_OP_LEAVE, "", PartyResult.ERR_NOT_LEADER);
        if (guid && group.isMember(guid))
            return cast(void) group.removeMember(guid, RemoveMethod.kick);
        if (guid && group.isInvited(guid))
            return allGroups.uninvite(guid);
        result(c, PartyOperation.PARTY_OP_LEAVE, name is null ? "" : name, PartyResult.ERR_TARGET_NOT_IN_GROUP_S);
    }
}

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

/// Promotion preserves the original party prompts and solo meeting stone positions.
unittest
{
    import std.algorithm.searching : canFind;
    import dmangos.cluster.protocol : LookingForGroupListed, PresenceEntry;
    import dmangos.world.core.config : WorldConfig;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.tests.testclient : newCreationContext, newDatabase;

    foreach (created; [false, true])
    {
        auto db = newDatabase();
        auto former = newCreationContext(db, (ref WorldConfig c) { c.cluster.nodeId = 1; });
        former.nodeId = 1;
        former.cluster.regionOwnerAround = (uint, Position, float) => former.nodeId;
        const players = [PresenceEntry(7, "Anduin", 7, 1, 1, 20, 0, 12, 0, 0, ""),
            PresenceEntry(8, "Jaina", 8, 1, 8, 20, 0, 12, 0, 0, ""),
            PresenceEntry(9, "Lina", 9, 1, 8, 20, 0, 12, 0, 0, ""),
            PresenceEntry(10, "Quill", 10, 1, 8, 20, 0, 12, 0, 0, ""),
            PresenceEntry(11, "Mira", 11, 1, 5, 20, 0, 12, 0, 0, "")];
        former.remotePlayers.presence(3, Yes.full, players, null);
        auto original = former.groupService;
        original.startCoordinator(takeOver: false);
        ulong[] prompted;
        former.cluster.deliverRemote = (ushort node, ulong player, ushort opcode, const(ubyte)[]) {
            if (opcode == Opcode.SMSG_GROUP_INVITE)
            {
                assert(db.loadServiceCheckpoint(ServiceKind.groupQueue, former.config.realmId).revision > 0);
                prompted ~= player;
            }
        };
        original.run(GroupCommand(7, "Anduin", 1, false, GroupOp.invite, 0, "Jaina"), 3);
        original.run(GroupCommand(7, "Anduin", 1, false, GroupOp.invite, 0, "Lina"), 3);
        if (created)
            original.run(GroupCommand(8, "Jaina", 1, false, GroupOp.accept), 3);
        assert(prompted == [8UL, 9UL]);
        const originalGroup = former.groups.of(7);
        const groupId = originalGroup is null ? 0 : originalGroup.id;
        if (groupId)
            db.groups[groupId].leaderName = "Anduin"; // the SQL loader joins the leader's character row
        enum uint deadmines = 1581;
        original.run(GroupCommand(10, "Quill", 1, false, GroupOp.meetingStoneJoin, 0, null, null, deadmines, 8), 3);
        original.run(GroupCommand(11, "Mira", 1, false, GroupOp.meetingStoneJoin, 0, null, null, deadmines, 5), 3);
        original.run(GroupCommand(11, "Mira", 1, false, GroupOp.logout), 3);
        // Quill also looks for a group for the Deadmines in the Looking For Group tool, with a comment.
        enum uint deadminesWish = 6 | 1 << 24;
        original.run(GroupCommand(10, "Quill", 1, false, GroupOp.lfgWish, 0, null, null, 0, deadminesWish), 3);
        original.run(GroupCommand(10, "Quill", 1, false, GroupOp.lfgComment, 0, "healer"), 3);

        auto successor = newCreationContext(db, (ref WorldConfig c) { c.cluster.nodeId = 2; });
        successor.nodeId = 2;
        successor.cluster.regionOwnerAround = (uint, Position, float) => successor.nodeId;
        successor.remotePlayers.presence(3, Yes.full, players[0 .. 4], null);
        auto current = successor.groupService;
        current.startCoordinator(takeOver: true);
        assert(current.meetingStones.player(10).area == deadmines && current.meetingStones.offline[0].guid == 11);
        assert(successor.groups.invitationOf(9) !is null);
        ushort[] packets;
        successor.cluster.deliverRemote = (ushort node, ulong player, ushort opcode, const(ubyte)[]) { packets ~= opcode; };
        if (!created)
            current.run(GroupCommand(8, "Jaina", 1, false, GroupOp.accept), 3);
        current.run(GroupCommand(9, "Lina", 1, false, GroupOp.accept), 3);
        auto group = successor.groups.of(7);
        assert(group.members.length == 3 && group is successor.groups.of(8) && group is successor.groups.of(9));
        assert(!groupId || group.id == groupId);
        assert(!packets.canFind(Opcode.SMSG_GROUP_INVITE), "players can accept the original prompts");

        successor.remotePlayers.presence(3, Yes.full, players, null);
        current.run(GroupCommand(11, "Mira", 1, false, GroupOp.meetingStoneInfo), 3);
        assert(current.meetingStones.player(11).area == deadmines && !current.meetingStones.offline.length);

        // The tool's list came over too: Anduin, of the same faction, browses the Deadmines and finds Quill.
        const quill = current.lookingForGroup.find(10);
        assert(quill !is null && quill.wishes[0].data == deadminesWish && quill.comment == "healer");
        const(ubyte)[] list;
        successor.cluster.deliverRemote = (ushort node, ulong player, ushort opcode, const(ubyte)[] body_) {
            if (opcode == Opcode.MSG_LOOKING_FOR_GROUP && player == 7)
                list = body_.dup;
        };
        current.run(GroupCommand(7, "Anduin", 1, false, GroupOp.lfgList, 0, null, null, 1, 6), 3);
        assert(list.length > 16 && list[8] == 1 && list[12] == 1 && list[16] == 0x01 && list[17] == 10,
            "one row of one: Quill (packed guid 10)");
        // Auto fill and auto join: Anduin's group looks for more for the Deadmines, Quill switches auto join on, and
        // Quill is in Anduin's group, no longer looking for one. Their nodes hear who is listed (the LookingForGroup
        // channel's rule): Anduin now, Quill no longer.
        string[] listings;
        successor.cluster.lookingForGroupListedElsewhere = (ushort node, const ref LookingForGroupListed l) {
            import std.format : format;

            listings ~= format("%s %s", l.player, l.listed);
        };
        current.run(GroupCommand(7, "Anduin", 1, false, GroupOp.lfgMore, 0, null, null, 0, deadminesWish), 3);
        current.run(GroupCommand(7, "Anduin", 1, false, GroupOp.lfgSwitch, 0, null, null, 1, 1), 3);
        assert(successor.groups.of(10) is null, "Quill has not switched auto join on");
        current.run(GroupCommand(10, "Quill", 1, false, GroupOp.lfgSwitch, 0, null, null, 0, 1), 3);
        assert(successor.groups.of(10) is successor.groups.of(7), "matched into Anduin's group");
        assert(current.lookingForGroup.find(10) is null || !current.lookingForGroup.find(10).lookingForGroup);
        assert(listings == ["7 true", "10 false"], "Anduin listed, then Quill no longer");
        // Logging out takes Quill out of the tool.
        current.run(GroupCommand(10, "Quill", 1, false, GroupOp.logout), 3);
        assert(current.lookingForGroup.find(10) is null);
    }
}

/**
 * A party across two nodes: the coordinator invites a player of node 2 and creates the group when it
 * accepts; node 2's mirror follows, and there the two are group mates.
 */
unittest
{
    import std.algorithm.searching : canFind;
    import dmangos.cluster.protocol : GroupState, PresenceEntry;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.tests.testclient;

    // The coordinator, node 1, with Anduin; Jaina is on node 2.
    auto db = newDatabase();
    auto coordinator = newCreationContext(db);
    coordinator.nodeId = 1;
    struct Sent { ushort node; ulong guid; ushort opcode; }
    Sent[] sent;
    coordinator.cluster.deliverRemote = (ushort node, ulong guid, ushort opcode, const(ubyte)[]) {
        sent ~= Sent(node, guid, opcode);
    };
    GroupState[] states;
    coordinator.groups.changes = (const Group g) { states ~= Groups.stateOf(g); };
    auto anduin = loggedIn(coordinator, db, 7, "Anduin", Position(0, 0, 0));
    anduin.read();
    enum ulong jainaGuid = 8;
    coordinator.remotePlayers.presence(2, Yes.full, [PresenceEntry(jainaGuid, "Jaina", 9, 1, 8, 10, 1, 12, 0, 0, "")], null);

    anduin.write(Opcode.CMSG_GROUP_INVITE, ClientGroupName("jaina"));
    assert(sent.canFind(Sent(2, jainaGuid, Opcode.SMSG_GROUP_INVITE)), "the invitation goes to node 2");
    sent = null;
    coordinator.groupService.run(GroupCommand(jainaGuid, "Jaina", 1, false, GroupOp.accept), 2);
    auto group = coordinator.groups.of(jainaGuid);
    assert(group !is null && group.isLeader(anduin.session.state.guid) && group.members.length == 2);
    assert(sent.canFind(Sent(2, jainaGuid, Opcode.SMSG_GROUP_LIST)), "Jaina's list, on node 2");
    assert(opcodesOf(anduin.read()).canFind(Opcode.SMSG_GROUP_LIST));
    assert(states.length && states[$ - 1].members.length == 2, "the mirrors are told");

    // Node 2, with Jaina, mirrors it: the two are group mates there, and Jaina's stats go out.
    auto db2 = newDatabase();
    auto node2 = newCreationContext(db2);
    node2.nodeId = 2;
    Sent[] fromNode2;
    node2.cluster.deliverRemote = (ushort node, ulong guid, ushort opcode, const(ubyte)[]) {
        fromNode2 ~= Sent(node, guid, opcode);
    };
    node2.groups.clear();
    node2.remotePlayers.presence(1, Yes.full, [PresenceEntry(anduin.session.state.guid, "Anduin", 7, 1, 1, 1, 0, 12, 0, 0, "")],
        null);
    auto jaina = loggedIn(node2, db2, 8, "Jaina", Position(5000, 0, 0));
    jaina.read();
    node2.groups.mirror(states[$ - 1]);
    assert(node2.groups.sameGroup(jainaGuid, anduin.session.state.guid));
    assert(fromNode2.canFind(Sent(1, anduin.session.state.guid, Opcode.SMSG_PARTY_MEMBER_STATS)),
        "the newcomer's stats, for the member on node 1");

    // Party chat on node 2 reaches Anduin on node 1.
    fromNode2 = null;
    jaina.write(Opcode.CMSG_MESSAGECHAT, chatBody(ChatType.CHAT_MSG_PARTY, "hi"));
    assert(fromNode2.canFind(Sent(1, anduin.session.state.guid, Opcode.SMSG_MESSAGECHAT)));

    // A resumed link refreshes the roster and removes groups disbanded while it was down.
    node2.groups.reconcileMirrors([group.id]);
    assert(opcodesOf(jaina.read()).canFind(Opcode.SMSG_GROUP_LIST));
    assert(node2.groups.sameGroup(jainaGuid, anduin.session.state.guid));
    node2.groups.reconcileMirrors([]);
    assert(opcodesOf(jaina.read()).canFind(Opcode.SMSG_GROUP_LIST));
    assert(node2.groups.of(jainaGuid) is null && node2.groups.count == 0);
}

/**
 * The meeting stones on the coordinator: five players of node 2 queue alone for one dungeon; the queue makes a
 * party of the first two, which then takes the tank, the healer and the damage it lacks and is complete.
 */
unittest
{
    import core.time : seconds;
    import std.algorithm.searching : canFind;
    import dmangos.cluster.protocol : PresenceEntry;
    import dmangos.world.tests.testclient;

    auto db = newDatabase();
    auto coordinator = newCreationContext(db);
    coordinator.nodeId = 1;
    struct Sent { ulong guid; ushort opcode; }
    Sent[] sent;
    coordinator.cluster.deliverRemote = (ushort node, ulong guid, ushort opcode, const(ubyte)[]) {
        sent ~= Sent(guid, opcode);
    };
    enum uint deadmines = 1581;
    // A mage, a rogue, a warrior, a priest, a hunter: all human.
    immutable ubyte[5] classes = [8, 4, 1, 5, 3];
    PresenceEntry[] entries;
    foreach (i, c; classes)
        entries ~= PresenceEntry(100 + i, "P" ~ cast(char)('a' + i), 9, 1, c, 20, 0, 1581, 0, 0, "");
    coordinator.remotePlayers.presence(2, Yes.full, entries, null);
    auto service = coordinator.groupService;
    foreach (i, c; classes)
        service.run(GroupCommand(100 + i, entries[i].name, 1, false, GroupOp.meetingStoneJoin, 0, null, null,
            deadmines, c), 2);
    assert(service.meetingStones.players.length == 5);
    assert(sent.canFind(Sent(100, Opcode.SMSG_MEETINGSTONE_SETQUEUE)));

    service.meetingStonesTick(1.seconds);
    auto group = coordinator.groups.of(100);
    assert(group !is null && group.isLeader(100) && group.members.length == 2, "the first two are a party");
    assert(service.meetingStones.party(group.id) !is null && service.meetingStones.players.length == 3);

    sent = null;
    service.meetingStonesTick(1.seconds);
    assert(group.members.length == 5, "the warrior, the priest and the hunter joined");
    assert(service.meetingStones.parties.length == 0 && service.meetingStones.players.length == 0);
    assert(sent.canFind(Sent(100, Opcode.SMSG_MEETINGSTONE_MEMBER_ADDED)));
    assert(sent.canFind(Sent(104, Opcode.SMSG_MEETINGSTONE_COMPLETE)));

    // Leaving: a player alone is told it left; one who never queued, that it is not queued.
    service.run(GroupCommand(200, "Q", 1, false, GroupOp.meetingStoneJoin, 0, null, null, deadmines, 8), 2);
    service.run(GroupCommand(200, "Q", 1, false, GroupOp.meetingStoneLeave), 2);
    assert(service.meetingStones.players.length == 0);

    // Logging out keeps a place: four wait, one of them away; nothing forms without it (five must wait).
    coordinator.remotePlayers.presence(2, Yes.full, [PresenceEntry(300, "Ra", 9, 1, 8, 20, 0, 1581, 0, 0, ""),
        PresenceEntry(301, "Rb", 9, 1, 4, 20, 0, 1581, 0, 0, ""), PresenceEntry(302, "Rc", 9, 1, 1, 20, 0, 1581, 0, 0, ""),
        PresenceEntry(303, "Rd", 9, 1, 5, 20, 0, 1581, 0, 0, ""), PresenceEntry(304, "Re", 9, 1, 3, 20, 0, 1581, 0, 0, "")],
        null);
    foreach (ubyte i; 0 .. 5)
        service.run(GroupCommand(300 + i, "R", 1, false, GroupOp.meetingStoneJoin, 0, null, null, deadmines,
            classes[i]), 2);
    service.run(GroupCommand(304, "Re", 1, false, GroupOp.logout, 1), 2);
    assert(service.meetingStones.players.length == 4 && service.meetingStones.offline.length == 1);
    service.meetingStonesTick(1.seconds);
    assert(coordinator.groups.of(300) is null, "four are not enough to make a party");
    // Back, its stone window asks: it waits again, and is told so; then a party forms.
    sent = null;
    service.run(GroupCommand(304, "Re", 1, false, GroupOp.meetingStoneInfo), 2);
    assert(service.meetingStones.players.length == 5 && service.meetingStones.offline.length == 0);
    assert(sent.canFind(Sent(304, Opcode.SMSG_MEETINGSTONE_SETQUEUE)));
    service.meetingStonesTick(1.seconds);
    assert(coordinator.groups.of(300) !is null);
    // Leaving while away (asked at the next login): the place is given up.
    service.run(GroupCommand(302, "Rc", 1, false, GroupOp.logout, 0), 2);
    assert(service.meetingStones.offline.length == 1);
    service.run(GroupCommand(302, "Rc", 1, false, GroupOp.meetingStoneLeave), 2);
    assert(service.meetingStones.offline.length == 0 && service.meetingStones.player(302) is null);
}
