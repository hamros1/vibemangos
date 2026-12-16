/**
 * The group opcodes (invitations, leaving, leadership, raids and subgroups, pings,
 * rolls, target icons, ready checks, member stats) and the loot method. What
 * changes a group is a command for the groups' service, wherever it is
 * (`dmangos.world.social.groupservice`, which has the rules); what only reads one is
 * answered here. What a change does to a group, its rows and its members is
 * in `dmangos.world.social.group`.
 */
module dmangos.world.social.grouphandlers;

import dmangos.protocol.group : ClientRaidReadyCheck, ClientRaidTargetUpdate;
import dmangos.clientversion : isTbc, isWotlk;
import dmangos.protocol.group : ClientPartyAssignment, partyMemberStatsFull, raidReadyCheck, raidReadyCheckAnswer, raidReadyCheckFinished;
import dmangos.protocol.dungeonfinder : ClientLfgJoin, ClientLfgProposalResult, ClientLfgSetBootVote,
    ClientLfgSetRoles, ClientLfgTeleport, DungeonLock, JoinResult, MemberLocks, lfgPartyInfo, lfgPlayerInfo,
    lfgTeleportDenied, TeleportDenied;
import dmangos.world.data.clientdata : Team;

import dmangos.protocol.group : ClientUninviteGuid;
import dmangos.protocol.packet : ClientGuid;
import std.traits : Select;

/// `CMSG_GROUP_UNINVITE_GUID`'s body: 3.3.5a's has a reason (a Dungeon Finder group's vote's).
alias UninviteRequest = Select!(isWotlk, ClientUninviteGuid, ClientGuid);
import dmangos.protocol.instance : RaidLockout, SavedInstanceExtend;
import dmangos.protocol.login : raidDifficulty;
import dmangos.protocol.packet : ClientWord, packet;
import dmangos.world.core.worldenvironment : WorldEnvironment;
import dmangos.world.core.online : PartyPet;
import dmangos.world.social.dungeonfinder : enterDungeonFinderDungeon, leaveDungeonFinderDungeon, Seeker, locksOf,
    rewardsOf;
import dmangos.world.social.dungeonqueue : DungeonAsk, dungeonNumbers, rolesForClass, spellDungeonCooldown,
    spellDungeonDeserter, dungeonDone;

/// See the module documentation.
final class Grouping
{
    import dmangos.world.character : Character, PlayerDirectory;
    import dmangos.world.core.context : WorldContext;
    import dmangos.world.instances.dungeons : Dungeons;
    import dmangos.world.social.group : Groups;
    import dmangos.world.session : Handles, WorldState;

    private Character me;

    // What it uses of the world, handed at construction.
    private WorldContext context;
    private Groups groups;
    private PlayerDirectory players;
    private WorldEnvironment env;
    private Dungeons dungeons; /// the binds Raid Info lists

    ///
    this(Character me, WorldContext context, Groups groups, PlayerDirectory players,
        WorldEnvironment env,
        Dungeons dungeons)
    {
        this.dungeons = dungeons;
        this.env = env;
        this.me = me;
        this.context = context;
        this.groups = groups;
        this.players = players;
    }

    import std.random : uniform;
    import dmangos.bytes : ByteReader, ByteWriter;
    import dmangos.world.social.group;
    import dmangos.world.social.groupservice : GroupOp;
    import dmangos.world.core.map : packetBody;
    import dmangos.world.core.names : normalizedName;
    import dmangos.world.core.online : OnlinePlayer;
    import dmangos.world.session.opcodes;
    import dmangos.world.session.packets;

package(dmangos.world):
    /// `SMSG_PARTY_COMMAND_RESULT`: how a group command went.
    void sendPartyResult(PartyOperation operation, string member, PartyResult result)
    {
        me.send(ServerPartyCommandResult(operation, member, result));
    }

    /// The other session of an online player.
    package(dmangos.world) static Character sessionOf(OnlinePlayer player)
    {
        return cast(Character) player;
    }

    /// Runs a group command where the groups change (`GroupService`).
    void groupCommand(GroupOp op, ulong target = 0, string text = null, string text2 = null, uint number = 0,
        uint number2 = 0, const(uint)[] numbers = null)
    {
        context.groupCommand(me, op, target, text, text2, number, number2, numbers);
    }

