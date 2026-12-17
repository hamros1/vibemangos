/**
 * Parties and raids: the group registry, each group's members and settings,
 * and the group list and member stats the members are sent.
 *
 * `Groups` is the registry: every group by id, and which group each player
 * belongs to or is invited to. It loads the `groups` and `group_member` rows
 * at start-up, so an offline member keeps its place. A `Group` is one party
 * or raid. Its methods keep the database up to date and tell the members
 * online, through `GroupDirectory`, what changed.
 *
 * In a cluster (docs/CLUSTER.md) the coordinator's `Groups` is the
 * only one that changes; it tells its members on any node, and every other
 * node keeps a mirror of its groups (`mirror`) for what it decides itself:
 * who sees whose health, party chat, member stats.
 *
 * A group is created in two steps: the first invitation makes
 * a group that only has a leader and invitees (`isCreated` is false, `id` is
 * 0); it gets an id and rows when the first invitee accepts.
 */
module dmangos.world.social.group;

import std.algorithm.searching : count, countUntil;
import std.range : only;

import dmangos.bytes : ByteWriter;
import dmangos.log;
import dmangos.world.data.database : GroupMemberRecord, GroupRecord, WorldDatabase;
import dmangos.world.core.defines : Power;
import dmangos.world.objects : HighGuid, UpdateValues, lowGuid, makeGuid;
import dmangos.world.core.online : OnlinePlayer, PartyPet;
import dmangos.cluster.protocol : GroupMemberState, GroupState;
import dmangos.world.session.opcodes : Opcode;
import dmangos.world.character.player : PlayerState;
import dmangos.world.objects.updatefields;
import dmangos.clientversion : isTbc;
import dmangos.protocol.group : PartyAura, partyAuraSlots, partyAuras;
import dmangos.protocol.group : emptyGroupList, groupDestroyed, groupSetLeader, groupUninvite, raidTargetList, raidTargetUpdate;
import dmangos.protocol.login : dungeonDifficulty;
import dmangos.protocol.packet : Packet;

enum uint maxGroupSize = 5;  /// members of a party, or of a raid's sub-group
enum uint maxRaidSize = 40;  /// members of a raid
enum uint maxRaidSubGroups = maxRaidSize / maxGroupSize; /// sub-groups of a raid
enum uint targetIconCount = 8; /// target icons a group can place

/// A party or a raid.
enum GroupType : ubyte
{
    normal = 0,
    raid = 1,
}

/// How a group's loot is shared.
enum LootMethod : ubyte
{
    freeForAll = 0,
    roundRobin = 1,
    masterLoot = 2,
    groupLoot = 3,
    needBeforeGreed = 4,
}

/// How a member leaves a group.
enum RemoveMethod
{
    leave,
    kick,
}

/// Flags of a member in the group list and in member stats.
enum MemberStatus : ubyte
{
    offline = 0x00,
    online = 0x01,
    pvp = 0x02,
    dead = 0x04,
    ghost = 0x08,
    pvpFreeForAll = 0x10,
    zoneOut = 0x20,
    afk = 0x40,
    dnd = 0x80,
}

/// What an `SMSG_PARTY_MEMBER_STATS` carries (2.4.3 has no negative auras' bit, so the pet's come down one: CMaNGOS-tbc
/// `GroupUpdateFlags`).
/// ditto
enum GroupUpdate : uint
{
    none = 0,
    status = 0x00000001,
    currentHealth = 0x00000002,
    maxHealth = 0x00000004,
    powerType = 0x00000008,
    currentPower = 0x00000010,
    maxPower = 0x00000020,
    level = 0x00000040,
    zone = 0x00000080,
    position = 0x00000100,
    auras = 0x00000200,
    negativeAuras = isTbc ? 0 : 0x00000400,
    petGuid = isTbc ? 0x00000400 : 0x00000800,
    petName = isTbc ? 0x00000800 : 0x00001000,
    petModel = isTbc ? 0x00001000 : 0x00002000,
    petCurrentHealth = isTbc ? 0x00002000 : 0x00004000,
    petMaxHealth = isTbc ? 0x00004000 : 0x00008000,
    petPowerType = isTbc ? 0x00008000 : 0x00010000,
    petCurrentPower = isTbc ? 0x00010000 : 0x00020000,
    petMaxPower = isTbc ? 0x00020000 : 0x00040000,
    petAuras = isTbc ? 0x00040000 : 0x00080000,
    petNegativeAuras = isTbc ? 0 : 0x00100000,
    pet = isTbc ? 0x0007FC00 : 0x001FF800,  /// every pet flag
    full = isTbc ? 0x0007FFFF : 0x001FFFFF, /// every flag
}

private enum : uint
{
    playerFlagsAfk = 0x02,
    playerFlagsDnd = 0x04,
}

/// A member's party frame as told (`Group.updateFramesOutOfRange`): its auras and its pet's guid,
/// health, most health, power, most power and auras.
private struct FrameTold
{
    PartyAura[partyAuraSlots] auras, petAuras;
    ulong pet;
    uint[4] petStats;

    static FrameTold of(const ref UpdateValues values, PartyPet pet)
    {
        FrameTold told;
        told.auras = partyAuras(values);
        if (pet.values is null)
            return told;
        told.pet = pet.guid;
        told.petAuras = partyAuras(*pet.values);
        const power = pet.values.powerType;
        told.petStats = [pet.values.health, pet.values.maxHealth, pet.values.power(power), pet.values.maxPower(power)];
        return told;
    }
}

/// The slots whose aura differs between `before` and `now`.
private ulong changedSlots(const PartyAura[partyAuraSlots] before, const PartyAura[partyAuraSlots] now)
{
    ulong changed;
    foreach (i; 0 .. partyAuraSlots)
        if (before[i] != now[i])
            changed |= 1UL << i;
    return changed;
}

/// A member's status flags: online, away, busy, between maps. There is no PvP or death yet.
ubyte memberStatus(const OnlinePlayer member)
{
    if (member is null)
        return MemberStatus.offline;
    ubyte flags = MemberStatus.online;
    const playerFlags = member.state.values.get!PLAYER_FLAGS;
    if (member.transferring)
        flags |= MemberStatus.zoneOut;
    if (playerFlags & playerFlagsAfk)
        flags |= MemberStatus.afk;
    if (playerFlags & playerFlagsDnd)
        flags |= MemberStatus.dnd;
    return flags;
}

/// Finds group members online, on this node or (in a cluster) another.
interface GroupDirectory
{
    /// The player, if this node simulates it; null otherwise.
    OnlinePlayer local(ulong guid);

    /// Sends a packet to a player online on any node; false if it is not online.
    bool deliverTo(ulong guid, Opcode opcode, const(ubyte)[] body_);
    /// ditto: a packet of `dmangos.protocol`.
    final bool deliverTo(ulong guid, const Packet packet)
    {
        return deliverTo(guid, packet.opcode, packet.body_);
    }

    /// The status flags of a player on any node; `MemberStatus.offline` if not online.
    ubyte statusOf(ulong guid);

