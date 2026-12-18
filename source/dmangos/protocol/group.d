/**
 * The world packets of the 1.12 client for groups (docs/PROTOCOL.md). Moved as they were from
 * `dmangos.world.session.packets`, which imports them publicly while the game modules still name them there.
 */
module dmangos.protocol.group;

import dmangos.bytes;
import dmangos.protocol.packet : ServerPacket;
import std.typecons : Nullable;
import dmangos.serialization;
import dmangos.protocol.opcodes;
import dmangos.protocol.packet : Packet;
import dmangos.protocol.updatefields;
import dmangos.clientversion : isTbc, isWotlk;
import std.traits : Select, Unqual;

/// `SMSG_MEETINGSTONE_SETQUEUE`'s status.
enum QueueStatus : ubyte
{
    leftQueue = 0,
    joinedQueue = 1,
    memberLeftQueue = 2,          /// a party member left: the party waits on without it
    removedFromParty = 3,         /// removed from the party: back in the queue alone
    lookingForNewParty = 4,
    none = 5,                     /// not in the queue (the stone's window shows nothing)
}

/// `SMSG_MEETINGSTONE_JOINFAILED`'s reason.
enum JoinFailure : ubyte
{
    notPartyLeader = 1,
    partyFull = 2,
    raid = 3,
}

enum uint targetIconCount = 8; /// target icons a group can place