    @Handles(Opcode.CMSG_GROUP_INVITE, WorldState.inWorld)
    void handleGroupInvite(const ClientGroupName request)
    {
        const name = normalizedName(request.name);
        if (name is null)
            return sendPartyResult(PartyOperation.PARTY_OP_INVITE, request.name, PartyResult.ERR_BAD_PLAYER_NAME_S);
        groupCommand(GroupOp.invite, 0, name);
    }

    @Handles(Opcode.CMSG_GROUP_ACCEPT, WorldState.inWorld)
    void handleGroupAccept()
    {
        groupCommand(GroupOp.accept);
    }

    @Handles(Opcode.CMSG_GROUP_DECLINE, WorldState.inWorld)
    void handleGroupDecline()
    {
        groupCommand(GroupOp.decline);
    }

    @Handles(Opcode.CMSG_GROUP_UNINVITE_GUID, WorldState.inWorld)
    void handleGroupUninviteGuid(const UninviteRequest request)
    {
        static if (isWotlk)
            groupCommand(GroupOp.uninviteGuid, request.guid, null, request.reason);
        else
            groupCommand(GroupOp.uninviteGuid, request.guid);
    }

    @Handles(Opcode.CMSG_GROUP_UNINVITE, WorldState.inWorld)
    void handleGroupUninvite(const ClientGroupName request)
    {
        if (const name = normalizedName(request.name))
            groupCommand(GroupOp.uninvite, 0, name);
    }

    @Handles(Opcode.CMSG_GROUP_SET_LEADER, WorldState.inWorld)
    void handleGroupSetLeader(const ClientGuid request)
    {
        groupCommand(GroupOp.setLeader, request.guid);
    }

    /// Leaving the group, or giving up a group that never formed.
    @Handles(Opcode.CMSG_GROUP_DISBAND, WorldState.inWorld)
    void handleGroupDisband()
    {
        groupCommand(GroupOp.disband);
    }

    @Handles(Opcode.CMSG_LOOT_METHOD, WorldState.inWorld)
    void handleLootMethod(const ClientLootMethod request)
    {
        groupCommand(GroupOp.lootMethod, request.master, null, null, request.method, request.threshold);
    }

    @Handles(Opcode.MSG_MINIMAP_PING, WorldState.inWorld)
    void handleMinimapPing(const ClientMinimapPing request)
    {
        if (auto group = groups.of(me.state.guid))
            group.broadcast(packet(ServerMinimapPing(me.state.guid, request.x, request.y)),
                -1, me.state.guid);
    }

    @Handles(Opcode.MSG_RANDOM_ROLL, WorldState.inWorld)
    void handleRandomRoll(const ClientRandomRoll request)
    {
        if (request.minimum <= request.maximum && request.maximum <= 10_000)
            roll(request.minimum, request.maximum);
    }

    /// This player rolls from `low` to `high`: its group sees it, or itself alone. The number.
    package(dmangos.world) uint roll(uint low, uint high)
    {
        const number = uniform!"[]"(low, high);
        const result = packet(ServerRandomRoll(low, high, number, me.state.guid));
        if (auto group = groups.of(me.state.guid))
            group.broadcast(result);
        else
            me.deliver(result);
        return number;
    }

    /// The icon list (`0xFF`), or an icon put on a target by the leader or an assistant.
    @Handles(Opcode.MSG_RAID_TARGET_UPDATE, WorldState.inWorld)
    void handleRaidTargetUpdate(const ClientRaidTargetUpdate request)
    {
        auto group = groups.of(me.state.guid);
        if (group is null)
            return;
        const icon = request.icon;
        if (icon == 0xFF)
            return group.sendTargetIconList(me.state.guid);
        groupCommand(GroupOp.targetIcon, request.target, null, null, icon);
    }

    @Handles(Opcode.CMSG_GROUP_RAID_CONVERT, WorldState.inWorld)
    void handleGroupRaidConvert()
    {
        groupCommand(GroupOp.raidConvert);
    }

    @Handles(Opcode.CMSG_GROUP_CHANGE_SUB_GROUP, WorldState.inWorld)
    void handleGroupChangeSubGroup(const ClientGroupChangeSubGroup request)
    {
        groupCommand(GroupOp.changeSubGroup, 0, normalizedName(request.name), null, request.subGroup);
    }