    /// Whether two players see each other.
    bool seeEachOther(ulong a, ulong b);
}

/// One member of a group.
struct MemberSlot
{
    ulong guid;
    string name;
    ubyte subGroup;
    bool assistant;
    ubyte dungeonRole; /// 3.3.5a: in a group the Dungeon Finder made, the role it took (`DungeonRole`)
    uint dungeonRandom; /// ... and the random dungeon it queued for (its id; 0: it chose the dungeon)
}

/// See the module documentation.
final class Group
{
    uint id;                      /// 0 until created
    GroupType type;
    ulong leader;
    string leaderName;
    private long leaderOfflineSince;
    ulong mainTank;
    ulong mainAssistant;
    LootMethod lootMethod = LootMethod.groupLoot;
    ulong looter;                 /// the master looter
    ulong nextLooter;             /// `m_currentLooterGuid`: round robin's next turn
    ubyte lootThreshold = 2;      /// uncommon (green) quality
    ulong[targetIconCount] targetIcons;
    ubyte difficulty;             /// 2.4.3: its dungeon difficulty (0 normal, 1 heroic), its leader's choice
    ubyte raidDifficulty;         /// 3.3.5a: its raid difficulty (0 ten players, 1 twenty-five), ditto
    uint dungeonSlot;             /// 3.3.5a: the dungeon the Dungeon Finder made it for (its slot; 0: none)
    ubyte dungeonFlags;           /// ... and how that stands (0x2: done)
    uint[ulong] queuedIn;         /// ... the queue ticket each member came by (not saved: none known, all strangers)
    /// Each member's frame as its out-of-range members were last told (`updateFramesOutOfRange`).
    private FrameTold[ulong] framesTold;

    /// Chooses an eligible member in party order and advances to the next eligible member.
    ulong takeLootTurn(const(ulong)[] eligible, const(ulong)[] order = null)
    {
        import std.algorithm.searching : canFind;

        if (order is null)
            order = lootTurnOrder(null);
        if (!order.length)
            return 0;
        size_t start;
        foreach (i, guid; order)
            if (guid == nextLooter)
                start = i;
        ulong first;
        foreach (offset; 0 .. order.length)
        {
            const guid = order[(start + offset) % order.length];
            if (!eligible.canFind(guid))
                continue;
            if (first)
            {
                nextLooter = guid;
                return first;
            }
            first = guid;
        }
        return first;
    }

    /// Keep the recorded rotation across a reload, removing former members and appending new ones.
    package ulong[] lootTurnOrder(const(ulong)[] previous) const
    {
        import std.algorithm.searching : canFind;

        ulong[] order;
        foreach (guid; previous)
            if (isMember(guid))
                order ~= guid;
        foreach (ref slot; slots)
            if (!order.canFind(slot.guid))
                order ~= slot.guid;
        return order;
    }

    package @property bool persistentLootTurns() const
    {
        return owner.writer !is null; // (any database at all)
    }

    private
    {
        Groups owner;
        MemberSlot[] slots;
        string[ulong] invitees;  // guid -> name
    }

    invariant (slots.length <= maxRaidSize);

    private this(Groups owner)
    {
        this.owner = owner;
    }

    /// The members, in the order they joined.
    @property const(MemberSlot)[] members() const
    {
        return slots;
    }

    /// Whether the group exists yet: it has members, not only a leader and invitees.
    @property bool isCreated() const
    {
        return slots.length > 0;
    }

    /// Whether it is a raid.
    @property bool isRaid() const
    {
        return type == GroupType.raid;
    }

    /// Whether it has no room for another member.
    @property bool isFull() const
    {
        return slots.length >= (isRaid ? maxRaidSize : maxGroupSize);
    }

    /// Fewer members than this, and the group is disbanded.
    enum uint membersMinCount = 2;

    /// Whether `guid` is a member.
    bool isMember(ulong guid) const
    {
        return slotIndex(guid) >= 0;
    }

    /// Whether `guid` leads the group.
    bool isLeader(ulong guid) const
    {
        return leader == guid;
    }

    /// Whether `guid` is a member with the assistant flag.
    bool isAssistant(ulong guid) const
    {
        const i = slotIndex(guid);
        return i >= 0 && slots[i].assistant;
    }

    /// The member called `name` (exactly), or 0.
    ulong memberGuid(string name) const
    {
        foreach (ref slot; slots)
            if (slot.name == name)
                return slot.guid;
        return 0;
    }

    /// The sub-group of a member, or `maxRaidSubGroups + 1` for a stranger.
    ubyte subGroupOf(ulong guid) const
    {
        const i = slotIndex(guid);
        return i >= 0 ? slots[i].subGroup : maxRaidSubGroups + 1;
    }

    /// Whether a raid's sub-group has room for another member.
    bool hasFreeSlot(ubyte subGroup) const
    {
        return isRaid && subGroup < maxRaidSubGroups && countIn(subGroup) < maxGroupSize;
    }

    /// Whether the online player `guid` was invited and has not answered.
    bool isInvited(ulong guid) const
    {
        return (guid in invitees) !is null;
    }

    /// The invitee called `name`: its guid, or 0.
    ulong invitedGuid(string name) const
    {
        foreach (guid, invitee; invitees)
            if (invitee == name)
                return guid;
        return 0;
    }

    // -----------------------------------------------------------------------
    // Invitations
    // -----------------------------------------------------------------------

    /// Invites a player: false if the player is already invited somewhere or in a group.
    bool addInvite(ulong guid, string name)
    {
        if (owner.invitationOf(guid) !is null || owner.of(guid) !is null)
            return false;
        invitees[guid] = name;
        owner.invitedTo[guid] = this;
        return true;
    }

    /// Invites the leader of a group that is not created yet.
    bool addLeaderInvite(ulong guid, string name)
    {
        if (!addInvite(guid, name))
            return false;
        leader = guid;
        leaderName = name;
        return true;
    }

    /// Drops a player's invitation.
    void removeInvite(ulong guid)
    {
        invitees.remove(guid);
        if (auto group = guid in owner.invitedTo)
            if (*group is this)
                owner.invitedTo.remove(guid);
    }

    /// Drops every invitation.
    void removeAllInvites()
    {
        foreach (guid; invitees.keys)
            removeInvite(guid);
    }

    /// Number of invitations not yet answered.
    @property size_t inviteeCount() const
    {
        return invitees.length;
    }

    // -----------------------------------------------------------------------
    // Members
    // -----------------------------------------------------------------------

    /// Gives the group an id and its row, with the leader as its first member.
    void create()
    in (!isCreated && leader != 0)
    {
        id = owner.takeId();
        type = GroupType.normal;
        lootMethod = LootMethod.groupLoot;
        lootThreshold = 2;
        looter = leader;
        static if (isTbc) // the leader's own difficulty (CMaNGOS-tbc `Group::Create`)
            if (owner.database !is null)
            {
                difficulty = owner.database.loadDungeonDifficulty(cast(uint) leader);
                raidDifficulty = owner.database.loadRaidDifficulty(cast(uint) leader);
            }
        const row = record();
        if (owner.database !is null)
            owner.database.createGroup(row);
        owner.byId[id] = this;
        removeInvite(leader);
        addMember(leader, leaderName);
    }

