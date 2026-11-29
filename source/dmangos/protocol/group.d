/**
 * The world packets of the 1.12 client for groups (docs/PROTOCOL.md). Moved as they were from
 * `dmangos.world.packets`, which imports them publicly while the game modules still name them there.
 */
module dmangos.protocol.group;

import std.bitmanip : nativeToBigEndian, nativeToLittleEndian;
import std.exception : enforce;

import dmangos.bytes;
import dmangos.protocol.packet : ServerPacket;
import dmangos.serialization;
import dmangos.world.crypt : HeaderCrypt, serverHeaderLength;
import dmangos.world.opcodes;
import dmangos.world.packets; // the other groups' types, while they move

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
    ERR_GROUP_FULL = 3,
    ERR_ALREADY_IN_GROUP_S = 4,
    ERR_NOT_IN_GROUP = 5,
    ERR_NOT_LEADER = 6,
    ERR_PLAYER_WRONG_FACTION = 7,
    ERR_IGNORING_YOU_S = 8,
}

/// `SMSG_PARTY_COMMAND_RESULT`
struct ServerPartyCommandResult
{
    mixin ServerPacket!(Opcode.SMSG_PARTY_COMMAND_RESULT);
    PartyOperation operation;
    @CString string member;
    PartyResult result;
}

/// `CMSG_GROUP_INVITE`, `CMSG_GROUP_UNINVITE`
struct ClientGroupName
{
    @CString string name;
}

/// A packet that only carries a guid: `CMSG_GROUP_UNINVITE_GUID`, `CMSG_GROUP_SET_LEADER`,
/// `CMSG_REQUEST_PARTY_MEMBER_STATS`.
struct ClientGuid
{
    ulong guid;
}

/// `SMSG_GROUP_INVITE`: the invitation dialog.
struct ServerGroupInvite
{
    mixin ServerPacket!(Opcode.SMSG_GROUP_INVITE);
    @CString string inviter;
}

/// `SMSG_GROUP_DECLINE`: told to the leader.
struct ServerGroupDecline
{
    mixin ServerPacket!(Opcode.SMSG_GROUP_DECLINE);
    @CString string name;
}

/// `SMSG_GROUP_UNINVITE`: "You have been removed from the group."
struct ServerGroupUninvite
{
    mixin ServerPacket!(Opcode.SMSG_GROUP_UNINVITE);
}

/// `SMSG_GROUP_SET_LEADER`
struct ServerGroupSetLeader
{
    mixin ServerPacket!(Opcode.SMSG_GROUP_SET_LEADER);
    @CString string name;
}

/// `SMSG_GROUP_DESTROYED`
struct ServerGroupDestroyed
{
    mixin ServerPacket!(Opcode.SMSG_GROUP_DESTROYED);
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

/// `SMSG_RAID_INSTANCE_INFO`: the raids the player is saved to.
struct ServerRaidInstanceInfo
{
    mixin ServerPacket!(Opcode.SMSG_RAID_INSTANCE_INFO);
    uint count; /// instance binds are not kept yet
}