    @Handles(Opcode.CMSG_GROUP_SWAP_SUB_GROUP, WorldState.inWorld)
    void handleGroupSwapSubGroup(const ClientGroupSwapSubGroup request)
    {
        groupCommand(GroupOp.swapSubGroup, 0, request.first, request.second);
    }

    @Handles(Opcode.CMSG_GROUP_ASSISTANT_LEADER, WorldState.inWorld)
    void handleGroupAssistantLeader(const ClientGroupAssistantLeader request)
    {
        groupCommand(GroupOp.assistant, request.guid, null, null, request.flag != 0);
    }

    static if (isTbc)
    {
        /// 2.4.3: the leader or an assistant names the raid's main tank or main assist (or clears it).
        @Handles(Opcode.MSG_PARTY_ASSIGNMENT, WorldState.inWorld)
        void handlePartyAssignment(const ClientPartyAssignment request)
        {
            groupCommand(GroupOp.partyAssignment, request.guid, null, null, request.assignment, request.apply);
        }
    }

    /// The leader asks (no body) and everyone is asked; a member answers (one byte) to the leader.
    @Handles(Opcode.MSG_RAID_READY_CHECK, WorldState.inWorld)
    void handleRaidReadyCheck(const ClientRaidReadyCheck request)
    {
        auto group = groups.of(me.state.guid);
        if (group is null)
            return;
        if (request.state.isNull)
        {
            if (group.isLeader(me.state.guid) || group.isAssistant(me.state.guid))
                group.broadcast(raidReadyCheck(me.state.guid));
            return;
        }
        const state = request.state.get;
        const answer = raidReadyCheckAnswer(me.state.guid, state);
        // 2.4.3 tells the whole group; 1.12 the leader
        static if (isTbc)
            group.broadcast(answer);
        else
            context.deliverTo(group.leader, answer.opcode, answer.body_);
    }

    /// 2.4.3: the leader's client ends the ready check; the group's are told.
    @Handles(Opcode.MSG_RAID_READY_CHECK_FINISHED, WorldState.inWorld)
    void handleRaidReadyCheckFinished()
    {
        static if (isTbc)
            if (auto group = groups.of(me.state.guid))
                if (group.isLeader(me.state.guid) || group.isAssistant(me.state.guid))
                    group.broadcast(raidReadyCheckFinished());
    }

    /// A member's stats; one another node simulates is asked for them there.
    @Handles(Opcode.CMSG_REQUEST_PARTY_MEMBER_STATS, WorldState.inWorld)
    void handleRequestPartyMemberStats(const ClientGuid request)
    {
        OnlinePlayer member = players.onlinePlayer(request.guid);
        if (member is null && context.battlegroup !is null)
            if (auto raid = context.battlegroup.raids.of(me.state.guid))
                if (raid.isMember(request.guid))
                    member = context.battlegroup.member(me.instanceId_, request.guid);
        if (member is null && context.cluster.requestMemberStats !is null)
            if (auto remote = players.remotePlayer(request.guid))
                return context.cluster.requestMemberStats(remote.node, me.state.guid, request.guid);
        me.deliver(partyMemberStatsFull(request.guid,
            member is null ? null : member.state, memberStatus(member), member is null ? PartyPet.init : member.partyPet));
    }

    /**
     * 2.4.3: the dungeon difficulty chosen (CMaNGOS-tbc `HandleSetDungeonDifficultyOpcode`): never inside a
     * dungeon, heroic only at level 70; a group's by its leader only, for the whole group (each member told).
     */
    @Handles(Opcode.MSG_SET_DUNGEON_DIFFICULTY, WorldState.inWorld)
    void handleSetDungeonDifficulty(const ClientWord request)
    {
        enum uint difficulties = 2, heroicLevel = 70;
        const mode = request.value;
        if (mode >= difficulties || (mode && me.state.level < heroicLevel))
            return;
        if (const entry = env.clientData.maps.lookup(me.state.mapId))
            if (entry.isDungeon)
                return;
        if (auto group = groups.of(me.state.guid))
        {
            if (group.leader == me.state.guid && group.difficulty != mode)
                group.setDifficulty(cast(ubyte) mode);
        }
        else
            env.worldDatabase.saveDungeonDifficulty(cast(uint) me.state.guid, cast(ubyte) mode);
    }