    /// Adds a member: false if the group is full.
    bool addMember(ulong guid, string name)
    {
        if (isFull || guid == 0)
            return false;
        ubyte subGroup;
        if (isRaid)
        {
            while (subGroup < maxRaidSubGroups && countIn(subGroup) >= maxGroupSize)
                ++subGroup;
            if (subGroup == maxRaidSubGroups)
                return false;
        }
        const slot = MemberSlot(guid, name, subGroup, false);
        slots ~= slot;
        removeInvite(guid);
        owner.memberOf[guid] = this;
        if (!isRaid)
            targetIcons[] = 0;
        if (owner.database !is null)
            owner.database.addGroupMember(id, GroupMemberRecord(lowGuid(guid), name, false, subGroup));

        sendUpdate();
        if (auto player = owner.directory.local(guid))
        {
            player.groupChanged(); // both ways: what it sees of the members in sight, and they of it
            updatePlayerOutOfRange(player, GroupUpdate.full);
        }
        return true;
    }

    /**
     * Takes a member out, kicked or leaving. A group left with fewer than two
     * members is disbanded. Returns the number of members left.
     */
    size_t removeMember(ulong guid, RemoveMethod method)
    {
        if (dungeonSlot && owner.leavingDungeonGroup !is null && isMember(guid))
            owner.leavingDungeonGroup(this, guid, method);
        if (slots.length <= membersMinCount)
        {
            disband(true);
            return 0;
        }
        const leaderChanged = removeSlot(guid);
        if (method == RemoveMethod.kick)
            owner.directory.deliverTo(guid, groupUninvite());
        sendEmptyList(guid);
        if (auto player = owner.directory.local(guid))
            player.groupChanged();
        if (leaderChanged)
            broadcast(groupSetLeader(leaderName));
        sendUpdate();
        return slots.length;
    }

    /// Makes member `guid` the leader, and tells the group.
    void changeLeader(ulong guid)
    {
        const i = slotIndex(guid);
        if (i < 0)
            return;
        setLeader(guid);
        broadcast(groupSetLeader(slots[i].name));
        sendUpdate();
    }

    /// Disbands the group: every member is told, and the rows are deleted.
    void disband(bool hideDestroy = false)
    {
        auto former = slots;
        slots = null;
        foreach (ref slot; former)
        {
            owner.memberOf.remove(slot.guid);
            if (!hideDestroy)
                owner.directory.deliverTo(slot.guid, groupDestroyed());
            sendEmptyList(slot.guid);
            if (auto player = owner.directory.local(slot.guid))
                player.groupChanged();
        }
        removeAllInvites();
        if (id)
        {
            if (owner.database !is null)
                owner.database.deleteGroup(id);
            owner.byId.remove(id);
            if (owner.removed !is null)
                owner.removed(id);
        }
        leader = 0;
        leaderName = null;
    }

    /// 3.3.5a: the Dungeon Finder made the group for dungeon `slot`, its members in `roles` (`DungeonRole`, by
    /// guid), from the random dungeons in `randoms` (ids, by guid; none: chosen): saved, and told.
    void formedForDungeon(uint slot, const ubyte[ulong] roles, const uint[ulong] randoms)
    {
        const more = slot == dungeonSlot && !(dungeonFlags & 0x2); // (more for the same dungeon: randoms kept)
        dungeonSlot = slot;
        dungeonFlags = 0;
        foreach (ref member; slots)
        {
            member.dungeonRole = roles.get(member.guid, ubyte(0));
            member.dungeonRandom = randoms.get(member.guid, more ? member.dungeonRandom : 0u);
            saveSlot(member);
        }
        save();
        sendUpdate();
    }

    /// 3.3.5a: how many of the group the Dungeon Finder put with `guid`: who did not queue with it.
    uint strangersTo(ulong guid) const
    {
        const own = queuedIn.get(guid, 0);
        uint n;
        foreach (ref member; slots)
            n += member.guid != guid && (!own || queuedIn.get(member.guid, 0) != own);
        return n;
    }

    /// 3.3.5a: dungeon `dungeon` (its id), the one the Dungeon Finder made the group for, is done: saved, and told.
    void dungeonFinished(uint dungeon)
    {
        enum ubyte done = 0x2; // (`dungeonDone`)
        if (!dungeonSlot || (dungeonSlot & 0xFF_FFFF) != dungeon || (dungeonFlags & done))
            return;
        dungeonFlags |= done;
        save();
        sendUpdate();
    }

    /// Makes the party a raid.
    void convertToRaid()
    {
        type = GroupType.raid;
        save();
        sendUpdate();
    }

    /// Gives or takes a member's assistant flag: raids only.
    void setAssistant(ulong guid, bool state)
    {
        if (!isRaid)
            return;
        const i = slotIndex(guid);
        if (i < 0)
            return;
        slots[i].assistant = state;
        saveSlot(slots[i]);
        sendUpdate();
    }

    /// 2.4.3: member `guid` the main tank (`assignment` 0) or main assist (1), or (not `apply`) no longer.
    void setAssignment(uint assignment, ulong guid, bool apply)
    {
        if (assignment > 1 || slotIndex(guid) < 0)
            return;
        auto held = assignment == 0 ? &mainTank : &mainAssistant;
        if (apply)
            *held = guid;
        else if (*held == guid)
            *held = 0;
        else
            return;
        save();
        sendUpdate();
    }

    /// Moves a member to another sub-group: raids only.
    void changeSubGroup(ulong guid, ubyte subGroup)
    {
        if (!isRaid || subGroup >= maxRaidSubGroups)
            return;
        const i = slotIndex(guid);
        if (i < 0 || slots[i].subGroup == subGroup)
            return;
        slots[i].subGroup = subGroup;
        saveSlot(slots[i]);
        sendUpdate();
    }

    /// The loot settings: method, master looter and threshold together.
    void setLoot(LootMethod method, ulong master, ubyte threshold)
    {
        // The threshold "can be set to Uncommon, Rare, or Epic"; the master looter is a member (WoWWiki "Party",
        // 2006: "set by the party leader by right-clicking on any member's portrait"). Otherwise nothing changes.
        enum ubyte uncommon = 2, epic = 4;
        if (threshold < uncommon || threshold > epic || (method == LootMethod.masterLoot && !isMember(master)))
            return;
        lootMethod = method;
        looter = master;
        lootThreshold = threshold;
        save();
        sendUpdate();
    }

    /// 2.4.3: the leader chose the dungeon difficulty: each member online is told (`MSG_SET_DUNGEON_DIFFICULTY`).
    void setDifficulty(ubyte to)
    {
        difficulty = to;
        save();
        broadcast(dungeonDifficulty(to, inGroup: true));
        sendUpdate();
    }