/// A party or a raid.
enum GroupType : ubyte
{
    normal = 0,
    raid = 1,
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

// ---------------------------------------------------------------------------
// Groups
// ---------------------------------------------------------------------------

/// `PartyOperation`
enum PartyOperation : uint
{
    PARTY_OP_INVITE = 0,
    PARTY_OP_LEAVE = 2,
}

/// `PartyResult`
enum PartyResult : uint
{
    ERR_PARTY_RESULT_OK = 0,
    ERR_BAD_PLAYER_NAME_S = 1,
    ERR_TARGET_NOT_IN_GROUP_S = 2,
    // (2.4.3 put ERR_TARGET_NOT_IN_INSTANCE_S at 3: CMaNGOS-tbc `WorldSession.h`)
    ERR_GROUP_FULL = isTbc ? 4 : 3,
    ERR_ALREADY_IN_GROUP_S = isTbc ? 5 : 4,
    ERR_NOT_IN_GROUP = isTbc ? 6 : 5,
    ERR_NOT_LEADER = isTbc ? 7 : 6,
    ERR_PLAYER_WRONG_FACTION = isTbc ? 8 : 7,
    ERR_IGNORING_YOU_S = isTbc ? 9 : 8,
}

/// `SMSG_PARTY_COMMAND_RESULT`
struct ServerPartyCommandResult
{
    mixin ServerPacket!(Opcode.SMSG_PARTY_COMMAND_RESULT);
    PartyOperation operation;
    @CString string member;
    PartyResult result;
    static if (isWotlk)
        uint cooldown; /// a dungeon finder's
}

/// `CMSG_GROUP_INVITE`, `CMSG_GROUP_UNINVITE`
struct ClientGroupName
{
    @CString string name;
}

/// `SMSG_GROUP_INVITE`: the invitation dialog.
struct ServerGroupInvite
{
    mixin ServerPacket!(Opcode.SMSG_GROUP_INVITE);
    static if (isWotlk) // (the client's `Packet_SMSG_GROUP_INVITE`)
        ubyte canAccept = 1;
    @CString string inviter;
    static if (isWotlk)
    {
        uint dungeonType;
        ubyte dungeons; /// how many follow
        uint unused;
    }
}

/// `SMSG_GROUP_DECLINE`: told to the leader.
struct ServerGroupDecline
{
    mixin ServerPacket!(Opcode.SMSG_GROUP_DECLINE);
    @CString string name;
}

/// `CMSG_LOOT_METHOD`
struct ClientLootMethod
{
    uint method;
    ulong master;
    uint threshold;
}

/// `CMSG_GROUP_CHANGE_SUB_GROUP`
struct ClientGroupChangeSubGroup
{
    @CString string name;
    ubyte subGroup;
}

/// `CMSG_GROUP_SWAP_SUB_GROUP`
struct ClientGroupSwapSubGroup
{
    @CString string first;
    @CString string second;
}

/// `CMSG_GROUP_ASSISTANT_LEADER`
struct ClientGroupAssistantLeader
{
    ulong guid;
    ubyte flag;
}

/// 2.4.3's `MSG_PARTY_ASSIGNMENT` from the client: the main tank (0) or main assist (1), set or cleared, on a member.
struct ClientPartyAssignment
{
    ubyte assignment;
    ubyte apply;
    ulong guid;
}

/// `MSG_MINIMAP_PING` from the client.
struct ClientMinimapPing
{
    float x = 0;
    float y = 0;
}

/// `MSG_MINIMAP_PING` to the group.
struct ServerMinimapPing
{
    mixin ServerPacket!(Opcode.MSG_MINIMAP_PING);
    ulong guid;
    float x = 0;
    float y = 0;
}

/// `MSG_RANDOM_ROLL` from the client.
struct ClientRandomRoll
{
    uint minimum;
    uint maximum;
}

/// `MSG_RANDOM_ROLL`: the result, to the roller's group.
struct ServerRandomRoll
{
    mixin ServerPacket!(Opcode.MSG_RANDOM_ROLL);
    uint minimum;
    uint maximum;
    uint roll;
    ulong guid;
}

// 3.3.5a's health (and a pet's) is four bytes (decomp `Packet_HandlePartyMemberStats`), 1.12's and 2.4.3's two.
private alias HealthWord = Select!(isWotlk, uint, ushort);
// 2.4.3: the status is two bytes, an aura mask eight (with a flags byte after each aura's id).
static if (isTbc)
{
    private alias StatusWord = ushort;
    private alias AuraMask = ulong;
}
else
{
    private alias StatusWord = ubyte;
    private alias AuraMask = uint;
}

/// Party frames show the unit's aura fields. 3.3.5a shows its first 64 auras (`CGPartyMemberState.m_auras`).
enum size_t partyAuraSlots = isWotlk ? 64 : maxAuras;

/// One of those: its spell and flags; empty: spell 0.
struct PartyAura
{
    uint spell;
    ubyte flags;
}

/**
 * What a party frame shows of a member's pet: its guid, name and fields (`values`, as `dmangos.world.objects`'
 * `UpdateValues`: its health, power, model and auras); none: `values` null.
 */
struct PartyPet(Values)
{
    ulong guid;
    string name;
    const(Values)* values;
}

/// The auras a unit (its `values`) shows in those slots.
PartyAura[partyAuraSlots] partyAuras(Values)(const ref Values values)
{
    PartyAura[partyAuraSlots] auras;
    foreach (i, ref a; auras)
    {
        static if (isWotlk)
        {
            const shown = values.shownAuras[i];
            a = PartyAura(shown.spell, shown.flags);
        }
        else
            a = PartyAura(values.auraSpell(i), 1); // (the flags byte OregonCore sends)
    }
    return auras;
}

// 1.12 sends separate masks and spell IDs for buffs and debuffs (CMaNGOS Classic's GroupHandler).
// Later clients send a single mask, with a spell ID and flags for every slot.
private void putPartyAuras(Values)(ref ByteWriter w, const ref Values values, ulong slots)
{
    static if (isTbc)
    {
        w.put(slots);
        const auras = partyAuras(values);
        foreach (i, a; auras)
            if (slots & (1UL << i))
            {
                w.put(cast(Select!(isWotlk, uint, ushort)) a.spell);
                w.put(a.flags);
            }
    }
    else
    {
        w.put(cast(AuraMask) slots);
        foreach (i; 0 .. maxPositiveAuras)
            if (slots & (1UL << i))
                w.put(cast(ushort) values.auraSpell(i));
    }
}

private void putPartyDebuffs(Values)(ref ByteWriter w, const ref Values values, ulong slots)
{
    static if (!isTbc)
    {
        w.put(cast(ushort)(slots >> maxPositiveAuras));
        foreach (i; maxPositiveAuras .. maxAuras)
            if (slots & (1UL << i))
                w.put(cast(ushort) values.auraSpell(i));
    }
}

/// The slots of `auras` that hold one (a full update's).
ulong partyAuraSlotsHeld(const PartyAura[partyAuraSlots] auras)
{
    ulong held;
    foreach (i, a; auras)
        if (a.spell)
            held |= 1UL << i;
    return held;
}

/**
 * `SMSG_PARTY_MEMBER_STATS` for the fields in `mask`; of the auras, the slots in `auraSlots` (as they are now: an
 * emptied one with spell 0); of its `pet`'s, those in `petAuraSlots`. With every field, every aura held. `player`: a
 * `dmangos.world.character.player.PlayerState`; `pet`: a `PartyPet` of its fields' type.
 */
Packet partyMemberStats(Player, Pet = PartyPet!(Unqual!(typeof(Player.init.values))))(const Player player, uint mask,
    ubyte status, ulong auraSlots = 0, Pet pet = Pet.init, ulong petAuraSlots = 0)
{
    if (mask & GroupUpdate.powerType)
        mask |= GroupUpdate.currentPower | GroupUpdate.maxPower;
    if (mask & GroupUpdate.petPowerType)
        mask |= GroupUpdate.petCurrentPower | GroupUpdate.petMaxPower;

    ByteWriter w;
    w.putPackedGuid(player.guid);
    w.put(mask);
    const power = player.powerType;
    if (mask & GroupUpdate.status)
        w.put(cast(StatusWord) status);
    if (mask & GroupUpdate.currentHealth)
        w.put(cast(HealthWord) player.values.health);
    if (mask & GroupUpdate.maxHealth)
        w.put(cast(HealthWord) player.values.maxHealth);
    if (mask & GroupUpdate.powerType)
        w.put(cast(ubyte) power);
    if (mask & GroupUpdate.currentPower)
        w.put(cast(ushort) player.values.power(power));
    if (mask & GroupUpdate.maxPower)
        w.put(cast(ushort) player.values.maxPower(power));
    if (mask & GroupUpdate.level)
        w.put(cast(ushort) player.values.level);
    if (mask & GroupUpdate.zone)
        w.put(cast(ushort) player.data.zone);
    if (mask & GroupUpdate.position)
    {
        w.put(cast(short) player.position.x);
        w.put(cast(short) player.position.y);
    }
    const full = (mask & GroupUpdate.full) == GroupUpdate.full;
    if (full)
        auraSlots = partyAuraSlotsHeld(partyAuras(player.values));
    if (mask & GroupUpdate.auras)
        putPartyAuras(w, player.values, auraSlots);
    if (mask & GroupUpdate.negativeAuras)
        putPartyDebuffs(w, player.values, auraSlots);
    putPartyPet(w, mask, pet, full && pet.values !is null ? partyAuraSlotsHeld(partyAuras(*pet.values)) : petAuraSlots);
    return Packet(Opcode.SMSG_PARTY_MEMBER_STATS, w.data.dup);
}

// The pet's parts that `mask` names (its guid, name, model, health, power and auras, the slots in
// `auraSlots`; OregonCore and TrinityCore 3.3.5 `BuildPartyMemberStatsChangedPacket`). No pet: a guid of 0, an empty
// name, zeros and no auras.
private void putPartyPet(Pet)(ref ByteWriter w, uint mask, Pet pet, ulong auraSlots)
{
    const has = pet.values !is null;
    const power = has ? pet.values.powerType : 0;
    if (mask & GroupUpdate.petGuid)
        w.put(has ? pet.guid : 0UL);
    if (mask & GroupUpdate.petName)
        w.putCString(has ? pet.name : "");
    if (mask & GroupUpdate.petModel)
        w.put(cast(ushort)(has ? pet.values.displayId : 0));
    if (mask & GroupUpdate.petCurrentHealth)
        w.put(cast(HealthWord)(has ? pet.values.health : 0));
    if (mask & GroupUpdate.petMaxHealth)
        w.put(cast(HealthWord)(has ? pet.values.maxHealth : 0));
    if (mask & GroupUpdate.petPowerType)
        w.put(cast(ubyte) power);
    if (mask & GroupUpdate.petCurrentPower)
        w.put(cast(ushort)(has ? pet.values.power(power) : 0));
    if (mask & GroupUpdate.petMaxPower)
        w.put(cast(ushort)(has ? pet.values.maxPower(power) : 0));
    if (mask & GroupUpdate.petAuras)
    {
        if (has)
            putPartyAuras(w, *pet.values, auraSlots);
        else
            w.put(AuraMask(0));
    }
    if (mask & GroupUpdate.petNegativeAuras)
    {
        if (has)
            putPartyDebuffs(w, *pet.values, auraSlots);
        else
            w.put(ushort(0));
    }
}

/**
 * `SMSG_PARTY_MEMBER_STATS_FULL`: the answer to a request for a member's stats.
 * `player` is null for a member who is offline.
 */
Packet partyMemberStatsFull(Player, Pet = PartyPet!(Unqual!(typeof(Player.init.values))))(ulong guid, const Player player,
    ubyte status, Pet pet = Pet.init)
{
    ByteWriter w;
    static if (isWotlk)
        w.put(ubyte(0)); // 3.3.5a: whether it is for the arena frames (the client's `Packet_HandlePartyMemberStats`)
    w.putPackedGuid(guid);
    if (player is null)
    {
        w.put(uint(GroupUpdate.status));
        w.put(StatusWord(MemberStatus.offline));
        return Packet(Opcode.SMSG_PARTY_MEMBER_STATS_FULL, w.data.dup);
    }
    const power = player.powerType;
    // Without a pet, 2.4.3 names the empty pet name and aura mask it ends with
    // (CMaNGOS-tbc `BuildPartyMemberStatsChangedPacket`)
    const withPet = pet.values !is null;
    w.put(uint(withPet ? GroupUpdate.full
        : GroupUpdate.full & ~GroupUpdate.pet | (isTbc ? GroupUpdate.petName | GroupUpdate.petAuras : 0)));
    w.put(cast(StatusWord) status);
    w.put(cast(HealthWord) player.values.health);
    w.put(cast(HealthWord) player.values.maxHealth);
    w.put(cast(ubyte) power);
    w.put(cast(ushort) player.values.power(power));
    w.put(cast(ushort) player.values.maxPower(power));
    w.put(cast(ushort) player.values.level);
    w.put(cast(ushort) player.data.zone);
    w.put(cast(short) player.position.x);
    w.put(cast(short) player.position.y);
    const slots = partyAuraSlotsHeld(partyAuras(player.values));
    putPartyAuras(w, player.values, slots);
    static if (!isTbc)
        putPartyDebuffs(w, player.values, slots);
    if (withPet)
        putPartyPet(w, GroupUpdate.pet, pet, partyAuraSlotsHeld(partyAuras(*pet.values)));
    else
    {
        w.put(ubyte(0));  // a member without a pet ends with an empty pet name and aura mask
        w.put(AuraMask(0));
    }
    return Packet(Opcode.SMSG_PARTY_MEMBER_STATS_FULL, w.data.dup);
}

/// `CMSG_GROUP_UNINVITE_GUID` (3.3.5a's): the member, and why (a Dungeon Finder group's vote's reason;
/// `CGPlayer_C::Uninvite`, baaronz/decomp).
struct ClientUninviteGuid
{
    ulong guid;
    @CString string reason;
}

/// A member as `groupList` shows it.
struct GroupListMember
{
    string name;
    ulong guid;
    ubyte status, flags;
    ubyte roles; /// 2.4.3: 0x02 the main tank, 0x04 the main assist (`MSG_PARTY_ASSIGNMENT`)
    ubyte dungeonRole; /// 3.3.5a: the Dungeon Finder role it took
}

/// What `groupList` tells a member of its group.
struct GroupListView
{
    ubyte type, ownFlags;
    const(GroupListMember)[] others;
    ulong leader;
    bool withLoot; /// more than one member: the loot rules follow
    ubyte lootMethod;
    ulong looter;
    ubyte lootThreshold;
    ubyte difficulty; /// 2.4.3's dungeon difficulty
    ubyte ownRoles;   /// as `GroupListMember.roles`
    ubyte raidDifficulty; /// 3.3.5a's: 0 ten players, 1 twenty-five
    uint dungeonSlot;     /// 3.3.5a: the dungeon the Dungeon Finder made the group for (0: none)
    ubyte dungeonFlags;   /// ... and how that stands (0x2: done; the client then offers no new members)
    ubyte ownDungeonRole; /// as `GroupListMember.dungeonRole`
}

/**
 * 3.3.5a's group list update number: the client drops a list of the same group whose number is not above the last
 * it took within a minute (`Packet_SMSG_GROUP_LIST`, baaronz/decomp). Rising with the clock (16 a second) and with
 * each list, so a list from this node after a restart, or from another node, is not dropped as old.
 */
private uint nextGroupListSequence() @safe
{
    import std.datetime.systime : Clock;

    static uint last;
    const clock = cast(uint)((Clock.currTime.toUnixTime - 1_700_000_000) * 16);
    last = last + 1 > clock ? last + 1 : clock;
    return last;
}

/// `SMSG_GROUP_LIST`: the group as one member sees it (everyone but itself).
Packet groupList(const ref GroupListView v)
{
    static if (isWotlk)
        return wotlkGroupList(v);
    else
        return classicGroupList(v);
}

/**
 * 3.3.5a's: the group's kind as flags (0x2 a raid; 0x8 the Dungeon Finder's, with 0x4 its restrictions), the player's
 * sub-group, its flags (0x1 the assistant), its Dungeon Finder role, for the Dungeon Finder's group the dungeon's
 * state and slot, the group's guid and update number, then each member as 2.4.3's with its role, the leader, and the
 * loot rules with the dungeon and raid difficulties (`Packet_SMSG_GROUP_LIST`, baaronz/decomp: the client keeps the
 * slot for `IsPartyLFG` and `IsInLFGDungeon`, 0x4 for `HasLFGRestrictions`; TrinityCore 3.3.5
 * `Group::SendUpdateToPlayer`).
 */
private Packet wotlkGroupList(const ref GroupListView v)
{
    enum ubyte raidFlag = 0x02, restrictedFlag = 0x04, dungeonFinderFlag = 0x08;
    ByteWriter w;
    w.put(cast(ubyte)((v.type == 1 ? raidFlag : 0) | (v.dungeonSlot ? restrictedFlag | dungeonFinderFlag : 0)));
    w.put(cast(ubyte)(v.ownFlags & 0x7F));
    w.put(cast(ubyte)((v.ownFlags & 0x80 ? 1 : 0) | v.ownRoles));
    w.put(v.ownDungeonRole);
    if (v.dungeonSlot)
    {
        w.put(v.dungeonFlags);
        w.put(v.dungeonSlot);
    }
    w.put(0x1F50_0000_0000_0000UL | (v.leader & 0xFFFF_FFFF)); // HIGHGUID_GROUP's, by its leader
    w.put(nextGroupListSequence());
    w.put(cast(uint) v.others.length);
    foreach (ref m; v.others)
    {
        w.putCString(m.name);
        w.put(m.guid);
        w.put(m.status);
        w.put(cast(ubyte)(m.flags & 0x7F));
        w.put(cast(ubyte)((m.flags & 0x80 ? 1 : 0) | m.roles));
        w.put(m.dungeonRole);
    }
    w.put(v.leader);
    if (v.withLoot)
    {
        w.put(v.lootMethod);
        w.put(v.looter);
        w.put(v.lootThreshold);
        w.put(v.difficulty); // the dungeon difficulty
        w.put(v.raidDifficulty);
        w.put(ubyte(0));     // not dynamic
    }
    return Packet(Opcode.SMSG_GROUP_LIST, w.data);
}

private Packet classicGroupList(const ref GroupListView v)
{
    ByteWriter w;
    w.put(v.type);
    // 2.4.3 splits a member's flags (sub-group | 0x80 the assistant) into its sub-group and flags (0x01 the
    // assistant), says whether it is a battleground's group, and names the group (CMaNGOS-tbc `Group::SendUpdateTo`).
    static if (isTbc)
    {
        w.put(ubyte(0));                     // not a battleground's
        w.put(cast(ubyte)(v.ownFlags & 0x7F));
        w.put(cast(ubyte)((v.ownFlags & 0x80 ? 1 : 0) | v.ownRoles));
        w.put(0x1F50_0000_0000_0000UL | (v.leader & 0xFFFF_FFFF)); // HIGHGUID_GROUP's, by its leader
    }
    else
        w.put(v.ownFlags);
    w.put(cast(uint) v.others.length);
    foreach (ref m; v.others)
    {
        w.putCString(m.name);
        w.put(m.guid);
        w.put(m.status);
        static if (isTbc)
        {
            w.put(cast(ubyte)(m.flags & 0x7F));
            w.put(cast(ubyte)((m.flags & 0x80 ? 1 : 0) | m.roles));
        }
        else
            w.put(m.flags);
    }
    w.put(v.leader);
    if (v.withLoot)
    {
        w.put(v.lootMethod);
        w.put(v.looter);
        w.put(v.lootThreshold);
        static if (isTbc)
            w.put(v.difficulty); // the dungeon difficulty
    }
    return Packet(Opcode.SMSG_GROUP_LIST, w.data);
}

/// `SMSG_GROUP_LIST` of no group: the client's group frame empties.
Packet emptyGroupList()
{
    static if (isWotlk)
    {
        // 3.3.5a's: a kind of 0x10, no sub-group, flags or roles, no group, an update number, no members, no leader
        // (TrinityCore 3.3.5 `Group::RemoveMember`)
        ByteWriter w;
        w.put(uint(0x10));
        w.put(ulong(0));
        w.put(nextGroupListSequence());
        w.put(uint(0));
        w.put(ulong(0));
        return Packet(Opcode.SMSG_GROUP_LIST, w.data);
    }
    else
    {
        static immutable ubyte[24] empty = 0;
        return Packet(Opcode.SMSG_GROUP_LIST, empty[]);
    }
}

/// `SMSG_GROUP_SET_LEADER`: `name` leads now.
Packet groupSetLeader(string name)
{
    ByteWriter w;
    w.putCString(name);
    return Packet(Opcode.SMSG_GROUP_SET_LEADER, w.data);
}

/// `SMSG_GROUP_UNINVITE`: this player was removed; `SMSG_GROUP_DESTROYED`: the group is no more.
Packet groupUninvite()
{
    return Packet(Opcode.SMSG_GROUP_UNINVITE, null);
}

/// ditto
Packet groupDestroyed()
{
    return Packet(Opcode.SMSG_GROUP_DESTROYED, null);
}

/// `MSG_RAID_TARGET_UPDATE`: target icon `icon` is on `target` now (0: removed).
Packet raidTargetUpdate(ubyte icon, ulong target, ulong setter = 0)
{
    ByteWriter w;
    w.put(ubyte(0)); // one change
    static if (isWotlk)
        w.put(setter); // 3.3.5a: who set it; without it the client reads past the end and hangs in its loop
                       // (`Packet_MSG_RAID_TARGET_UPDATE`, baaronz/decomp)
    w.put(icon);
    w.put(target);
    return Packet(Opcode.MSG_RAID_TARGET_UPDATE, w.data);
}

/// `MSG_RAID_TARGET_UPDATE`: every icon placed.
Packet raidTargetList(const ulong[targetIconCount] icons)
{
    ByteWriter w;
    w.put(ubyte(1)); // the whole list
    foreach (ubyte i, target; icons)
        if (target)
        {
            w.put(i);
            w.put(target);
        }
    return Packet(Opcode.MSG_RAID_TARGET_UPDATE, w.data);
}

/// `MSG_RAID_READY_CHECK`: the leader asks; and a member's answer (`state`), to the leader.
Packet raidReadyCheck(ulong asker = 0)
{
    // 2.4.3 names who asks (CMaNGOS-tbc `HandleRaidReadyCheckOpcode`)
    static if (isTbc)
    {
        ByteWriter w;
        w.put(asker);
        return Packet(Opcode.MSG_RAID_READY_CHECK, w.data);
    }
    else
        return Packet(Opcode.MSG_RAID_READY_CHECK, null);
}

/// ditto: a member's answer (2.4.3's `MSG_RAID_READY_CHECK_CONFIRM`, to the whole group)
Packet raidReadyCheckAnswer(ulong member, ubyte state)
{
    ByteWriter w;
    w.put(member);
    w.put(state);
    return Packet(isTbc ? Opcode.MSG_RAID_READY_CHECK_CONFIRM : Opcode.MSG_RAID_READY_CHECK, w.data);
}

/// ditto: 2.4.3's leader's client ends the check, and the group is told
Packet raidReadyCheckFinished()
{
    return Packet(Opcode.MSG_RAID_READY_CHECK_FINISHED, null);
}

/// `SMSG_MEETINGSTONE_IN_PROGRESS`: the stone still looks for members; `SMSG_MEETINGSTONE_COMPLETE`: the party is
/// whole.
Packet meetingStoneInProgress()
{
    return Packet(Opcode.SMSG_MEETINGSTONE_IN_PROGRESS, null);
}

/// ditto
Packet meetingStoneComplete()
{
    return Packet(Opcode.SMSG_MEETINGSTONE_COMPLETE, null);
}

/// `SMSG_MEETINGSTONE_SETQUEUE`: the stone's window: the area waited for (0: none) and how it stands.
struct ServerMeetingStoneSetQueue
{
    mixin ServerPacket!(Opcode.SMSG_MEETINGSTONE_SETQUEUE);
    uint area;
    QueueStatus status;
}

/// `SMSG_MEETINGSTONE_JOINFAILED`
struct ServerMeetingStoneJoinFailed
{
    mixin ServerPacket!(Opcode.SMSG_MEETINGSTONE_JOINFAILED);
    JoinFailure reason;
}

/// `SMSG_MEETINGSTONE_MEMBER_ADDED`: a player joined the party through the stone.
struct ServerMeetingStoneMemberAdded
{
    mixin ServerPacket!(Opcode.SMSG_MEETINGSTONE_MEMBER_ADDED);
    ulong player;
}

/// `MSG_RAID_TARGET_UPDATE`: an icon put on `target`; icon 0xFF asks for the list, with no target.
struct ClientRaidTargetUpdate
{
    ubyte icon;
    @Optional ulong target;
}

/// `MSG_RAID_READY_CHECK`: empty, the leader starts one; else a member's answer.
struct ClientRaidReadyCheck
{
    @Optional Nullable!ubyte state;
}