    /**
     * 3.3.5a: the raid difficulty chosen (0 ten players, 1 twenty-five, 2 and 3 their heroic): never inside a
     * dungeon; a group's by its leader only, for the whole group (TrinityCore 3.3.5 `HandleSetRaidDifficultyOpcode`).
     */
    static if (isWotlk)
    @Handles(Opcode.MSG_SET_RAID_DIFFICULTY, WorldState.inWorld)
    void handleSetRaidDifficulty(const ClientWord request)
    {
        enum uint difficulties = 4;
        const mode = request.value;
        if (mode >= difficulties)
            return;
        if (const entry = env.clientData.maps.lookup(me.state.mapId))
            if (entry.isDungeon)
                return;
        if (auto group = groups.of(me.state.guid))
        {
            if (group.leader == me.state.guid && group.raidDifficulty != mode)
                group.setRaidDifficulty(cast(ubyte) mode);
        }
        else
        {
            env.worldDatabase.saveRaidDifficulty(cast(uint) me.state.guid, cast(ubyte) mode);
            me.deliver(raidDifficulty(mode, inGroup: false));
        }
    }

    @Handles(Opcode.CMSG_REQUEST_RAID_INFO, WorldState.inWorld)
    void handleRequestRaidInfo()
    {
        import dmangos.protocol.instance : raidInstanceInfo;

        me.deliver(raidInstanceInfo(lockouts(withExpired: true)));
    }

    static if (isWotlk)
        /// 3.3.5a: a saved ID extended, or its extension taken back, from the Raid Info panel (patch 3.2.0); the panel
        /// shown anew.
        @Handles(Opcode.CMSG_SET_SAVED_INSTANCE_EXTEND, WorldState.inWorld)
        void handleSetSavedInstanceExtend(const SavedInstanceExtend request)
        {
            import dmangos.protocol.instance : raidInstanceInfo;

            if (dungeons.extendLock(me.state.guid, request.map, request.difficulty, request.extend))
                me.deliver(raidInstanceInfo(lockouts(withExpired: true)));
        }

    /**
     * Its binds with a lockout: a raid's, a heroic copy's once locked (their reset time set); 3.3.5a's extended ones
     * to the reset after next; `withExpired`, those that expired at the last reset too (none of the same map and
     * difficulty bound again).
     */
    private RaidLockout[] lockouts(bool withExpired = false)
    {
        import dmangos.world.instances.dungeons : Dungeons;

        RaidLockout[] list;
        const now = env.unixTime, guid = me.state.guid;
        foreach (key, id; dungeons.bindsOf(guid))
            if (const state = id in dungeons.instances)
                if (state.resetAt > now)
                {
                    const extended = dungeons.extensionOf(guid, id) == Dungeons.BindExtension.extended;
                    const until = state.resetAt + (extended ? dungeons.raidResetDays(state.mapId) * 86_400L : 0);
                    list ~= RaidLockout(key & ~Dungeons.difficultyBits, id, cast(uint) (until - now), state.difficulty,
                        extended: extended);
                }
        if (withExpired)
            foreach (id; dungeons.expiredBindsOf(guid))
                if (const state = id in dungeons.instances)
                    if (state.resetAt > now && Dungeons.bindKey(state.mapId, state.difficulty) !in dungeons.bindsOf(guid))
                        list ~= RaidLockout(state.mapId, id, cast(uint) (state.resetAt - now), state.difficulty,
                            expired: true);
        return list;
    }

    static if (isWotlk)
        /// 3.3.5a's calendar opened: no events, but the player's lockouts and the raids' resets, on the server's date.
        @Handles(Opcode.CMSG_CALENDAR_GET_CALENDAR, WorldState.inWorld)
        void handleCalendarGet()
        {
            import dmangos.protocol.login : calendar;
            import dmangos.world.session.charscreen : gameTimeBits;

            me.deliver(calendar(cast(uint) env.unixTime, gameTimeBits(), lockouts(), dungeons.raidResetSchedule()));
        }

    /// Logging out: invitations lapse; a party (not a raid) is left
    /// when logging out normally; the others see the player go offline.
    void leaveGroupsOnLogout(bool loggingOut)
    {
        groupCommand(GroupOp.logout, 0, null, null, loggingOut);
    }