    /// 3.3.5a: the leader chose the raid difficulty: each member online is told (`MSG_SET_RAID_DIFFICULTY`).
    void setRaidDifficulty(ubyte to)
    {
        raidDifficulty = to;
        save();
        broadcast(imported!"dmangos.protocol.login".raidDifficulty(to, inGroup: true));
        sendUpdate();
    }

    /// An icon on a target; a target has one icon at most.
    void setTargetIcon(ubyte icon, ulong target, ulong setter = 0)
    {
        if (icon >= targetIconCount)
            return;
        if (target)
            foreach (ubyte i, ref other; targetIcons)
                if (other == target)
                    setTargetIcon(i, 0, setter);
        targetIcons[icon] = target;
        broadcast(raidTargetUpdate(icon, target, setter));
        changed();
    }

    /// Sends the target icons to member `to`.
    void sendTargetIconList(ulong to)
    {
        owner.directory.deliverTo(to, raidTargetList(targetIcons));
    }

    // -----------------------------------------------------------------------
    // Telling the members
    // -----------------------------------------------------------------------

    /// The group list, to every member online.
    void sendUpdate()
    {
        foreach (ref slot; slots)
            if (owner.directory.statusOf(slot.guid) != MemberStatus.offline)
                sendUpdateTo(slot.guid);
        changed();
    }

    /// The `SMSG_GROUP_LIST` a member sees, everyone but itself.
    void sendUpdateTo(ulong guid)
    {
        const self = slotIndex(guid);
        if (self < 0)
            return;
        import dmangos.protocol.group : groupList, GroupListMember, GroupListView;

        GroupListMember[] others;
        foreach (i, ref slot; slots)
            if (i != self)
                others ~= GroupListMember(slot.name, slot.guid, owner.directory.statusOf(slot.guid), flagsOf(slot),
                    rolesOf(slot.guid), slot.dungeonRole);
        const view = GroupListView(cast(ubyte) type, flagsOf(slots[self]), others, leader, slots.length > 1,
            cast(ubyte) lootMethod, lootMethod == LootMethod.masterLoot ? looter : 0UL, lootThreshold, difficulty,
            rolesOf(guid), raidDifficulty, dungeonSlot, dungeonFlags, slots[self].dungeonRole);
        owner.directory.deliverTo(guid, groupList(view));
    }

    /**
     * A packet to every member online, or those of one sub-group, except
     * `except`.
     */
    void broadcast(const Packet packet, int subGroup = -1, ulong except = 0)
    {
        broadcast(packet.opcode, packet.body_, subGroup, except);
    }

    /// ditto
    void broadcast(Opcode opcode, const(ubyte)[] body_, int subGroup = -1, ulong except = 0)
    {
        foreach (ref slot; slots)
            if (slot.guid != except && (subGroup < 0 || slot.subGroup == subGroup))
                owner.directory.deliverTo(slot.guid, opcode, body_);
    }

    /**
     * Member stats to the members that do not see `player`; those
     * who see it get its fields instead.
     */
    void updatePlayerOutOfRange(OnlinePlayer player, uint mask, ulong auraSlots = 0, ulong petAuraSlots = 0)
    {
        if (mask == GroupUpdate.none)
            return;
        const guid = player.state.guid;
        const stats = imported!"dmangos.protocol.group".partyMemberStats(player.state, mask, memberStatus(player),
            auraSlots, player.partyPet, petAuraSlots);
        foreach (ref slot; slots)
            if (slot.guid != guid && !owner.directory.seeEachOther(slot.guid, guid))
                owner.directory.deliverTo(slot.guid, stats);
    }

    /**
     * Tells the members that do not see `player` what changed in its party frame since they were
     * last told: its auras' slots (an emptied one with spell 0); its pet, whole when it is another or gone; the pet's
     * health, power and auras (OregonCore's aura update mask and pet flags). Called at each regeneration tick.
     */
    void updateFramesOutOfRange(OnlinePlayer player)
    {
        const guid = player.state.guid, pet = player.partyPet;
        const now = FrameTold.of(player.state.values, pet);
        const before = framesTold.get(guid, FrameTold.init);
        const auraSlots = changedSlots(before.auras, now.auras);
        uint mask = auraUpdateFlags(auraSlots, GroupUpdate.auras, GroupUpdate.negativeAuras);
        ulong petSlots;
        if (now.pet != before.pet)
        {
            mask |= GroupUpdate.pet;
            petSlots = changedSlots(FrameTold.init.petAuras, now.petAuras);
        }
        else if (now.pet)
        {
            static immutable uint[4] statFlags = [GroupUpdate.petCurrentHealth, GroupUpdate.petMaxHealth,
                GroupUpdate.petCurrentPower, GroupUpdate.petMaxPower];
            foreach (i, flag; statFlags)
                if (now.petStats[i] != before.petStats[i])
                    mask |= flag;
            petSlots = changedSlots(before.petAuras, now.petAuras);
            mask |= auraUpdateFlags(petSlots, GroupUpdate.petAuras, GroupUpdate.petNegativeAuras);
        }
        if (!mask)
            return;
        framesTold[guid] = now;
        updatePlayerOutOfRange(player, mask, auraSlots, petSlots);
    }

    private static uint auraUpdateFlags(ulong slots, GroupUpdate auras, GroupUpdate debuffs)
    {
        static if (isTbc)
            return slots ? auras : GroupUpdate.none;
        else
            return (cast(uint) slots ? auras : GroupUpdate.none)
                | (slots >> 32 ? debuffs : GroupUpdate.none);
    }

    /// A member logged in or out.
    void updatePlayerOnlineStatus(OnlinePlayer player, bool online)
    {
        if (!isMember(player.state.guid))
            return;
        sendUpdate();
        if (online)
            updatePlayerOutOfRange(player, GroupUpdate.full);
    }

    /// The row this group is saved as.
    GroupRecord record() const
    {
        GroupRecord r;
        r.id = id;
        r.leader = lowGuid(leader);
        r.mainTank = lowGuid(mainTank);
        r.mainAssistant = lowGuid(mainAssistant);
        r.lootMethod = lootMethod;
        r.looter = lowGuid(looter);
        r.lootThreshold = lootThreshold;
        r.icons = targetIcons;
        r.isRaid = isRaid;
        r.difficulty = difficulty;
        r.raidDifficulty = raidDifficulty;
        r.dungeonSlot = dungeonSlot;
        r.dungeonFlags = dungeonFlags;
        return r;
    }

private:
    ptrdiff_t slotIndex(ulong guid) const
    {
        return slots.countUntil!(s => s.guid == guid);
    }

    size_t countIn(ubyte subGroup) const
    {
        return slots.count!(s => s.subGroup == subGroup);
    }

    /// 2.4.3: `guid`'s main tank (0x02) and main assist (0x04) flags.
    ubyte rolesOf(ulong guid) const
    {
        static if (isTbc)
            return cast(ubyte)((guid && guid == mainTank ? 0x02 : 0) | (guid && guid == mainAssistant ? 0x04 : 0));
        else
            return 0;
    }