    // 2.4.3's Looking For Group tool (`dmangos.world.social.lookingforgroup`). Each request goes to the group service,
    // which keeps the realm's list. (3.3.5a uses these numbers for its Dungeon Finder: not handled there.)
    static if (isTbc && !isWotlk)
    {
        import dmangos.protocol.lfg : ClientLfgComment, ClientLfgQuery, ClientSetLookingForGroup,
            ClientSetLookingForMore;

        /// The list for a wish asked for.
        @Handles(Opcode.MSG_LOOKING_FOR_GROUP, WorldState.inWorld)
        void handleLookingForGroupList(const ClientLfgQuery request)
        {
            groupCommand(GroupOp.lfgList, 0, null, null, request.type, request.entry);
        }

        /// One of the three wishes set (0: cleared).
        @Handles(Opcode.CMSG_SET_LOOKING_FOR_GROUP, WorldState.inWorld)
        void handleSetLookingForGroup(const ClientSetLookingForGroup request)
        {
            groupCommand(GroupOp.lfgWish, 0, null, null, request.slot, request.data);
        }

        /// The group's "more" set.
        @Handles(Opcode.CMSG_SET_LOOKING_FOR_MORE, WorldState.inWorld)
        void handleSetLookingForMore(const ClientSetLookingForMore request)
        {
            groupCommand(GroupOp.lfgMore, 0, null, null, 0, request.data);
        }

        @Handles(Opcode.CMSG_SET_LFG_COMMENT, WorldState.inWorld)
        void handleSetLfgComment(const ClientLfgComment request)
        {
            groupCommand(GroupOp.lfgComment, 0, request.comment);
        }

        @Handles(Opcode.CMSG_CLEAR_LOOKING_FOR_GROUP, WorldState.inWorld)
        void handleClearLookingForGroup()
        {
            groupCommand(GroupOp.lfgClearWishes);
        }

        @Handles(Opcode.CMSG_CLEAR_LOOKING_FOR_MORE, WorldState.inWorld)
        void handleClearLookingForMore()
        {
            groupCommand(GroupOp.lfgMore, 0, null, null, 0, 0);
        }

        @Handles(Opcode.CMSG_LFG_SET_AUTOJOIN, WorldState.inWorld)
        void handleSetAutoJoin()
        {
            groupCommand(GroupOp.lfgSwitch, 0, null, null, 0, 1);
        }

        @Handles(Opcode.CMSG_LFG_CLEAR_AUTOJOIN, WorldState.inWorld)
        void handleClearAutoJoin()
        {
            groupCommand(GroupOp.lfgSwitch, 0, null, null, 0, 0);
        }

        @Handles(Opcode.CMSG_LFM_SET_AUTOFILL, WorldState.inWorld)
        void handleSetAutoFill()
        {
            groupCommand(GroupOp.lfgSwitch, 0, null, null, 1, 1);
        }

        @Handles(Opcode.CMSG_LFM_CLEAR_AUTOFILL, WorldState.inWorld)
        void handleClearAutoFill()
        {
            groupCommand(GroupOp.lfgSwitch, 0, null, null, 1, 0);
        }
    }