    static ubyte flagsOf(const ref MemberSlot slot)
    {
        return cast(ubyte)(slot.subGroup | (slot.assistant ? 0x80 : 0));
    }

    /// Removes a member's slot: true if the leader left, and a new one was chosen.
    bool removeSlot(ulong guid)
    {
        import std.algorithm.mutation : remove;

        owner.memberOf.remove(guid);
        framesTold.remove(guid);
        slots = slots.remove!(s => s.guid == guid);
        if (mainTank == guid)
            mainTank = 0;
        if (mainAssistant == guid)
            mainAssistant = 0;
        if (owner.database !is null)
            owner.database.removeGroupMember(lowGuid(guid));
        if (leader != guid)
            return false;
        chooseLeader();
        return true;
    }

    /// A new leader: an online assistant in a raid, any online member in a party, else the first.
    void chooseLeader()
    {
        const chosen = onlineLeaderCandidate();
        if (chosen)
            setLeader(chosen);
        else if (slots.length)
            setLeader(slots[0].guid);
    }

    package void updateOfflineLeader(long now, uint delay)
    {
        if (!delay || owner.directory.statusOf(leader) != MemberStatus.offline)
        {
            leaderOfflineSince = 0;
            return;
        }
        if (!leaderOfflineSince)
            leaderOfflineSince = now;
        if (now - leaderOfflineSince >= delay)
            if (const chosen = onlineLeaderCandidate())
                changeLeader(chosen);
    }

    private ulong onlineLeaderCandidate()
    {
        ulong first, chosen;
        foreach (ref slot; slots)
        {
            if (owner.directory.statusOf(slot.guid) == MemberStatus.offline)
                continue;
            if (isRaid && !slot.assistant)
            {
                if (first == 0)
                    first = slot.guid;
                continue;
            }
            chosen = slot.guid;
            break;
        }
        return chosen ? chosen : first;
    }

    /// Sets the leader and saves it; the old and new leaders are told.
    void setLeader(ulong guid)
    {
        const i = slotIndex(guid);
        if (i < 0)
            return;
        const previous = leader;
        leader = guid;
        leaderOfflineSince = 0;
        leaderName = slots[i].name;
        save();
        foreach (who; only(previous, guid))
            if (auto player = owner.directory.local(who))
                player.groupChanged(); // the leader flag moves
    }

    void save()
    {
        if (id && owner.database !is null)
        {
            const row = record();
            owner.database.updateGroup(row);
        }
    }

    void saveSlot(const ref MemberSlot slot)
    {
        if (owner.database !is null)
            owner.database.updateGroupMember(GroupMemberRecord(lowGuid(slot.guid), slot.name, slot.assistant,
            slot.subGroup, slot.dungeonRole, slot.dungeonRandom));
    }

    void sendEmptyList(ulong guid)
    {
        owner.directory.deliverTo(guid, emptyGroupList());
    }

    /// A created group changed: other nodes' mirrors follow.
    void changed()
    {
        if (id && owner.changes !is null)
            owner.changes(this);
    }

}

/// One pending invitation, including the leader when the first accept will create the party.
package struct OpenGroupInvite
{
    uint group;
    ulong leader, recipient;
    string leaderName, recipientName;
}

/// See the module documentation.
final class Groups
{
    package(dmangos.world)
    {
        WorldDatabase delegate() writer; // the database as it is now (a cluster node's fenced one, once fenced)
        GroupDirectory directory;
        uint nextId;
        uint delegate() idSource;  // a cluster member's group ids; null: `nextId`
        Group[uint] byId;
        Group[ulong] memberOf;   // player guid -> created group
        Group[ulong] invitedTo;  // player guid -> group it is invited to (or leads, before creation)
    }

    /// Optional match-only groups shared by the battlegroup hosts.
    Groups battlegroundRaids;
    private uint realmNamespace;

    /// In a cluster, on the coordinator: a group changed, or was disbanded (`stateOf`, for the mirrors).
    void delegate(const Group group) changes;
    void delegate(uint id) removed; /// ditto
    /// 3.3.5a: member `guid` is leaving (or put out of) a group the Dungeon Finder made (`Group.dungeonSlot`).
    void delegate(const Group group, ulong guid, RemoveMethod method) leavingDungeonGroup;

    ///
    /// The next group id.
    uint takeId()
    {
        return idSource !is null ? idSource() : nextId++;
    }

    /// The database its groups are written to: the world's as it is at each write, never one kept from before
    /// (cluster fencing replaces the world's database after the groups are made).
    package(dmangos.world) @property WorldDatabase database()
    {
        return writer is null ? null : writer();
    }

    /// Groups written to `writer`'s database, looked up at each write.
    this(WorldDatabase delegate() writer, GroupDirectory directory, uint nextId, uint realmNamespace = 0)
    in (directory !is null && nextId > 0)
    {
        this.writer = writer;
        this.directory = directory;
        this.nextId = nextId;
        this.realmNamespace = realmNamespace;
    }

    /// ditto, always `database` (a test's, or none).
    this(WorldDatabase database, GroupDirectory directory, uint nextId, uint realmNamespace = 0)
    {
        this(database is null ? null : () => database, directory, nextId, realmNamespace);
    }

    /// The groups loaded at start-up: one whose leader is gone is disbanded, members who are gone are removed.
    void load(GroupRecord[] records)
    {
        import dmangos.world.cluster.battlegroup : realmPlayerGuid;

        foreach (ref r; records)
        {
            auto group = new Group(this);
            group.id = r.id;
            if (r.leaderName is null)
            {
                warning!"group %s: its leader %s does not exist; disbanded"(r.id, r.leader);
                database.deleteGroup(r.id);
                continue;
            }
            group.type = r.isRaid ? GroupType.raid : GroupType.normal;
            group.leader = realmPlayerGuid(realmNamespace, r.leader);
            group.leaderName = r.leaderName;
            group.mainTank = r.mainTank ? realmPlayerGuid(realmNamespace, r.mainTank) : 0;
            group.mainAssistant = r.mainAssistant ? realmPlayerGuid(realmNamespace, r.mainAssistant) : 0;
            group.lootMethod = r.lootMethod <= LootMethod.max ? cast(LootMethod) r.lootMethod : LootMethod.groupLoot;
            group.looter = r.looter ? realmPlayerGuid(realmNamespace, r.looter) : 0;
            group.lootThreshold = r.lootThreshold;
            group.targetIcons = r.icons;
            group.difficulty = r.difficulty;
            group.raidDifficulty = r.raidDifficulty;
            group.dungeonSlot = r.dungeonSlot;
            group.dungeonFlags = r.dungeonFlags;
            foreach (m; r.members)
            {
                if (m.name is null)
                {
                    warning!"group %s: member %s does not exist; removed"(r.id, m.guid);
                    database.removeGroupMember(m.guid);
                    continue;
                }
                group.slots ~= MemberSlot(realmPlayerGuid(realmNamespace, m.guid), m.name,
                    m.subGroup < maxRaidSubGroups ? m.subGroup : 0, m.assistant, m.dungeonRole, m.dungeonRandom);
            }
            if (group.slots.length < Group.membersMinCount)
            {
                database.deleteGroup(r.id);
                continue;
            }
            byId[group.id] = group;
            foreach (ref slot; group.slots)
                memberOf[slot.guid] = group;
            if (group.id >= nextId)
                nextId = group.id + 1;
        }
        info!"loaded %s groups"(byId.length);
    }