    static if (isWotlk)
    {
        /// 3.3.5a's Dungeon Finder opened: the random dungeons' rewards and the dungeons the player may not join.
        @Handles(Opcode.CMSG_LFD_PLAYER_LOCK_INFO_REQUEST, WorldState.inWorld)
        void handlePlayerLockInfo()
        {
            const seeker = seekerOf(me);
            me.deliver(lfgPlayerInfo(rewardsOf(seeker, env.clientData, env.worldData),
                locksOf(seeker, env.clientData, env.worldData)));
        }

        /// ditto, for its group: the dungeons each other member may not join (those this node simulates).
        @Handles(Opcode.CMSG_LFD_PARTY_LOCK_INFO_REQUEST, WorldState.inWorld)
        void handlePartyLockInfo()
        {
            MemberLocks[] members;
            if (auto group = groups.of(me.state.guid))
                foreach (ref slot; group.members)
                    if (slot.guid != me.state.guid)
                        if (auto member = players.onlinePlayer(slot.guid))
                        {
                            const seeker = seekerOf(member);
                            members ~= MemberLocks(slot.guid, locksOf(seeker, env.clientData, env.worldData));
                        }
            me.deliver(lfgPartyInfo(members));
        }

        /// A join to the Dungeon Finder's queue, alone or for its group (whose members are then asked their roles).
        @Handles(Opcode.CMSG_LFG_JOIN, WorldState.inWorld)
        void handleLfgJoin(const ClientLfgJoin request)
        {
            const roles = rolesForClass(me.state.classId, request.roles);
            groupCommand(GroupOp.dungeonJoin, 0, request.comment, null,
                askOf(roles, request.noPartial != 0, request.achievements != 0).packed, refusal(),
                dungeonNumbers(request.slots, myLocks()));
        }

        /// Out of the queue (for a group: the group's).
        @Handles(Opcode.CMSG_LFG_LEAVE, WorldState.inWorld)
        void handleLfgLeave()
        {
            groupCommand(GroupOp.dungeonLeave);
        }

        /// An answer to its group's role check (no role: it declines).
        @Handles(Opcode.CMSG_LFG_SET_ROLES, WorldState.inWorld)
        void handleLfgSetRoles(const ClientLfgSetRoles request)
        {
            const roles = rolesForClass(me.state.classId, request.roles);
            groupCommand(GroupOp.dungeonRoles, 0, null, null, askOf(roles, noPartial: false, achievements: false).packed, refusal(),
                dungeonNumbers(null, myLocks()));
        }

        /// A vote on putting a member out of its Dungeon Finder group.
        @Handles(Opcode.CMSG_LFG_SET_BOOT_VOTE, WorldState.inWorld)
        void handleLfgSetBootVote(const ClientLfgSetBootVote vote)
        {
            groupCommand(GroupOp.dungeonKickVote, 0, null, null, vote.agrees != 0);
        }

        /// An answer to the dungeon offered to a group found.
        @Handles(Opcode.CMSG_LFG_PROPOSAL_RESULT, WorldState.inWorld)
        void handleLfgProposalResult(const ClientLfgProposalResult answer)
        {
            groupCommand(GroupOp.dungeonProposal, 0, null, null, answer.proposal, answer.accepted != 0);
        }

        /// Into the dungeon the Dungeon Finder made its group for, or out of it, back where it came from.
        @Handles(Opcode.CMSG_LFG_TELEPORT, WorldState.inWorld)
        void handleLfgTeleport(const ClientLfgTeleport request)
        {
            const group = groups.of(me.state.guid);
            const row = group is null || !group.dungeonSlot ? null
                : env.clientData.lfgDungeons.lookup(group.dungeonSlot & 0xFF_FFFF);
            if (row is null)
                return;
            if (!me.state.alive)
                return me.deliver(lfgTeleportDenied(TeleportDenied.dead));
            const inside = me.state.mapId == row.mapId;
            if (request.leaving && inside)
                leaveDungeonFinderDungeon(me);
            else if (!request.leaving && !inside && !enterDungeonFinderDungeon(me, row.id, env.clientData, env.worldData))
                me.deliver(lfgTeleportDenied(TeleportDenied.invalidLocation));
        }

        private DungeonAsk askOf(ubyte roles, bool noPartial, bool achievements)
        {
            return DungeonAsk(roles, cast(ubyte) me.state.level, noPartial, achievements,
                me.state.auras.find(spellDungeonCooldown) !is null,
                env.clientData.teamForRace(me.state.race) == Team.horde);
        }

        // What keeps the player out of any dungeon: Dungeon Deserter.
        private uint refusal()
        {
            return me.state.auras.find(spellDungeonDeserter) !is null ? JoinResult.deserterPlayer : JoinResult.ok;
        }

        private DungeonLock[] myLocks()
        {
            const seeker = seekerOf(me);
            return locksOf(seeker, env.clientData, env.worldData);
        }

        /// The map of the dungeon the Dungeon Finder made `guid`'s group for, while not done; else `uint.max`.
        private uint ownDungeonMap(ulong guid)
        {
            const group = groups.of(guid);
            if (group is null || !group.dungeonSlot || (group.dungeonFlags & dungeonDone))
                return uint.max;
            const row = env.clientData.lfgDungeons.lookup(group.dungeonSlot & 0xFF_FFFF);
            return row is null || row.mapId < 0 ? uint.max : row.mapId;
        }

        /// What the Dungeon Finder asks of `player`.
        private Seeker seekerOf(Character player)
        {
            Seeker seeker;
            seeker.level = player.state.level;
            seeker.team = env.clientData.teamForRace(player.state.race);
            seeker.maxLevel = env.settings.maxPlayerLevel;
            seeker.hasItem = (uint item) => player.state.hasItem(item);
            seeker.questRewarded = (uint quest) => player.quests.questRewarded(quest);
            seeker.doneToday = (uint quest) => player.quests.doneToday(quest);
            seeker.holidayActive = env.worldData.npcs.conditions.holidayActive;
            // (a group the Dungeon Finder made is not kept out of its own dungeon: asking for more for it)
            const own = ownDungeonMap(player.state.guid);
            seeker.savedToHeroic = (uint mapId) => mapId != own && (dungeons.bindKey(mapId, heroic: true)
                in dungeons.bindsOf(player.state.guid)) !is null;
            return seeker;
        }
    }
}

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

version (unittest)
{
    import std.zlib : uncompress;
    import dmangos.world.tests.testclient;
    import dmangos.world.objects.updatefields : UNIT_FIELD_HEALTH;

    /// The decompressed body of an `SMSG_COMPRESSED_UPDATE_OBJECT`.
    const(ubyte)[] inflate(const(ubyte)[] body_)
    {
        return cast(const(ubyte)[]) uncompress(body_[4 .. $]);
    }
}

/// Inviting, accepting, real health between members, party chat, and leaving on logout.
unittest
{
    import dmangos.world.social.group : MemberStatus, RemoveMethod;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f));
    auto jaina = loggedIn(context, db, 8, "Jaina", Position(-8940, -132, 83.5f));
    auto varian = loggedIn(context, db, 9, "Varian", Position(-8945, -132, 83.5f));
    anduin.read();
    jaina.read();

    // Unknown names, and oneself, are bad names.
    anduin.write(Opcode.CMSG_GROUP_INVITE, ClientGroupName("nobody"));
    auto reader = ByteReader(anduin.read()[0].body_);
    assert(deserialize!ServerPartyCommandResult(reader).result == PartyResult.ERR_BAD_PLAYER_NAME_S);

    anduin.write(Opcode.CMSG_GROUP_INVITE, ClientGroupName("jaina"));
    assert(opcodesOf(anduin.read()) == [Opcode.SMSG_PARTY_COMMAND_RESULT]);
    const invitation = jaina.read();
    reader = ByteReader(invitation[0].body_);
    assert(invitation[0].opcode == Opcode.SMSG_GROUP_INVITE
        && deserialize!ServerGroupInvite(reader).inviter == "Anduin");

    // Jaina accepts: a group with a row, two members, and Anduin leading.
    jaina.write(Opcode.CMSG_GROUP_ACCEPT, null);
    auto group = context.groups.of(7);
    assert(group !is null && group.isLeader(7) && group.members.length == 2 && db.groups.length == 1);
    const joined = jaina.read();
    assert(opcodesOf(joined).canFind(Opcode.SMSG_GROUP_LIST));

    // Jaina now sees Anduin's real health, and the others strangers' percentages.
    const anduinHealth = anduin.session.state.values[UNIT_FIELD_HEALTH];
    bool sawRealHealth;
    foreach (p; joined)
        if (p.opcode == Opcode.SMSG_COMPRESSED_UPDATE_OBJECT)
        {
            const update = inflate(p.body_);
            // One values block for guid 7 with health and maximum health: the last eight bytes.
            if (update[5] == 0 && update[6 .. 8] == [1, 7])
                sawRealHealth = update[$ - 8] == anduinHealth && anduinHealth != 100;
        }
    assert(sawRealHealth);
    anduin.read();
    varian.read();

    // Party chat reaches the group and nobody else.
    jaina.write(Opcode.CMSG_MESSAGECHAT, chatBody(ChatType.CHAT_MSG_PARTY, "inc"));
    assert(opcodesOf(anduin.read()) == [Opcode.SMSG_MESSAGECHAT]
        && opcodesOf(jaina.read()) == [Opcode.SMSG_MESSAGECHAT]);
    assert(varian.read().length == 0);

    // Varian is invited and declines; Anduin is told.
    anduin.write(Opcode.CMSG_GROUP_INVITE, ClientGroupName("Varian"));
    varian.read();
    varian.write(Opcode.CMSG_GROUP_DECLINE, null);
    assert(opcodesOf(anduin.read()).canFind(Opcode.SMSG_GROUP_DECLINE) && context.groups.invitationOf(9) is null);

    // Jaina cannot kick (she does not lead); Anduin can give her the lead.
    jaina.write(Opcode.CMSG_GROUP_UNINVITE_GUID, ClientGuid(7));
    reader = ByteReader(bodyOf(jaina.read(), Opcode.SMSG_PARTY_COMMAND_RESULT));
    assert(deserialize!ServerPartyCommandResult(reader).result == PartyResult.ERR_NOT_LEADER);
    anduin.write(Opcode.CMSG_GROUP_SET_LEADER, ClientGuid(8));
    assert(group.isLeader(8) && db.groups[group.id].leader == 8);
    assert(opcodesOf(anduin.read()).canFind(Opcode.SMSG_GROUP_SET_LEADER));

    // Logging out of a party leaves it; two are too few, so the group is gone.
    jaina.read();
    jaina.write(Opcode.CMSG_LOGOUT_REQUEST, null);
    assert(context.groups.of(7) is null && db.groups.length == 0);
    assert(bodyOf(anduin.read(), Opcode.SMSG_GROUP_LIST).length == 24, "an empty list");
}