    /// The group the player belongs to, online or not, or null.
    Group of(ulong guid)
    {
        if (auto group = guid in memberOf)
            return *group;
        return battlegroundRaids is null ? null : battlegroundRaids.of(guid);
    }

    /// The group the player is invited to, or null.
    Group invitationOf(ulong guid)
    {
        return invitedTo.get(guid, null);
    }

    package OpenGroupInvite[] openInvitations()
    {
        import std.algorithm.sorting : sort;

        OpenGroupInvite[] result;
        foreach (recipient, group; invitedTo)
            if (group.isCreated || group.leader != recipient)
                result ~= OpenGroupInvite(group.id, group.leader, recipient, group.leaderName, group.invitees[recipient]);
        result.sort!((a, b) => a.recipient < b.recipient);
        return result;
    }

    package void restoreInvitation(const ref OpenGroupInvite invite)
    {
        if (!invite.leader || !invite.recipient || invite.leader == invite.recipient || of(invite.recipient) !is null)
            return;
        auto group = invite.group ? byId.get(invite.group, null) : of(invite.leader);
        if (!invite.group)
        {
            if (group !is null)
            {
                if (!group.isLeader(invite.leader) || group.id !in byId)
                    return;
            }
            else
            {
                group = invitationOf(invite.leader);
                if (group is null)
                {
                    group = newGroup();
                    if (!group.addLeaderInvite(invite.leader, invite.leaderName))
                        return;
                }
                else if (group.isCreated || !group.isLeader(invite.leader))
                    return;
            }
        }
        if (group !is null)
            group.addInvite(invite.recipient, invite.recipientName);
    }

    /// A group that is not created yet, for a first invitation.
    Group newGroup()
    {
        return new Group(this);
    }

    /// Number of groups that exist.
    @property size_t count() const
    {
        return byId.length;
    }

    /// Whether two players are in the same group.
    bool sameGroup(ulong a, ulong b) const
    {
        const first = a in memberOf, second = b in memberOf;
        if (first !is null || second !is null)
            return first !is null && second !is null && *first is *second;
        return battlegroundRaids !is null && battlegroundRaids.sameGroup(a, b);
    }

    // -----------------------------------------------------------------------
    // Mirrors
    // -----------------------------------------------------------------------

    /// A group as other nodes' mirrors get it.
    static GroupState stateOf(const Group g)
    {
        GroupState s;
        s.id = g.id;
        s.groupType = g.type;
        s.leader = g.leader;
        s.leaderName = g.leaderName;
        s.mainTank = g.mainTank;
        s.mainAssistant = g.mainAssistant;
        s.lootMethod = g.lootMethod;
        s.looter = g.looter;
        s.lootThreshold = g.lootThreshold;
        s.difficulty = g.difficulty;
        s.raidDifficulty = g.raidDifficulty;
        s.dungeonSlot = g.dungeonSlot;
        s.dungeonFlags = g.dungeonFlags;
        s.icons = g.targetIcons.dup;
        foreach (ref slot; g.slots)
            s.members ~= GroupMemberState(slot.guid, slot.name, slot.subGroup, slot.assistant, slot.dungeonRole,
                slot.dungeonRandom);
        return s;
    }

    /// Every group, for a node that links.
    GroupState[] states()
    {
        GroupState[] all;
        foreach (g; byId)
            all ~= stateOf(g);
        return all;
    }

    /// Forgets every group: this node mirrors the coordinator's from now on.
    void clear()
    {
        byId = null;
        memberOf = null;
        invitedTo = null;
    }

    /// A complete baseline can supersede a disband a disconnected worker missed.
    void reconcileMirrors(const(uint)[] ids)
    {
        bool[uint] present;
        foreach (id; ids)
            present[id] = true;
        foreach (id; byId.keys)
        {
            auto group = byId[id];
            if (id in present)
            {
                foreach (ref slot; group.slots)
                    if (directory.local(slot.guid) !is null)
                        group.sendUpdateTo(slot.guid);
                continue;
            }
            GroupState gone;
            gone.id = id;
            gone.removed = true;
            mirror(gone);
        }
    }

    /**
     * The mirror of a group of the coordinator's (never saved here): its members here see each other
     * anew, and one that has just joined tells the members who do not see it how it is.
     */
    void mirror(const ref GroupState s)
    {
        import std.algorithm.searching : canFind;

        ulong[] before, after;
        auto group = byId.get(s.id, null);
        if (group !is null)
            foreach (ref slot; group.slots)
            {
                before ~= slot.guid;
                if (memberOf.get(slot.guid, null) is group)
                    memberOf.remove(slot.guid);
            }
        if (s.removed)
            byId.remove(s.id);
        else
        {
            if (group is null)
            {
                group = new Group(this);
                group.id = s.id;
                byId[s.id] = group;
            }
            group.type = s.groupType == GroupType.raid ? GroupType.raid : GroupType.normal;
            group.leader = s.leader;
            group.leaderName = s.leaderName;
            group.mainTank = s.mainTank;
            group.mainAssistant = s.mainAssistant;
            group.lootMethod = s.lootMethod <= LootMethod.max ? cast(LootMethod) s.lootMethod : LootMethod.groupLoot;
            group.looter = s.looter;
            group.lootThreshold = s.lootThreshold;
            group.difficulty = s.difficulty;
            group.raidDifficulty = s.raidDifficulty;
            group.dungeonSlot = s.dungeonSlot;
            group.dungeonFlags = s.dungeonFlags;
            group.targetIcons[] = 0;
            foreach (i, icon; s.icons[0 .. s.icons.length < targetIconCount ? s.icons.length : targetIconCount])
                group.targetIcons[i] = icon;
            group.slots = null;
            foreach (ref m; s.members[0 .. s.members.length < maxRaidSize ? s.members.length : maxRaidSize])
            {
                group.slots ~= MemberSlot(m.guid, m.name, m.subGroup, m.assistant, m.dungeonRole, m.dungeonRandom);
                memberOf[m.guid] = group;
                after ~= m.guid;
            }
        }
        bool[ulong] seen;
        foreach (guid; before ~ after)
        {
            if (guid in seen)
                continue;
            seen[guid] = true;
            if (auto player = directory.local(guid))
            {
                player.groupChanged(); // its leader flag, and who sees its health
                if (guid !in memberOf && group !is null)
                    group.sendEmptyList(guid);
                if (!before.canFind(guid) && after.canFind(guid))
                    group.updatePlayerOutOfRange(player, GroupUpdate.full);
            }
        }
    }

    /// Drops a pending invitation, and the group if nobody is left in it.
    void uninvite(ulong guid)
    {
        auto group = invitationOf(guid);
        if (group is null)
            return;
        group.removeInvite(guid);
        if (group.isCreated)
        {
            if (group.slots.length < Group.membersMinCount)
                group.disband(true);
        }
        else if (group.isLeader(guid) || group.inviteeCount <= 1)
            group.removeAllInvites();
    }
}

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

version (unittest)
{
    import core.time : Duration;
    import std.algorithm.searching : canFind;
    import dmangos.auth.accounts : AccountLevel;
    import dmangos.world.data.database : MemoryWorldDatabase;
    import dmangos.world.core.map : Inhabitant;
    import dmangos.world.objects : UpdateData;
    import dmangos.world.character.player : CharacterData;
    import dmangos.world.character.playercreate : CharacterBuilder, CreationSettings, KnownAbilities;
    import dmangos.world.tests.testdata;

    /// An online player that records what it is sent.
    final class FakePlayer : OnlinePlayer
    {
        bool ignores(ulong) const { return false; }
        @property uint instanceId() const { return 0; }
        PartyPet partyPet() { return PartyPet.init; }
        PlayerState player;
        Opcode[] received;
        const(ubyte)[][] bodies;
        uint groupChanges;

        this(uint guid, string name)
        {
            auto client = testClientData();
            auto world = testWorldData(client);
            CharacterData c;
            c.guid = guid;
            c.name = name;
            c.race = raceHuman;
            c.classId = classWarrior;
            c.level = 1;
            KnownAbilities abilities;
            new CharacterBuilder(world, client, CreationSettings.init, () => 1u).loadAbilities(c.race, c.classId,
                c.level, AccountLevel.player, null, null, abilities);
            player = new PlayerState(c, abilities, world, client, testItemGuids());
        }

        @property const(PlayerState) state() const { return player; }
        void deliver(Opcode opcode, const(ubyte)[] body_) { received ~= opcode; bodies ~= body_.dup; }
        void deliver(const Packet packet) { deliver(packet.opcode, packet.body_); }
        UpdateData appearanceFor(const Inhabitant viewer, uint serverTime) const
        {
            return player.createForOthers(serverTime, groupMate: false);
        }

        uint appearanceKind(const Inhabitant viewer) const
        {
            return 0;
        }
        @property AccountLevel security() const { return AccountLevel.player; }
        bool allowsStaff(string) const { return false; }
        @property bool isStaff() const { return false; }
        @property bool transferring() const { return false; }
        void groupChanged() { ++groupChanges; }
        void update(Duration) {}

        Opcode[] take()
        {
            auto got = received;
            received = null;
            bodies = null;
            return got;
        }
    }

    /// Players by guid; nobody sees anybody.
    final class FakeDirectory : GroupDirectory
    {
        FakePlayer[ulong] players;
        OnlinePlayer local(ulong guid) { return players.get(guid, null); }
        bool deliverTo(ulong guid, Opcode opcode, const(ubyte)[] body_)
        {
            if (auto p = guid in players)
            {
                p.deliver(opcode, body_);
                return true;
            }
            return false;
        }
        ubyte statusOf(ulong guid) { return memberStatus(players.get(guid, null)); }
        bool seeEachOther(ulong a, ulong b) { return false; }
    }
}

/// A brief disconnect keeps leadership. A longer one promotes an online member and saves it.
unittest
{
    auto db = new MemoryWorldDatabase;
    auto directory = new FakeDirectory;
    auto groups = new Groups(db, directory, 10);
    auto leader = new FakePlayer(1, "Anduin");
    auto member = new FakePlayer(2, "Jaina");
    directory.players[1] = leader;
    directory.players[2] = member;
    auto group = groups.newGroup();
    assert(group.addLeaderInvite(1, "Anduin"));
    group.create();
    assert(group.addMember(2, "Jaina"));

    directory.players.remove(1);
    group.updateOfflineLeader(100, 5);
    group.updateOfflineLeader(104, 5);
    assert(group.leader == 1);
    directory.players[1] = leader;
    group.updateOfflineLeader(105, 5);
    directory.players.remove(1);
    group.updateOfflineLeader(106, 5);
    group.updateOfflineLeader(111, 0);
    assert(group.leader == 1);
    group.updateOfflineLeader(112, 5);
    group.updateOfflineLeader(117, 5);
    assert(group.leader == 2 && db.groups[10].leader == 2);
}

/// Inviting, creating, joining, leading, raids, and disbanding, with the rows they write.
unittest
{
    auto db = new MemoryWorldDatabase;
    auto directory = new FakeDirectory;
    auto groups = new Groups(db, directory, 10);
    auto anduin = new FakePlayer(1, "Anduin"), jaina = new FakePlayer(2, "Jaina"), varian = new FakePlayer(3, "Varian");
    foreach (p; [anduin, jaina, varian])
        directory.players[p.player.guid] = p;

    // The first invitation makes a group that is not created yet.
    auto group = groups.newGroup();
    assert(group.addLeaderInvite(1, "Anduin") && group.addInvite(2, "Jaina"));
    assert(!group.isCreated && groups.invitationOf(2) is group && groups.invitationOf(1) is group);
    assert(!group.addInvite(2, "Jaina"), "invited once");

    // Accepting creates it, with the leader first.
    group.removeInvite(2);
    group.create();
    assert(group.addMember(2, "Jaina"));
    assert(group.id == 10 && groups.of(1) is group && groups.of(2) is group && groups.invitationOf(1) is null);
    assert(db.groups[10].members.length == 2 && db.groups[10].leader == 1);
    // Both get the list; Anduin, who does not see Jaina, gets her stats (the client asks for the others').
    assert(anduin.received.canFind(Opcode.SMSG_GROUP_LIST) && jaina.received.canFind(Opcode.SMSG_GROUP_LIST));
    assert(anduin.received.canFind(Opcode.SMSG_PARTY_MEMBER_STATS)
        && !jaina.received.canFind(Opcode.SMSG_PARTY_MEMBER_STATS));
    assert(groups.sameGroup(1, 2) && !groups.sameGroup(1, 3));

    // Anduin's list shows Jaina, online, and Anduin as leader, with the loot settings.
    anduin.take();
    group.sendUpdateTo(1);
    const list = anduin.bodies[0];
    assert(list[0] == GroupType.normal && list[2 .. 6] == [1, 0, 0, 0]);
    assert(list[6 .. 12] == "Jaina\0" && list[20] == MemberStatus.online);
    assert(list[22] == 1 && list[30] == LootMethod.groupLoot);

    // The loot settings: a threshold of uncommon to epic, a master looter among the members; else unchanged.
    group.setLoot(LootMethod.masterLoot, 2, 3);
    assert(group.lootMethod == LootMethod.masterLoot && group.looter == 2 && group.lootThreshold == 3);
    group.setLoot(LootMethod.groupLoot, 0, 1);
    group.setLoot(LootMethod.groupLoot, 0, 5);
    group.setLoot(LootMethod.masterLoot, 99, 2);
    assert(group.lootMethod == LootMethod.masterLoot && group.looter == 2 && group.lootThreshold == 3,
        "common, legendary, a stranger: refused");
    group.setLoot(LootMethod.groupLoot, 0, 2);

    // A new leader; then a raid with an assistant in sub-group 3.
    group.changeLeader(2);
    assert(group.isLeader(2) && db.groups[10].leader == 2);
    group.addMember(3, "Varian");
    group.convertToRaid();
    assert(group.isRaid && db.groups[10].isRaid);
    group.setAssistant(3, state: true);
    group.changeSubGroup(3, 3);
    assert(group.isAssistant(3) && group.subGroupOf(3) == 3 && db.groups[10].members[2].subGroup == 3);
    // Varian the main tank, Jaina the main assist (saved); a stranger is not; clearing another's does nothing.
    group.setAssignment(0, 3, apply: true);
    group.setAssignment(1, 2, apply: true);
    group.setAssignment(1, 99, apply: true);
    group.setAssignment(0, 2, apply: false);
    assert(group.mainTank == 3 && group.mainAssistant == 2 && db.groups[10].mainTank == 3);

    // Kicking Varian; then Anduin leaves and two are too few: the group is disbanded.
    varian.take();
    assert(group.removeMember(3, RemoveMethod.kick) == 2);
    assert(varian.take() == [Opcode.SMSG_GROUP_UNINVITE, Opcode.SMSG_GROUP_LIST] && groups.of(3) is null);
    assert(group.mainTank == 0 && group.mainAssistant == 2, "gone with him");
    assert(group.removeMember(1, RemoveMethod.leave) == 0);
    assert(groups.of(1) is null && groups.of(2) is null && 10 !in db.groups && groups.count == 0);
}