/// A raid survives a lost connection: the member shows offline, and is back in it after logging in.
unittest
{
    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(0, 0, 0));
    auto jaina = loggedIn(context, db, 8, "Jaina", Position(5, 0, 0));
    anduin.write(Opcode.CMSG_GROUP_INVITE, ClientGroupName("Jaina"));
    jaina.write(Opcode.CMSG_GROUP_ACCEPT, null);
    anduin.write(Opcode.CMSG_GROUP_RAID_CONVERT, null);
    auto raid = context.groups.of(7);
    assert(raid.isRaid && db.groups[raid.id].isRaid);
    anduin.read();
    jaina.read();

    // Raid chat, and a raid warning from the leader.
    jaina.write(Opcode.CMSG_MESSAGECHAT, chatBody(ChatType.CHAT_MSG_RAID, "pull?"));
    assert(opcodesOf(anduin.read()) == [Opcode.SMSG_MESSAGECHAT]
        && opcodesOf(jaina.read()) == [Opcode.SMSG_MESSAGECHAT]);
    jaina.write(Opcode.CMSG_MESSAGECHAT, chatBody(ChatType.CHAT_MSG_RAID_WARNING, "go"));
    assert(anduin.read().length == 0, "only the leader and assistants warn");
    anduin.write(Opcode.CMSG_MESSAGECHAT, chatBody(ChatType.CHAT_MSG_RAID_WARNING, "go"));
    assert(opcodesOf(jaina.read()) == [Opcode.SMSG_MESSAGECHAT]);

    // Jaina's connection drops: she stays, offline.
    jaina.session.disconnected();
    assert(context.groups.of(8) is raid);
    const list = bodyOf(anduin.read(), Opcode.SMSG_GROUP_LIST);
    assert(list[6 .. 12] == "Jaina\0" && list[20] == 0, "offline");

    // She logs in again and gets the list at once; her member stats asked for by Anduin.
    jaina = TestClient(new WorldSession(context, "127.0.0.1"), testKey);
    authenticate(jaina, "JAINA");
    jaina.write(Opcode.CMSG_PLAYER_LOGIN, ClientPlayerLogin(8));
    assert(opcodesOf(jaina.read()).canFind(Opcode.SMSG_GROUP_LIST));
    anduin.read();
    anduin.write(Opcode.CMSG_REQUEST_PARTY_MEMBER_STATS, ClientGuid(8));
    const stats = anduin.read();
    assert(stats[0].opcode == Opcode.SMSG_PARTY_MEMBER_STATS_FULL && stats[0].body_[6] == 1, "online");

    // Rolls go to the whole group.
    jaina.write(Opcode.MSG_RANDOM_ROLL, ClientRandomRoll(1, 100));
    auto reader = ByteReader(bodyOf(anduin.read(), Opcode.MSG_RANDOM_ROLL));
    const roll = deserialize!ServerRandomRoll(reader);
    assert(roll.roll >= 1 && roll.roll <= 100 && roll.guid == 8);
}