/// Loading: offline members keep their places; broken groups are removed.
unittest
{
    auto db = new MemoryWorldDatabase;
    db.groups[5] = GroupRecord(5, 1, 0, 0, LootMethod.freeForAll, 1, 2, (ulong[8]).init, false, "Anduin",
        [GroupMemberRecord(1, "Anduin", false, 0), GroupMemberRecord(2, "Jaina", false, 0)]);
    db.groups[6] = GroupRecord(6, 3, 0, 0, 0, 0, 0, (ulong[8]).init, false, "Varian",
        [GroupMemberRecord(3, "Varian", false, 0), GroupMemberRecord(4, null, false, 0)]);
    auto groups = new Groups(db, new FakeDirectory, 1);
    groups.load(db.loadGroups());
    assert(groups.count == 1 && groups.of(makeGuid(HighGuid.player, 2)).id == 5 && 6 !in db.groups);
    assert(groups.nextId == 6);
}

/// Member stats: the packed guid, the mask, and the fields it names.
unittest
{
    auto p = new FakePlayer(7, "Anduin");
    import dmangos.clientversion : isWotlk;
    import dmangos.protocol.group : partyMemberStats, partyMemberStatsFull;

    const stats = partyMemberStats(p.player, GroupUpdate.status | GroupUpdate.currentHealth | GroupUpdate.powerType,
        MemberStatus.online).body_;
    // guid 7 packed (2 bytes), the mask with the power fields added, status, health, power type, current, max
    assert(stats[0 .. 2] == [1, 7] && stats[2 .. 6] == [0x3B, 0, 0, 0]);
    enum powerOffset = isWotlk ? 12 : isTbc ? 10 : 9;
    assert(stats.length == powerOffset + 5 && stats[6] == MemberStatus.online && stats[powerOffset] == Power.rage);
    const offline = partyMemberStatsFull(7, null, 0).body_;
    static if (isWotlk)
        assert(offline == [0, 1, 7, 1, 0, 0, 0, 0, 0]);
    else static if (isTbc)
        assert(offline == [1, 7, 1, 0, 0, 0, 0, 0]);
    else
        assert(offline == [1, 7, 1, 0, 0, 0, 0]);
    assert(partyMemberStatsFull(7, p.player, MemberStatus.online).body_.length == (isWotlk ? 47 : isTbc ? 42 : 35));

    void show(uint slot, uint spell)
    {
        static if (isWotlk)
        {
            import dmangos.world.objects.shownauras : ShownAura;

            p.player.values.showAura(slot, spell ? ShownAura(spell, 1) : ShownAura.init);
        }
        else
            p.player.values.set!UNIT_FIELD_AURA(slot, spell);
    }
    show(1, 1243);
    show(33, 164);
    const auraMask = GroupUpdate.auras | GroupUpdate.negativeAuras;
    const auras = partyMemberStats(p.player, auraMask, MemberStatus.online, (1UL << 1) | (1UL << 33)).body_;
    show(33, 0);
    const cleared = partyMemberStats(p.player, isTbc ? GroupUpdate.auras : GroupUpdate.negativeAuras,
        MemberStatus.online, 1UL << 33).body_;
    static if (isWotlk)
    {
        assert(auras[6 .. $] == [2, 0, 0, 0, 2, 0, 0, 0, 219, 4, 0, 0, 1, 164, 0, 0, 0, 1]);
        assert(cleared[6 .. $] == [0, 0, 0, 0, 2, 0, 0, 0, 0, 0, 0, 0, 0]);
    }
    else static if (isTbc)
    {
        assert(auras[6 .. $] == [2, 0, 0, 0, 2, 0, 0, 0, 219, 4, 1, 164, 0, 1]);
        assert(cleared[6 .. $] == [0, 0, 0, 0, 2, 0, 0, 0, 0, 0, 1]);
    }
    else
    {
        assert(auras[6 .. $] == [2, 0, 0, 0, 219, 4, 2, 0, 164, 0]);
        assert(cleared[6 .. $] == [2, 0, 0, 0]);
    }
}

/// The groups write through the world's database as it is at each write: cluster fencing replaces it after the
/// groups are made, and a write must go through the replacement (the audit of 2026-12-06).
unittest
{
    auto before = new MemoryWorldDatabase, after = new MemoryWorldDatabase;
    WorldDatabase current = before;
    auto directory = new FakeDirectory;
    auto groups = new Groups(() => current, directory, 10);
    foreach (p; [new FakePlayer(1, "Anduin"), new FakePlayer(2, "Jaina"), new FakePlayer(3, "Varian")])
        directory.players[p.player.guid] = p;
    auto group = groups.newGroup();
    assert(group.addLeaderInvite(1, "Anduin") && group.addInvite(2, "Jaina"));
    group.removeInvite(2);
    group.create();
    assert(group.addMember(2, "Jaina") && 10 in before.groups);
    after.groups[10] = before.groups[10]; // (the same storage, behind the fenced writer installed now)
    after.groups[10].members = after.groups[10].members.dup;
    current = after;
    assert(group.addInvite(3, "Varian"));
    group.removeInvite(3);
    assert(group.addMember(3, "Varian"));
    assert(before.groups[10].members.length == 2, "nothing more through the database it was made with");
    assert(after.groups[10].members.length == 3, "through the one there now");
}
